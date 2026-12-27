// SPDX-License-Identifier: AGPL-3.0-or-later
#include "editor.h"
#include "typography.h"
#include <QScopedValueRollback>

#include <KSyntaxHighlighting/Definition>
#include <KSyntaxHighlighting/Repository>
#include <KSyntaxHighlighting/SyntaxHighlighter>
#include <KSyntaxHighlighting/Theme>
#include <QBuffer>
#include <QDesktopServices>
#include <QDir>
#include <QDropEvent>
#include <QFontDatabase>
#include <QJsonDocument>
#include <QMimeData>
#include <QMimeDatabase>
#include <QPointer>
#include <QWebChannel>
#include <QWebEngineProfile>
#include <QWebEngineScriptCollection>
#include <QWebEngineSettings>
#include <QWebEngineUrlRequestInterceptor>
#include <QWebEngineUrlRequestJob>
#include <QWebEngineUrlScheme>
#include <QWebEngineUrlSchemeHandler>

namespace {
const QUrl editorUrl("qrc:/editor/index.html");
const QString baseUrl("mdview-file://document/");

class Page final : public QWebEnginePage {
public:
    using QWebEnginePage::QWebEnginePage;
    bool acceptNavigationRequest(const QUrl &url, NavigationType type, bool main) override
    {
        return main && (type == NavigationTypeTyped || type == NavigationTypeOther) && url == editorUrl;
    }
};

class Requests final : public QWebEngineUrlRequestInterceptor {
public:
    using QWebEngineUrlRequestInterceptor::QWebEngineUrlRequestInterceptor;
    void interceptRequest(QWebEngineUrlRequestInfo &request) override
    {
        const auto url = request.requestUrl();
        if (url.scheme() == "qrc" && url.path().startsWith("/editor/"))
            return;
        static const QStringList images{"mdview-file", "https", "http", "data"};
        request.block(request.resourceType() != QWebEngineUrlRequestInfo::ResourceTypeImage
                      || !images.contains(url.scheme()));
    }
};

class Images final : public QWebEngineUrlSchemeHandler {
public:
    explicit Images(Editor *parent) : QWebEngineUrlSchemeHandler(parent), editor(parent) {}
    void requestStarted(QWebEngineUrlRequestJob *job) override
    {
        const auto url = job->requestUrl();
        const Document &doc = editor->doc;
        QString path = url.path();
        if (url.host() == "document")
            path = QDir(doc.folder()).filePath(path.mid(1));
        else if (url.host() != "absolute")
            return job->fail(QWebEngineUrlRequestJob::RequestDenied);

        const QString relative = doc.relativeFile(path);
        if (relative.isEmpty())
            return job->fail(QWebEngineUrlRequestJob::RequestDenied);
        QFile file(QDir(doc.folder()).filePath(relative));
        constexpr int limit = 30'000'000;
        if (file.size() > limit || !file.open(QIODevice::ReadOnly))
            return job->fail(QWebEngineUrlRequestJob::UrlNotFound);
        const QByteArray data = file.read(limit + 1);
        const QByteArray mime = QMimeDatabase().mimeTypeForData(data).name().toLatin1();
        if (data.size() > limit || !mime.startsWith("image/"))
            return job->fail(QWebEngineUrlRequestJob::RequestDenied);

        auto buffer = new QBuffer(job);
        buffer->setData(data);
        buffer->open(QIODevice::ReadOnly);
        job->reply(mime, buffer);
    }
private:
    Editor *editor;
};

KSyntaxHighlighting::Repository &repository()
{
    static KSyntaxHighlighting::Repository repo;
    return repo;
}

QString script(const QString &path)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        qFatal("Cannot open %s", qPrintable(path));
    return QString::fromUtf8(file.readAll());
}

QString json(const QJsonArray &array)
{
    return QString::fromUtf8(QJsonDocument(array).toJson(QJsonDocument::Compact));
}
}

void Editor::registerScheme()
{
    QWebEngineUrlScheme scheme("mdview-file");
    scheme.setSyntax(QWebEngineUrlScheme::Syntax::Host);
    scheme.setFlags(QWebEngineUrlScheme::SecureScheme);
    QWebEngineUrlScheme::registerScheme(scheme);
}

