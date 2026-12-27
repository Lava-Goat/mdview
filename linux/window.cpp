// SPDX-License-Identifier: AGPL-3.0-or-later
#include "window.h"
#include "typography.h"

#include <QPushButton>
#include <QActionGroup>
#include <QApplication>
#include <QCloseEvent>
#include <QDialogButtonBox>
#include <QFileDialog>
#include <QFormLayout>
#include <QLabel>
#include <QLineEdit>
#include <QMenuBar>
#include <QMessageBox>
#include <QPageSetupDialog>
#include <QPrintDialog>
#include <QScreen>
#include <QSettings>
#include <QShortcut>
#include <QSplitter>
#include <QStandardPaths>
#include <QStatusBar>
#include <QTabWidget>
#include <QToolBar>
#include <QToolButton>
#include <QTreeWidget>

namespace {
const QString fileFilter("Markdown documents (*.md *.markdown *.mdown *.mkd *.mkdn);;All files (*)");

QIcon icon(const QString &name)
{
    return name.isEmpty() ? QIcon() : QIcon::fromTheme(name);
}

QString escaped(QString label)
{
    return label.replace('&', "&&");
}

void error(QWidget *parent, const QString &title, const QString &text)
{
    QMessageBox box(QMessageBox::Warning, title, {}, QMessageBox::Ok, parent);
    box.setTextFormat(Qt::PlainText);
    box.setText(text);
    box.exec();
}
}

Window::Window() : printer(QPrinter::HighResolution)
{
    setAttribute(Qt::WA_DeleteOnClose);
    resize(QSize(1100, 820).boundedTo(screen()->availableSize() - QSize(64, 80)));
    setMinimumSize(560, 390);
    split = new QSplitter(this);
    outline = new QTreeWidget;
    outline->setHeaderLabel("Outline");
    outline->setAccessibleName("Document outline");
    outline->setMinimumWidth(168);
    outline->setMaximumWidth(420);
    outline->setIndentation(15);
    outline->setFrameStyle(QFrame::NoFrame);
    outline->setRootIsDecorated(false);
    outline->setUniformRowHeights(true);
    split->addWidget(outline);
    auto content = new QWidget;
    auto layout = new QVBoxLayout(content);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(0);
    tabs = new QTabWidget;
    tabs->setDocumentMode(true);
    tabs->setTabsClosable(true);
    tabs->setTabBarAutoHide(true);
    tabs->setMovable(true);
    tabs->setElideMode(Qt::ElideMiddle);
    layout->addWidget(tabs);
    buildFindBar();
    layout->addWidget(findBar);
    split->addWidget(content);
    split->setChildrenCollapsible(false);
    split->setStretchFactor(1, 1);
    split->setSizes({224, 876});
    setCentralWidget(split);

    status = new QLabel;
    encoding = new QLabel;
    count = new QLabel;
    status->setContentsMargins(9, 2, 0, 2);
    count->setContentsMargins(8, 2, 10, 2);
    statusBar()->addWidget(status, 1);
    statusBar()->addPermanentWidget(encoding);
    statusBar()->addPermanentWidget(count);
    statusBar()->setSizeGripEnabled(false);
    buildActions();
    connect(tabs, &QTabWidget::tabCloseRequested, this, &Window::closeTab);
    connect(tabs, &QTabWidget::currentChanged, this, &Window::switchTab);
    connect(outline, &QTreeWidget::currentItemChanged, this, [this](QTreeWidgetItem *item) {
        if (item && current())
            current()->navigate(item->data(0, Qt::UserRole).toJsonObject());
    });
    QSettings settings;
    restoreGeometry(settings.value("geometry").toByteArray());
    split->restoreState(settings.value("split").toByteArray());
    const bool showOutline = settings.value("outline", false).toBool();
    outlineAction->setChecked(showOutline);
    outline->setVisible(showOutline);
}

Window::~Window()
{
    // Destroying a Chromium page may pump events for the other tabs. Prevent
    // late editor notifications from touching a partially destroyed tab bar.
    for (auto editor : findChildren<Editor *>())
        disconnect(editor, nullptr, this, nullptr);
    disconnect(tabs, nullptr, this, nullptr);
}

Editor *Window::current() const
{
    return qobject_cast<Editor *>(tabs->currentWidget());
}

void Window::buildActions()
{
    auto action = [this](QMenu *menu, const QString &text, const QString &name,
                         const QKeySequence &key, auto handler) {
        auto a = menu->addAction(icon(name), text);
        a->setShortcut(key);
        connect(a, &QAction::triggered, this, handler);
        return a;
    };
    auto file = menuBar()->addMenu("&File");
    auto edit = menuBar()->addMenu("&Edit");
    auto view = menuBar()->addMenu("&View");
    formatMenu = menuBar()->addMenu("F&ormat");
    auto settings = menuBar()->addMenu("&Settings");
    auto help = menuBar()->addMenu("&Help");

    action(file, "&New", "document-new", QKeySequence::New, [this] { newTab(); });
    action(file, "New &Window", "window-new", QKeySequence("Ctrl+Shift+N"), [] {
        auto other = new Window;
        other->newTab();
        other->show();
    });
    auto openAction = action(file, "&Open…", "document-open", QKeySequence::Open, [this] { chooseFiles(); });
    auto history = file->addMenu(icon("document-open-recent"), "Open &Recent");
    connect(history, &QMenu::aboutToShow, this, [this, history] {
        history->clear();
        const auto files = QSettings().value("recent").toStringList();
        for (const auto &path : files)
            history->addAction(escaped(path), this, [this, path] { open(path); });
        if (!files.isEmpty())
            history->addSeparator();
        history->addAction(icon("edit-clear-history"), "Clear List", this,
                           [] { QSettings().remove("recent"); })->setEnabled(!files.isEmpty());
    });
    file->addSeparator();
    auto saveAction = action(file, "&Save", "document-save", QKeySequence::Save, [this] { save(current()); });
    action(file, "Save &As…", "document-save-as", QKeySequence::SaveAs, [this] { save(current(), true); });
    action(file, "&Duplicate", "edit-copy", {}, [this] { duplicate(); });
    moveAction = action(file, "Rename or &Move…", "edit-rename", QKeySequence("F2"), [this] { moveDocument(); });
    revertAction = action(file, "Re&load from Disk", "document-revert", QKeySequence("F5"), [this] { revert(); });
    file->addSeparator();
    action(file, "Page Set&up…", "document-page-setup", QKeySequence("Ctrl+Shift+P"),
           [this] { QPageSetupDialog(&printer, this).exec(); });
    printAction = action(file, "&Print…", "document-print", QKeySequence::Print, [this] { print(); });
    file->addSeparator();
    action(file, "&Close", "window-close", QKeySequence("Ctrl+W"), [this] { closeTab(tabs->currentIndex()); });
    action(file, "&Quit", "application-exit", QKeySequence("Ctrl+Q"), [] { QApplication::closeAllWindows(); });

    undo = action(edit, "&Undo", "edit-undo", QKeySequence::Undo, [this] { current()->command("undo"); });
    redo = action(edit, "&Redo", "edit-redo", QKeySequence::Redo, [this] { current()->command("redo"); });
    edit->addSeparator();
    auto clipboard = [&](QString text, QString name, QKeySequence::StandardKey key, QWebEnginePage::WebAction op) {
        action(edit, text, name, key, [this, op] { current()->editAction(op); });
    };
    clipboard("Cu&t", "edit-cut", QKeySequence::Cut, QWebEnginePage::Cut);
    clipboard("&Copy", "edit-copy", QKeySequence::Copy, QWebEnginePage::Copy);
    clipboard("&Paste", "edit-paste", QKeySequence::Paste, QWebEnginePage::Paste);
    clipboard("Select &All", "edit-select-all", QKeySequence::SelectAll, QWebEnginePage::SelectAll);
    edit->addSeparator();
    auto findAction = action(edit, "&Find…", "edit-find", QKeySequence::Find, [this] { showFind(true); });
    action(edit, "Find &Next", "go-down-search", QKeySequence("F3"), [this] { findStep(1); });
    action(edit, "Find Pre&vious", "go-up-search", QKeySequence("Shift+F3"), [this] { findStep(-1); });
    action(edit, "Find &Selection", "", QKeySequence("Ctrl+E"), [this] {
        const QString text = current()->selectedText();
        showFind(true);
        if (!text.isEmpty())
            query->setText(text);
    });

    auto group = new QActionGroup(this);
    const QStringList labels{"Preview", "Edit", "Source"};
    const QStringList names{"document-preview", "document-edit", "format-text-code"};
    for (int i = 0; i < 3; ++i) {
        modes[i] = action(view, labels[i], names[i], QKeySequence(QString("Ctrl+%1").arg(i + 1)), [this, i] {
            current()->setMode(Editor::Mode(i));
            updateActions();
        });
        modes[i]->setCheckable(true);
        group->addAction(modes[i]);
    }
    view->addSeparator();
    outlineAction = action(view, "Show &Outline", "view-list-tree", QKeySequence("F4"), [this](bool show) {
        outline->setVisible(show);
        if (show)
            updateOutline();
        else
            outline->clear();
    });
    outlineAction->setCheckable(true);
    view->addSeparator();
    action(view, "Increase Text Size", "zoom-in", QKeySequence::ZoomIn, [this] { zoom(1); })
        ->setShortcuts({QKeySequence("Ctrl++"), QKeySequence("Ctrl+=")});
    action(view, "Decrease Text Size", "zoom-out", QKeySequence::ZoomOut, [this] { zoom(-1); });
    action(view, "Reset Text Size", "zoom-original", QKeySequence("Ctrl+0"), [this] { zoom(0); });
    view->addSeparator();
    action(view, "Next Tab", "go-next", QKeySequence("Ctrl+Tab"), [this] {
        tabs->setCurrentIndex((tabs->currentIndex() + 1) % tabs->count());
    });
    action(view, "Previous Tab", "go-previous", QKeySequence("Ctrl+Shift+Tab"), [this] {
        tabs->setCurrentIndex((tabs->currentIndex() + tabs->count() - 1) % tabs->count());
    });
    action(view, "Full Screen", "view-fullscreen", QKeySequence("Ctrl+Shift+F"), [this] {
        isFullScreen() ? showNormal() : showFullScreen();
    })->setCheckable(true);

    auto format = [&](QString name, QString text, QString image = {}, QString key = {}) {
        auto a = action(formatMenu, text, image, QKeySequence(key), [this, name] { current()->command(name); });
        formatting[name] = a;
        return a;
    };
    format("bold", "Bold", "format-text-bold", "Ctrl+B");
    format("italic", "Italic", "format-text-italic", "Ctrl+I");
    format("strike", "Strikethrough", "format-text-strikethrough", "Ctrl+Shift+X");
    format("code", "Inline Code", "code-context", "Ctrl+Shift+E");
    formatMenu->addSeparator();
    format("paragraph", "Paragraph", "", "Ctrl+Alt+0");
    for (int i = 1; i <= 6; ++i) {
        auto a = action(formatMenu, QString("Heading %1").arg(i), "", QKeySequence(QString("Ctrl+Alt+%1").arg(i)),
                        [this, i] { current()->command("heading", {{"level", i}}); });
        formatting["h" + QString::number(i)] = a;
    }
    formatMenu->addSeparator();
    format("bulletList", "Bulleted List", "format-list-unordered", "Ctrl+Shift+7");
    format("orderedList", "Numbered List", "format-list-ordered", "Ctrl+Shift+8");
    format("taskList", "Checklist", "checkbox", "Ctrl+Shift+9");
    format("blockquote", "Block Quote", "format-text-blockquote", "Ctrl+Shift+B");
    format("codeBlock", "Code Block", "code-block");
    format("horizontalRule", "Horizontal Rule", "insert-horizontal-rule");
    formatMenu->addSeparator();
    formatting["link"] = action(formatMenu, "Link…", "insert-link", QKeySequence("Ctrl+K"),
                                [this] { insertLink(false); });
    format("removeLink", "Remove Link", "remove-link");
    formatting["image"] = action(formatMenu, "Image…", "insert-image", {}, [this] { insertLink(true); });
    format("table", "Insert Table", "insert-table");
    format("addRow", "Add Row", "edit-table-insert-row-below");
    format("addColumn", "Add Column", "edit-table-insert-column-right");
    format("deleteRow", "Delete Row", "edit-table-delete-row");
    format("deleteColumn", "Delete Column", "edit-table-delete-column");
    format("deleteTable", "Delete Table", "edit-table-delete");
    for (const auto &key : {"bold", "italic", "strike", "code", "bulletList", "orderedList", "blockquote"})
        formatting[key]->setCheckable(true);

    auto typography = action(settings, "&Typography…", "font", QKeySequence("Ctrl+,"),
                             [this] { Typography::configure(this); });
    auto autoSave = settings->addAction("Automatically Save Named Documents");
    autoSave->setCheckable(true);
    connect(settings, &QMenu::aboutToShow, this, [autoSave] {
        autoSave->setChecked(QSettings().value("autosave", false).toBool());
    });
    connect(autoSave, &QAction::triggered, this, [](bool enabled) {
        QSettings().setValue("autosave", enabled);
    });
    action(help, "Welcome to mdview", "help-contents", QKeySequence("F1"), [this] { welcome(); });
    action(help, "&About mdview", "help-about", {}, [this] {
        QMessageBox::about(this, "About mdview", "<h2>mdview " MDVIEW_VERSION "</h2>"
            "<p>Markdown for KDE Plasma</p><p>© 2026 Lava Goat Software<br>GNU AGPL version 3 or later</p>"
            "<p>Built with Qt, KDE Frameworks and ProseMirror.</p>");
    });

    auto bar = addToolBar("Main Toolbar");
    bar->setMovable(false);
    bar->setObjectName("mainToolbar");
    bar->setIconSize(QSize(22, 22));
    bar->addAction(openAction);
    bar->addAction(saveAction);
    bar->addSeparator();
    bar->addAction(outlineAction);
    bar->addSeparator();
    auto labeled = [bar](QAction *a) {
        bar->addAction(a);
        auto button = qobject_cast<QToolButton *>(bar->widgetForAction(a));
        button->setToolButtonStyle(Qt::ToolButtonTextBesideIcon);
    };
    for (auto a : modes)
        labeled(a);
    auto spacer = new QWidget;
    spacer->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Preferred);
    bar->addWidget(spacer);
    for (const auto &name : {"bold", "italic", "code"})
        bar->addAction(formatting[name]);
    insert = new QToolButton;
    insert->setAutoRaise(true);
    insert->setToolTip("Insert");
    insert->setAccessibleName("Insert");
    insert->setIcon(icon("list-add"));
    insert->setIconSize(bar->iconSize());
    insert->setPopupMode(QToolButton::InstantPopup);
    auto menu = new QMenu(insert);
    for (const auto &name : {"link", "image", "table", "", "h1", "h2", "h3", "paragraph", "",
                             "bulletList", "orderedList", "taskList", "blockquote", "codeBlock", "horizontalRule"}) {
        if (*name)
            menu->addAction(formatting[name]);
        else
            menu->addSeparator();
    }
    insert->setMenu(menu);
    bar->addWidget(insert);
    bar->addSeparator();
    typography->setIconText("Typography");
    labeled(typography);
    bar->addAction(findAction);
    settings->addAction(bar->toggleViewAction());
}