Editor::Editor(Document document, Mode initialMode, QWidget *parent)
    : QStackedWidget(parent), doc(std::move(document)), mode(initialMode)
{
    // Each tab owns a private profile and its own document-relative image handler.
    profile = new QWebEngineProfile(this);
    profile->setHttpCacheType(QWebEngineProfile::NoCache);
    profile->setUrlRequestInterceptor(new Requests(profile));
    profile->installUrlSchemeHandler("mdview-file", new Images(this));
    web = new QWebEngineView(this);
    auto page = new Page(profile, web);
    web->setPage(page);
    web->setAccessibleName("Markdown document");
    web->setContextMenuPolicy(Qt::CustomContextMenu);
    auto settings = web->settings();
    settings->setAttribute(QWebEngineSettings::JavascriptCanOpenWindows, false);
    settings->setAttribute(QWebEngineSettings::LocalContentCanAccessFileUrls, false);
    settings->setAttribute(QWebEngineSettings::LocalContentCanAccessRemoteUrls, true);
    settings->setAttribute(QWebEngineSettings::NavigateOnDropEnabled, false);
    settings->setAttribute(QWebEngineSettings::LocalStorageEnabled, false);
    settings->setFontFamily(QWebEngineSettings::FixedFont, QFontDatabase::systemFont(QFontDatabase::FixedFont).family());

    auto channel = new QWebChannel(page);
    auto bridge = new Bridge(channel);
    channel->registerObject("editor", bridge);
    connect(bridge, &Bridge::received, this, &Editor::receive);
    page->setWebChannel(channel);
    QWebEngineScript adapter;
    adapter.setName("mdview");
    adapter.setInjectionPoint(QWebEngineScript::DocumentCreation);
    adapter.setWorldId(QWebEngineScript::MainWorld);
    adapter.setSourceCode(script(":/qtwebchannel/qwebchannel.js") + "\n;" + script(":/bridge.js"));
    page->scripts().insert(adapter);
    addWidget(web);

    source = new QTextEdit(this);
    source->setAcceptRichText(false);
    source->setAccessibleName("Markdown source");
    source->setFrameShape(QFrame::NoFrame);
    source->document()->setDocumentMargin(30);
    highlight = new KSyntaxHighlighting::SyntaxHighlighter(source->document());
    highlight->setDefinition(repository().definitionForName("Markdown"));
    addWidget(source);
    sourceTimer.setSingleShot(true);
    sourceTimer.setInterval(150);
    connect(&sourceTimer, &QTimer::timeout, this, &Editor::updateSource);
    connect(source, &QTextEdit::textChanged, this, [this] {
        if (mode == Source) {
            sourceTimer.start();
            emit updated();
        }
    });
    web->installEventFilter(this);
    source->viewport()->installEventFilter(this);
    if (mode == Source)
        loadSource();
    applyStyle();
    connect(web, &QWebEngineView::renderProcessTerminated, this, &Editor::fallback);
    connect(web, &QWebEngineView::loadFinished, this, [this](bool ok) {
        if (!ok)
            fallback();
    });
    QTimer::singleShot(15000, this, [this] {
        if (!ready && !failed)
            fallback();
    });
    web->load(editorUrl);
}

Editor::~Editor()
{
    failed = true;
    disconnect(web, nullptr, this, nullptr);
    web->page()->setWebChannel(nullptr);
    // QWebEngineProfile must outlive all its pages.
    delete web;
}

void Editor::fallback()
{
    if (failed)
        return;
    failed = true;
    ready = false;
    if (mode != Source) {
        mode = Source;
        loadSource();
    }
    emit updated();
    emit message("The visual editor stopped. Source shows the last synchronized text.");
}

void Editor::js(const QString &method, const QJsonArray &args)
{
    if (ready)
        web->page()->runJavaScript("window.mdview." + method + "(..." + json(args) + ")");
}

void Editor::receive(const QJsonObject &m)
{
    if (failed || m["serial"].toInt() != loadSerial)
        return;
    const QString type = m["type"].toString();
    if (type == "outline" && mode == Source)
        webHeadings = m["headings"].toArray();
    if (type == "ready") {
        ready = true;
        applyStyle();
        loadWeb(false);
        if (mode != Source && isVisible())
            focusEditor();
        emit updated();
    } else if (type == "openLink") {
        openLink(QUrl(m["url"].toString()));
    } else if (type == "error") {
        emit message("Some content could not be rendered. Use Source to edit it.");
    } else if (mode != Source) {
        if (type == "change" && mode == Edit && m["markdown"].isString()) {
            doc.text = webText = m["markdown"].toString();
        } else if (type == "outline") {
            headings = m["headings"].toArray();
            emit outlineChanged();
        } else if (type == "selection") {
            selection = m;
        } else if (type == "status") {
            words = m["words"].toInt();
            matches = m["matches"].toInt();
            matchIndex = m["matchIndex"].toInt();
            canUndo = m["canUndo"].toBool();
            canRedo = m["canRedo"].toBool();
        }
        emit updated();
    }
}

void Editor::loadWeb(bool preserveHistory)
{
    if (!ready)
        return;
    webText = doc.text;
    const int serial = ++loadSerial;
    const QJsonObject options{{"markdown", webText}, {"baseURL", baseUrl},
                              {"preserveHistory", preserveHistory}};
    web->page()->runJavaScript("window.desktopDocument.load(..." + json({serial, options}) + ")",
        [this, serial](const QVariant &ok) {
            if (!failed && serial == loadSerial && !ok.toBool())
                fallback();
        });
    js("setMode", {mode == Edit ? "edit" : "read"});
    js("find", {search});
}

void Editor::reload()
{
    if (mode == Source)
        loadSource();
    locationChanged();
    loadWeb(false);
    emit updated();
}

void Editor::locationChanged()
{
    js("setBaseURL", {baseUrl});
}

// The shared editor batches change notifications. A save, mode transition or close
// must include keystrokes made even within that 120 ms window. Only wait at these
// boundaries, with user input excluded and a timeout that cancels the operation.
bool Editor::flush()
{
    if (mode == Source) {
        if (sourceTimer.isActive())
            updateSource();
        return true;
    }
    if (mode != Edit || !ready)
        return true;
    if (flushing)
        return false;
    QScopedValueRollback guard(flushing, true);
    QEventLoop loop;
    QVariant result;
    web->page()->runJavaScript("window.desktopDocument.markdown(" + QString::number(loadSerial) + ")",
        [wait = QPointer(&loop), &result](const QVariant &value) {
            if (wait) {
                result = value;
                wait->quit();
            }
        });
    QTimer::singleShot(8000, &loop, &QEventLoop::quit);
    loop.exec(QEventLoop::ExcludeUserInputEvents);
    if (failed || result.metaType().id() != QMetaType::QString) {
        emit message("Could not synchronize the editor. Your file has not been overwritten.");
        return false;
    }
    doc.text = webText = result.toString();
    emit updated();
    return true;
}

bool Editor::prepareAutosave()
{
    // A save can pump timer events while waiting for WebEngine. Never
    // write its previous snapshot mid-flush. Continuous Source typing can
    // keep restarting the debounce timer, so take a fresh snapshot here.
    if (flushing)
        return false;
    if (mode == Source && sourceTimer.isActive())
        updateSource();
    return doc.modified();
}

bool Editor::setMode(Mode target)
{
    if (target == mode)
        return true;
    if ((failed && target != Source) || !flush())
        return false;
    const Mode old = mode;
    mode = target;
    if (target == Source) {
        js("setMode", {"read"});
        loadSource();
    } else {
        setCurrentWidget(web);
        if (old == Source) {
            // Restore the web outline and history without replacing an unchanged document.
            if (doc.text != webText)
                loadWeb(true);
            else {
                headings = webHeadings;
                emit outlineChanged();
                js("setMode", {mode == Edit ? "edit" : "read"});
                js("find", {search});
            }
        } else {
            js("setMode", {mode == Edit ? "edit" : "read"});
        }
    }
    focusEditor();
    emit updated();
    return true;
}