void Window::buildFindBar()
{
    findBar = new QWidget;
    auto row = new QHBoxLayout(findBar);
    row->setContentsMargins(8, 5, 8, 5);
    auto button = [&](const QString &name, const QString &label, auto handler) {
        auto tool = new QToolButton;
        tool->setAutoRaise(true);
        tool->setIcon(icon(name));
        tool->setAccessibleName(label);
        tool->setToolTip(label);
        connect(tool, &QToolButton::clicked, this, handler);
        row->addWidget(tool);
    };
    button("dialog-close", "Close Find", [this] { showFind(false); });
    query = new QLineEdit;
    query->setAccessibleName("Find in document");
    query->setPlaceholderText("Find in document…");
    query->setClearButtonEnabled(true);
    query->setMaximumWidth(420);
    row->addWidget(query, 2);
    button("go-up", "Previous match (Shift+F3)", [this] { findStep(-1); });
    button("go-down", "Next match (F3)", [this] { findStep(1); });
    matches = new QLabel;
    row->addWidget(matches);
    row->addStretch(1);
    connect(query, &QLineEdit::textChanged, this, [this](const QString &text) {
        if (current())
            current()->find(text);
        if (text.isEmpty())
            matches->clear();
    });
    connect(query, &QLineEdit::returnPressed, this, [this] {
        findStep(QApplication::keyboardModifiers().testFlag(Qt::ShiftModifier) ? -1 : 1);
    });
    auto escape = new QShortcut(QKeySequence("Esc"), findBar);
    connect(escape, &QShortcut::activated, this, [this] {
        if (query->text().isEmpty())
            showFind(false);
        else
            query->clear();
    });
    findBar->hide();
}

void Window::showFind(bool visible)
{
    findBar->setVisible(visible);
    if (visible) {
        query->setFocus();
        query->selectAll();
    } else {
        query->clear();
        current()->focusEditor();
    }
}

void Window::findStep(int step)
{
    if (findBar->isHidden())
        showFind(true);
    else if (!query->text().isEmpty())
        current()->find(query->text(), step);
}

void Window::newTab(Document doc, Editor::Mode mode)
{
    auto editor = new Editor(std::move(doc), mode, tabs);
    auto timer = new QTimer(editor);
    timer->setInterval(5000);
    connect(timer, &QTimer::timeout, this, [this, editor] { autosave(editor); });
    timer->start();
    connect(editor, &Editor::updated, this, [this, editor] {
        const int index = tabs->indexOf(editor);
        if (index < 0)
            return;
        tabs->setTabText(index, escaped(editor->doc.title()) + (editor->doc.modified() ? " *" : ""));
        tabs->setTabToolTip(index, editor->doc.path);
        if (current() == editor)
            updateActions();
    });
    connect(editor, &Editor::outlineChanged, this, [this, editor] {
        if (current() == editor)
            updateOutline();
    });
    connect(editor, &Editor::message, this, [this](const QString &text) {
        statusBar()->showMessage(text, 8000);
    });
    connect(editor, &Editor::openFile, this, &Window::open);
    connect(editor->web, &QWebEngineView::customContextMenuRequested, this, [this, editor](QPoint pos) {
        QMenu menu;
        menu.addAction(icon("edit-copy"), "Copy", this, [editor] { editor->editAction(QWebEnginePage::Copy); })
            ->setEnabled(editor->web->hasSelection());
        if (editor->mode == Editor::Edit) {
            menu.addAction(icon("edit-cut"), "Cut", this, [editor] { editor->editAction(QWebEnginePage::Cut); })
                ->setEnabled(editor->web->hasSelection());
            menu.addAction(icon("edit-paste"), "Paste", this, [editor] { editor->editAction(QWebEnginePage::Paste); });
        }
        menu.addAction(icon("edit-select-all"), "Select All", this, [editor] { editor->editAction(QWebEnginePage::SelectAll); });
        menu.addSeparator();
        menu.addAction(modes[editor->mode == Editor::Edit ? Editor::Preview : Editor::Edit]);
        menu.addMenu(formatMenu);
        menu.exec(editor->web->mapToGlobal(pos));
    });
    const int index = tabs->addTab(editor, escaped(editor->doc.title()) + (editor->doc.modified() ? " *" : ""));
    tabs->setTabToolTip(index, editor->doc.path);
    tabs->setCurrentIndex(index);
}