void Editor::focusEditor()
{
    currentWidget()->setFocus();
    if (mode == Edit)
        js("focus");
}

void Editor::loadSource()
{
    webHeadings = headings;
    setCurrentWidget(source);
    if (source->document()->toRawText().replace(QChar::ParagraphSeparator, '\n') != doc.text
        || source->document()->isEmpty()) {
        QSignalBlocker block(source);
        source->setUndoRedoEnabled(false);
        source->setPlainText(doc.text);
        setLineHeight();
        source->setUndoRedoEnabled(true);
    }
    updateSource();
    find(search);
}

void Editor::updateSource()
{
    sourceTimer.stop();
    if (mode != Source)
        return;
    // QTextDocument represents both newlines and literal U+2029s as paragraph
    // separators. Simply visiting Source must never rewrite the original bytes.
    QString value = source->document()->toRawText().replace(QChar::ParagraphSeparator, '\n');
    if (value != doc.text && value != QString(doc.text).replace(QChar::ParagraphSeparator, '\n'))
        doc.text = value;
    words = countWords(doc.text);
    updateSourceMatches();
    const auto newHeadings = sourceHeadings(doc.text);
    if (headings != newHeadings) {
        headings = newHeadings;
        emit outlineChanged();
    }
    canUndo = source->document()->isUndoAvailable();
    canRedo = source->document()->isRedoAvailable();
    emit updated();
}

void Editor::setLineHeight()
{
    QTextCursor cursor(source->document());
    const qreal height = Typography::current()["sourceLineHeight"].toDouble() * 100;
    if (qFuzzyCompare(cursor.blockFormat().lineHeight(), height))
        return;
    cursor.select(QTextCursor::Document);
    QTextBlockFormat format;
    format.setLineHeight(height, QTextBlockFormat::ProportionalHeight);
    cursor.mergeBlockFormat(format);
}

void Editor::applyStyle()
{
    const auto style = Typography::current();
    const auto palette = Typography::palette(style);
    const auto font = Typography::font(style, true);
    QSignalBlocker block(source);
    source->setPalette(palette);
    source->setFont(font);
    source->setTabStopDistance(QFontMetricsF(font).horizontalAdvance(' ') * 4);
    setLineHeight();
    highlight->setTheme(repository().themeForPalette(palette));
    highlight->rehighlight();
    web->page()->setBackgroundColor(palette.base().color());
    if (ready) {
        QJsonObject reading = style;
        reading["fontFamily"] = Typography::font(style, false).family();
        reading["theme"] = palette.base().color().lightness() < 128 ? "dark" : "light";
        web->page()->runJavaScript("window.applyDesktopStyle(..."
                                  + json({reading, Typography::colors(palette)}) + ")");
    }
}

void Editor::command(const QString &name, const QJsonObject &payload)
{
    if (mode == Source) {
        if (name == "undo")
            source->undo();
        if (name == "redo")
            source->redo();
        return;
    }
    if (ready && setMode(Edit)) {
        web->setFocus();
        js("command", {name, payload});
    }
}

void Editor::navigate(const QJsonObject &heading)
{
    if (mode == Source) {
        QTextCursor c(source->document());
        c.setPosition(qBound(0, heading["position"].toInt(), source->document()->characterCount() - 1));
        source->setTextCursor(c);
        source->ensureCursorVisible();
    } else {
        js("scrollToHeading", {heading["id"]});
    }
}

void Editor::updateSourceMatches()
{
    sourceHits.clear();
    if (!search.isEmpty()) {
        int offset = 0;
        while ((offset = doc.text.indexOf(search, offset, Qt::CaseInsensitive)) >= 0) {
            sourceHits.append(offset);
            offset += search.size();
        }
    }
    matches = sourceHits.size();
    matchIndex = 0;
}