void Window::switchTab()
{
    if (!current())
        return;
    updateOutline();
    updateActions();
    if (!findBar->isHidden())
        current()->find(query->text());
    else
        current()->find({});
    current()->focusEditor();
}

void Window::updateActions()
{
    auto editor = current();
    if (!editor)
        return;
    const auto &doc = editor->doc;
    setWindowTitle(doc.title() + "[*] — mdview");
    setWindowModified(doc.modified());
    modes[editor->mode]->setChecked(true);
    const bool source = editor->mode == Editor::Source;
    modes[0]->setEnabled(editor->ready);
    modes[1]->setEnabled(editor->ready);
    undo->setEnabled(source ? editor->source->document()->isUndoAvailable() : editor->canUndo);
    redo->setEnabled(source ? editor->source->document()->isRedoAvailable() : editor->canRedo);
    revertAction->setEnabled(!doc.path.isEmpty());
    moveAction->setEnabled(!doc.path.isEmpty());
    printAction->setEnabled(!printing && editor->ready);
    const bool canFormat = !source && editor->ready;
    formatMenu->setEnabled(canFormat);
    insert->setEnabled(canFormat);
    const auto &selection = editor->selection;
    for (auto [name, a] : formatting.asKeyValueRange()) {
        const bool table = name.startsWith("add") || name.startsWith("delete");
        a->setEnabled(canFormat && (!table || selection["table"].toBool())
                      && (name != "removeLink" || selection["link"].toBool()));
        if (a->isCheckable())
            a->setChecked(canFormat && selection[name].toBool());
    }
    status->setText(editor->mode == Editor::Preview ? "Preview" : source ? "Markdown source" : "Visual editing");
    encoding->setVisible(source);
    const QString codec = doc.encoding == QStringConverter::Utf16LE ? "UTF-16 LE"
        : doc.encoding == QStringConverter::Utf16BE ? "UTF-16 BE" : doc.bom.isEmpty() ? "UTF-8" : "UTF-8 BOM";
    encoding->setText(codec + "  ·  " + (doc.ending == "\r\n" ? "CRLF" : doc.ending == "\r" ? "CR" : "LF"));
    count->setText(QString("%1 %2  ·  %3 min read").arg(QLocale().toString(editor->words),
        editor->words == 1 ? "word" : "words", QString::number(qMax(1, (editor->words + 219) / 220))));
    if (!query->text().isEmpty()) {
        if (!editor->matches)
            matches->setText("No matches");
        else if (editor->matchIndex)
            matches->setText(QString("%1 of %2").arg(editor->matchIndex).arg(editor->matches));
        else
            matches->setText(editor->matches == 1 ? "1 match" : QString("%1 matches").arg(editor->matches));
    }
}

void Window::updateOutline()
{
    if (outline->isHidden())
        return;
    QSignalBlocker block(outline);
    outline->clear();
    if (!current())
        return;
    QList<QPair<int, QTreeWidgetItem *>> stack;
    for (const auto &entry : std::as_const(current()->headings)) {
        const auto item = entry.toObject();
        const int level = item["level"].toInt();
        while (!stack.isEmpty() && stack.last().first >= level)
            stack.removeLast();
        auto parent = stack.isEmpty() ? outline->invisibleRootItem() : stack.last().second;
        auto row = new QTreeWidgetItem(parent, {item["title"].toString()});
        row->setToolTip(0, row->text(0));
        row->setSizeHint(0, QSize(0, outline->fontMetrics().height() + 10));
        row->setData(0, Qt::UserRole, item);
        if (level == 1) {
            auto font = outline->font();
            font.setBold(true);
            row->setFont(0, font);
        }
        stack.append({level, row});
    }
    outline->expandAll();
}

void Window::welcome()
{
    QFile file(":/welcome.md");
    file.open(QIODevice::ReadOnly);
    Document doc;
    QString error;
    doc.decode(file.readAll(), error);
    newTab(std::move(doc), Editor::Preview);
}

void Window::recent(const QString &path)
{
    QSettings settings;
    auto paths = settings.value("recent").toStringList();
    paths.removeAll(path);
    paths.prepend(path);
    settings.setValue("recent", paths.mid(0, 12));
}

void Window::chooseFiles()
{
    const auto paths = QFileDialog::getOpenFileNames(this, "Open Markdown", current()->doc.folder(), fileFilter);
    for (const auto &file : paths)
        open(file);
}

void Window::open(const QString &path)
{
    const QString absolute = QFileInfo(path).canonicalFilePath();
    for (int i = 0; i < tabs->count(); ++i) {
        if (!absolute.isEmpty() && static_cast<Editor *>(tabs->widget(i))->doc.path == absolute) {
            tabs->setCurrentIndex(i);
            return;
        }
    }
    Document doc;
    QString reason;
    if (!doc.read(path, reason)) {
        error(this, "Could Not Open Document", path + "\n\n" + reason);
        return;
    }
    recent(doc.path);
    auto blank = current();
    const bool replace = blank && blank->doc.path.isEmpty() && blank->doc.original.isEmpty()
        && blank->flush() && !blank->doc.modified() && blank != printing;
    newTab(std::move(doc), Editor::Preview);
    if (replace)
        closeTab(tabs->indexOf(blank));
}

bool Window::save(Editor *editor, bool saveAs)
{
    if (!editor->flush())
        return false;
    auto &doc = editor->doc;
    QString target = doc.path;
    if (saveAs || target.isEmpty()) {
        QFileDialog dialog(this, "Save Markdown Document", doc.folder(), fileFilter);
        dialog.setAcceptMode(QFileDialog::AcceptSave);
        dialog.setDefaultSuffix("md");
        dialog.selectFile(doc.path.isEmpty() ? "Untitled.md" : doc.title());
        if (dialog.exec() != QDialog::Accepted)
            return false;
        target = dialog.selectedFiles().value(0);
        if (target.isEmpty())
            return false;
    } else if (doc.changedOnDisk()) {
        QMessageBox box(QMessageBox::Warning, "File Changed on Disk", {}, QMessageBox::Cancel, this);
        box.setTextFormat(Qt::PlainText);
        box.setText("“" + doc.title() + "” was changed or removed outside mdview. Overwrite it with your version?");
        auto overwrite = box.addButton("Overwrite", QMessageBox::DestructiveRole);
        auto copy = box.addButton("Save As…", QMessageBox::ActionRole);
        box.setDefaultButton(QMessageBox::Cancel);
        box.exec();
        if (box.clickedButton() == copy)
            return save(editor, true);
        if (box.clickedButton() != overwrite)
            return false;
    }
    QString reason;
    const auto oldPath = doc.path;
    if (!doc.write(target, reason)) {
        error(this, "Could Not Save Document", target + "\n\n" + reason);
        return false;
    }
    recent(doc.path);
    if (oldPath != doc.path)
        editor->locationChanged();
    const int index = tabs->indexOf(editor);
    tabs->setTabText(index, escaped(doc.title()));
    tabs->setTabToolTip(index, doc.path);
    updateActions();
    statusBar()->showMessage("Saved " + doc.title(), 2500);
    return true;
}