void Editor::find(const QString &query, int step)
{
    const bool changed = search != query;
    search = query;
    if (mode != Source) {
        if (step)
            js("command", {step < 0 ? "findPrevious" : "findNext"});
        else if (changed)
            js("find", {query});
        return;
    }

    // Rebuild the index on text or query changes only. F3 can then seek
    // from the cursor without rescanning a large document.
    if (sourceTimer.isActive())
        updateSource();
    else if (changed)
        updateSourceMatches();
    if (matches) {
        auto cursor = source->textCursor();
        int i = 0;
        if (step > 0)
            i = std::lower_bound(sourceHits.cbegin(), sourceHits.cend(), cursor.selectionEnd()) - sourceHits.cbegin();
        if (step < 0)
            i = std::lower_bound(sourceHits.cbegin(), sourceHits.cend(), cursor.selectionStart()) - sourceHits.cbegin() - 1;
        i = (i + matches) % matches;
        matchIndex = i + 1;
        cursor.setPosition(sourceHits[i]);
        cursor.setPosition(sourceHits[i] + query.size(), QTextCursor::KeepAnchor);
        source->setTextCursor(cursor);
        source->ensureCursorVisible();
    }
    emit updated();
}

QString Editor::selectedText() const
{
    return mode == Source ? source->textCursor().selectedText() : web->selectedText();
}

void Editor::editAction(QWebEnginePage::WebAction action)
{
    if (mode != Source) {
        if (action == QWebEnginePage::SelectAll)
            js("selectAll");
        else if (mode == Edit || action == QWebEnginePage::Copy)
            web->triggerPageAction(action);
        return;
    }
    switch (action) {
    case QWebEnginePage::Cut: source->cut(); break;
    case QWebEnginePage::Copy: source->copy(); break;
    case QWebEnginePage::Paste: source->paste(); break;
    case QWebEnginePage::SelectAll: source->selectAll(); break;
    default: break;
    }
}

void Editor::openLink(const QUrl &url)
{
    if (!url.isValid())
        return;
    static const QStringList external{"http", "https", "mailto", "tel"};
    if (external.contains(url.scheme())) {
        QDesktopServices::openUrl(url);
        return;
    }
    if (doc.path.isEmpty() || !isMarkdown(url.path()))
        return;
    if (url.isLocalFile() || url.scheme().isEmpty())
        emit openFile(QUrl::fromLocalFile(doc.path).resolved(url).toLocalFile());
    else if (url.scheme() == "mdview-file")
        emit openFile(url.host() == "absolute" ? url.path() : QDir(doc.folder()).filePath(url.path().mid(1)));
}

void Editor::insertFile(const QString &path)
{
    if (isMarkdown(path)) {
        emit openFile(path);
        return;
    }
    const QString relative = doc.relativeFile(path);
    if (relative.isEmpty()) {
        emit message(doc.path.isEmpty() ? "Save the document before inserting local files."
                                        : "Choose a file inside the document’s folder.");
        return;
    }
    const QString url = QString::fromLatin1(QUrl::toPercentEncoding(relative, "/"));
    const bool image = QMimeDatabase().mimeTypeForFile(path).name().startsWith("image/");
    QString name = image ? QFileInfo(path).completeBaseName() : QFileInfo(path).fileName();
    if (mode == Source) {
        name.replace("\\", "\\\\").replace("[", "\\[").replace("]", "\\]");
        source->insertPlainText((image ? "![" : "[") + name + "](" + url + ")");
    } else if (image) {
        command("image", {{"src", url}, {"alt", name}});
    } else {
        command("link", {{"href", url}, {"text", name}});
    }
}

bool Editor::eventFilter(QObject *target, QEvent *event)
{
    if (event->type() == QEvent::DragEnter || event->type() == QEvent::DragMove || event->type() == QEvent::Drop) {
        auto drop = static_cast<QDropEvent *>(event);
        const auto urls = drop->mimeData()->urls();
        if (!urls.isEmpty() && urls.first().isLocalFile()) {
            drop->setDropAction(Qt::CopyAction);
            drop->accept();
            if (event->type() == QEvent::Drop) {
                for (const QUrl &url : urls)
                    if (url.isLocalFile())
                        insertFile(url.toLocalFile());
            }
            return true;
        }
    }
    return QStackedWidget::eventFilter(target, event);
}