void Window::autosave(Editor *editor)
{
    // Avoid writing while a dialog is open or synchronizing a different edit.
    // The timer uses the last completed editor update and never opens a dialog.
    auto &doc = editor->doc;
    if (doc.path.isEmpty() || QApplication::activeModalWidget() || tabs->indexOf(editor) < 0
        || !QSettings().value("autosave", false).toBool() || !editor->prepareAutosave())
        return;
    if (doc.changedOnDisk()) {
        statusBar()->showMessage("Autosave paused for " + doc.title() + ". The file changed on disk.", 4500);
        return;
    }
    QString reason;
    if (!doc.write(doc.path, reason)) {
        statusBar()->showMessage("Cannot autosave " + doc.title() + " — " + reason, 4500);
        return;
    }
    tabs->setTabText(tabs->indexOf(editor), escaped(doc.title()));
    updateActions();
}

void Window::moveDocument()
{
    auto editor = current();
    auto &doc = editor->doc;
    if (!editor->flush())
        return;
    const QString target = QFileDialog::getSaveFileName(this, "Rename or Move Document", doc.path, fileFilter,
                                                        nullptr, QFileDialog::DontConfirmOverwrite);
    if (target.isEmpty() || target == doc.path)
        return;
    if (doc.changedOnDisk()) {
        error(this, "Cannot Move Document", "The file changed on disk. Save or reload it before moving it.");
        return;
    }
    QFile file(doc.path);
    // QFile::rename refuses to overwrite any existing target.
    if (!file.rename(target)) {
        error(this, "Cannot Move Document", file.errorString());
        return;
    }
    QSettings settings;
    auto files = settings.value("recent").toStringList();
    files.removeAll(doc.path);
    settings.setValue("recent", files);
    doc.path = QFileInfo(target).canonicalFilePath();
    editor->locationChanged();
    recent(doc.path);
    tabs->setTabText(tabs->currentIndex(), escaped(doc.title()) + (doc.modified() ? " *" : ""));
    tabs->setTabToolTip(tabs->currentIndex(), doc.path);
    updateActions();
}

void Window::duplicate()
{
    auto editor = current();
    if (!editor->flush())
        return;
    Document copy = editor->doc;
    copy.path.clear();
    copy.saved.clear();
    copy.original = copy.bom;
    newTab(std::move(copy), editor->mode);
}

void Window::revert()
{
    auto editor = current();
    if (!editor->flush())
        return;
    if (editor->doc.modified() && QMessageBox::question(this, "Reload Document",
            "Discard your changes and reload the file from disk?", QMessageBox::Yes | QMessageBox::Cancel,
            QMessageBox::Cancel) != QMessageBox::Yes)
        return;
    QString reason;
    const QString path = editor->doc.path;
    if (editor->doc.read(path, reason))
        editor->reload();
    else
        error(this, "Could Not Reload Document", reason);
}

bool Window::confirmClose(Editor *editor)
{
    if (printing == editor) {
        statusBar()->showMessage("Wait for printing to finish before closing this tab.", 5000);
        return false;
    }
    if (!editor->flush())
        return false;
    if (!editor->doc.modified())
        return true;
    tabs->setCurrentWidget(editor);
    auto reply = QMessageBox::warning(this, "Unsaved Changes",
        "Save changes to “" + editor->doc.title() + "” before closing?",
        QMessageBox::Save | QMessageBox::Discard | QMessageBox::Cancel, QMessageBox::Save);
    return reply == QMessageBox::Discard || (reply == QMessageBox::Save && save(editor));
}

void Window::closeTab(int index)
{
    if (tabs->count() == 1) {
        close();
        return;
    }
    auto editor = qobject_cast<Editor *>(tabs->widget(index));
    if (editor && confirmClose(editor)) {
        tabs->removeTab(index);
        editor->deleteLater();
    }
}

void Window::closeEvent(QCloseEvent *event)
{
    for (int i = 0; i < tabs->count(); ++i) {
        if (!confirmClose(static_cast<Editor *>(tabs->widget(i)))) {
            event->ignore();
            return;
        }
    }
    QSettings settings;
    if (!isFullScreen())
        settings.setValue("geometry", saveGeometry());
    settings.setValue("split", split->saveState());
    settings.setValue("outline", outlineAction->isChecked());
    event->accept();
}

void Window::changeEvent(QEvent *event)
{
    QMainWindow::changeEvent(event);
    if (event->type() == QEvent::ApplicationPaletteChange || event->type() == QEvent::ApplicationFontChange) {
        for (Editor *editor : findChildren<Editor *>())
            editor->applyStyle();
    }
}

void Window::zoom(int delta)
{
    auto style = Typography::current();
    const QString key = current()->mode == Editor::Source ? "sourceFontSize" : "fontSize";
    style[key] = delta ? qBound(6, style[key].toInt() + delta, 144) : Typography::defaults()[key].toInt();
    Typography::set(style);
}

void Window::insertLink(bool image)
{
    auto editor = current();
    QDialog dialog(this);
    dialog.setWindowTitle(image ? "Insert Image" : "Insert Link");
    auto form = new QFormLayout(&dialog);
    auto location = new QLineEdit;
    location->setMinimumWidth(330);
    location->setPlaceholderText(image ? "images/photo.jpg or https://…" : "https://example.com");
    auto row = new QHBoxLayout;
    row->addWidget(location);
    if (image) {
        auto browse = new QToolButton;
        browse->setIcon(icon("document-open"));
        browse->setToolTip("Choose a local image");
        row->addWidget(browse);
        connect(browse, &QToolButton::clicked, &dialog, [&, editor] {
            if (editor->doc.path.isEmpty()) {
                QMessageBox::information(&dialog, "Insert Image", "Save the Markdown document before choosing a local image.");
                return;
            }
            auto path = QFileDialog::getOpenFileName(&dialog, "Choose Image", editor->doc.folder(),
                                                     "Images (*.png *.jpg *.jpeg *.webp *.gif *.svg *.avif);;All files (*)");
            if (path.isEmpty())
                return;
            const QString relative = editor->doc.relativeFile(path);
            if (relative.isEmpty())
                QMessageBox::information(&dialog, "Insert Image", "Choose an image inside the document’s folder.");
            else
                location->setText(QString::fromLatin1(QUrl::toPercentEncoding(relative, "/")));
        });
    }
    form->addRow(image ? "&Image" : "&Address", row);
    auto label = new QLineEdit;
    form->addRow(image ? "&Description" : "&Text", label);
    if (!image && !editor->selectedText().isEmpty()) {
        label->setText(editor->selectedText());
        label->setReadOnly(true);
    }
    auto buttons = new QDialogButtonBox(QDialogButtonBox::Ok | QDialogButtonBox::Cancel);
    auto ok = buttons->button(QDialogButtonBox::Ok);
    ok->setText("Insert");
    ok->setEnabled(false);
    connect(location, &QLineEdit::textChanged, &dialog, [ok](const QString &text) {
        ok->setEnabled(!text.trimmed().isEmpty());
    });
    connect(buttons, &QDialogButtonBox::accepted, &dialog, &QDialog::accept);
    connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
    form->addRow(buttons);
    if (dialog.exec() == QDialog::Accepted) {
        const QString url = location->text().trimmed();
        if (image)
            editor->command("image", {{"src", url}, {"alt", label->text()}});
        else
            editor->command("link", {{"href", url}, {"text", label->text()}});
    }
}

void Window::print()
{
    auto editor = current();
    if (printing || !editor->ready)
        return;
    if (editor->mode == Editor::Source && !editor->setMode(Editor::Preview))
        return;
    if (!editor->flush())
        return;
    printer.setDocName(editor->doc.title());
    if (QPrintDialog(&printer, this).exec() != QDialog::Accepted)
        return;
    printing = editor;
    updateActions();
    connect(editor->web, &QWebEngineView::printFinished, this, [this](bool success) {
        printing = nullptr;
        statusBar()->showMessage(success ? "Printing complete." : "Printing failed.", 5000);
        updateActions();
    }, Qt::SingleShotConnection);
    editor->web->print(&printer);
}
