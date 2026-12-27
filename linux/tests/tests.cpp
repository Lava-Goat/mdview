// SPDX-License-Identifier: AGPL-3.0-or-later
#include "editor.h"
#include "window.h"
#include <QLineEdit>
#include <QTreeWidget>
#include "typography.h"

#include <QApplication>
#include <QComboBox>
#include <QDialog>
#include <QFile>
#include <QMessageBox>
#include <QSettings>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>
#include <QTextBlock>

namespace {
QVariant evaluate(Editor &editor, const QString &js)
{
    QVariant value;
    QEventLoop loop;
    editor.web->page()->runJavaScript(js, [&](const QVariant &v) { value = v; loop.quit(); });
    loop.exec();
    return value;
}
}

class Tests : public QObject {
    Q_OBJECT
private slots:

    void localImages()
    {
        QTemporaryDir dir;
        QDir tmp(dir.path());
        QVERIFY(tmp.mkdir("docs"));
        QVERIFY(QFile::copy(":/mdview.png", tmp.filePath("docs/my picture.png")));
        QVERIFY(QFile::copy(":/mdview.png", tmp.filePath("external.png")));
        QVERIFY(QFile::link(tmp.filePath("external.png"), tmp.filePath("docs/link.png")));
        Document doc;
        doc.text = "# Photos\n\n![Inside](my%20picture.png)\n\n![Outside](link.png)\n\n"
                   "<script>window.executed = true;</script>\n";
        QString error;
        QVERIFY(doc.write(tmp.filePath("docs/example.md"), error));
        Editor editor(doc, Editor::Preview);
        editor.show();
        QTRY_VERIFY_WITH_TIMEOUT(editor.ready, 10000);
        QTRY_COMPARE(evaluate(editor, "document.querySelectorAll('img[data-original-src]').length").toInt(), 2);
        QTRY_VERIFY(evaluate(editor, "document.querySelectorAll('img[data-original-src]')[0].naturalWidth > 0").toBool());
        QTRY_VERIFY(evaluate(editor, "document.querySelectorAll('img[data-original-src]')[1].hidden").toBool());
        QVERIFY(!evaluate(editor, "!!window.executed").toBool());
    }

    void session()
    {
        QSettings().remove("outline");
        Window window;
        window.setAttribute(Qt::WA_DeleteOnClose, false);
        window.welcome();
        window.resize(1100, 820);
        window.show();
        window.activateWindow();
        auto editor = window.current();
        QTRY_VERIFY_WITH_TIMEOUT(editor->ready, 10000);
        QTRY_COMPARE(editor->headings.size(), 4);
        auto shot = [&window](const QString &name) {
            const auto folder = qEnvironmentVariable("MDVIEW_SCREENSHOTS");
            if (!folder.isEmpty()) {
                QTest::qWait(500);
                QVERIFY(window.grab().save(QDir(folder).filePath(name + ".png")));
            }
        };
        shot("preview");
        auto tree = window.findChild<QTreeWidget *>();
        QVERIFY(tree);
        QCOMPARE(tree->topLevelItemCount(), 0);
        QTest::keyClick(&window, Qt::Key_F4);
        QVERIFY(tree->isVisible());
        QCOMPARE(tree->topLevelItemCount(), 1);
        QCOMPARE(tree->topLevelItem(0)->childCount(), 3);
        QTest::keyClick(&window, Qt::Key_2, Qt::ControlModifier);
        QTRY_COMPARE(editor->mode, Editor::Edit);
        QTest::keyClick(&window, Qt::Key_F, Qt::ControlModifier);
        auto query = window.findChild<QLineEdit *>();
        QVERIFY(query && query->isVisible());
        QTest::keyClicks(query, "Markdown");
        QTRY_VERIFY(editor->matches > 1);
        QTest::keyClick(query, Qt::Key_Enter);
        QTRY_COMPARE(editor->matchIndex, 2);
        shot("edit");
        QTest::keyClick(query, Qt::Key_Escape);
        QTest::keyClick(query, Qt::Key_Escape);
        QVERIFY(!query->isVisible());
        QTest::keyClick(&window, Qt::Key_3, Qt::ControlModifier);
        QTRY_COMPARE(editor->mode, Editor::Source);
        shot("source");
        auto dark = Typography::current();
        dark["theme"] = "dark";
        Typography::set(dark);
        QTest::keyClick(&window, Qt::Key_1, Qt::ControlModifier);
        QTRY_COMPARE(editor->mode, Editor::Preview);
        shot("night");
        Typography::set(Typography::defaults());

        QTemporaryDir dir;
        QString path = dir.filePath("example.md");
        Document doc;
        doc.text = "# A title\n\nOne two three\n";
        QString error;
        QVERIFY(doc.write(path, error));
        window.open(path);
        QVERIFY(window.current() != editor);
        QTRY_VERIFY_WITH_TIMEOUT(window.current()->ready, 10000);
        QTest::keyClick(&window, Qt::Key_3, Qt::ControlModifier);
        auto source = window.current()->source;
        source->moveCursor(QTextCursor::End);
        QTest::keyClicks(source, "four");
        QTest::keyClick(source, Qt::Key_S, Qt::ControlModifier);
        QVERIFY(doc.read(path, error));
        QVERIFY(doc.text.endsWith("four"));
        QTest::keyClick(source, Qt::Key_W, Qt::ControlModifier);
        QTRY_COMPARE(window.current(), editor);
        QVERIFY(window.close());
    }

    void typingAndSaving()
    {
        QTemporaryDir tmp;
        const auto file = tmp.filePath("notes.md");
        QString reason;
        Document doc;
        QVERIFY(doc.write(file, reason));
        Window window;
        window.setAttribute(Qt::WA_DeleteOnClose, false);
        window.open(file);
        window.show();
        window.activateWindow();
        auto editor = window.current();
        QTRY_VERIFY_WITH_TIMEOUT(editor->ready, 10000);
        QTest::keyClick(&window, Qt::Key_2, Qt::ControlModifier);
        QTRY_VERIFY(evaluate(*editor, "document.activeElement.isContentEditable").toBool());
        auto input = editor->web->focusProxy();
        QVERIFY(input);
        QTest::keyClicks(input, "KDE");
        QTest::keyClick(input, Qt::Key_S, Qt::ControlModifier);
        QVERIFY(doc.read(file, reason));
        QCOMPARE(doc.text.trimmed(), QString("KDE"));
        QVERIFY(!editor->doc.modified());
        QTest::keyClick(input, Qt::Key_3, Qt::ControlModifier);
        QTRY_COMPARE(editor->mode, Editor::Source);
        editor->source->moveCursor(QTextCursor::End);
        editor->source->insertPlainText("Changed");
        QTimer::singleShot(50, &window, [] {
            if (auto prompt = qobject_cast<QMessageBox *>(QApplication::activeModalWidget()))
                prompt->reject();
        });
        QVERIFY(!window.close());
        QVERIFY(window.isVisible());
        QVERIFY(editor->doc.modified());
        QSettings().setValue("autosave", true);
        QTRY_VERIFY_WITH_TIMEOUT(!editor->doc.modified(), 7500);
        QSettings().remove("autosave");
        QVERIFY(doc.read(file, reason));
        QVERIFY(doc.text.endsWith("Changed"));
        QVERIFY(window.close());
    }

    void encodings()
    {
        QString error;
        for (QByteArray prefix : {QByteArray(), QByteArray("\xef\xbb\xbf"), QByteArray("\xff\xfe"), QByteArray("\xfe\xff")}) {
            auto encoding = prefix.size() == 2 ? (prefix[0] == char(0xff) ? QStringConverter::Utf16LE : QStringConverter::Utf16BE)
                                               : QStringConverter::Utf8;
            QStringEncoder encoder(encoding);
            QByteArray bytes = prefix;
            bytes += encoder(QString("café ☕\r\n日本語\r\n"));
            Document doc;
            QVERIFY(doc.decode(bytes, error));
            QCOMPARE(doc.text, QString("café ☕\n日本語\n"));
            QCOMPARE(doc.encode(), bytes);
            doc.text += "x\n";
            bytes += encoder(QString("x\r\n"));
            QCOMPARE(doc.encode(), bytes);
        }
        Document doc;
        QVERIFY(doc.decode("a\nb\rc\r\n", error));
        QCOMPARE(doc.encode(), QByteArray("a\nb\rc\r\n"));
        QVERIFY(!doc.decode(QByteArray("a\0b", 3), error));
        QVERIFY(!doc.decode("\xff\xfe!", error));
        QVERIFY(!doc.decode("\xc3", error));
        QCOMPARE(doc.encode(), QByteArray("a\nb\rc\r\n"));
    }

    void outline()
    {
        auto headings = sourceHeadings("---\n# ignore\n---\n# Heading ##\n\nBody\n---\n"
                                       "~~~~\n## ignore\n~~~\n# ignore\n~~~~\n    # ignore\n### End");
        QCOMPARE(headings.size(), 3);
        QCOMPARE(headings.first().toObject()["title"].toString(), QString("Heading"));
        QCOMPARE(headings.at(1).toObject()["level"].toInt(), 2);
        QCOMPARE(headings.last().toObject()["title"].toString(), QString("End"));
        QCOMPARE(countWords("KDE’s 3 views\n東京"), 4);
        headings = sourceHeadings("---\n# Visible\n\nRésumé\n===\n");
        QCOMPARE(headings.size(), 2);
        QCOMPARE(headings.first().toObject()["position"].toInt(), 4);
        QCOMPARE(headings.last().toObject()["title"].toString(), QString("Résumé"));
        headings = sourceHeadings("---\n  ---\n# Not a heading\n...\n# Visible");
        QCOMPARE(headings.size(), 1);
        QCOMPARE(headings.first().toObject()["title"].toString(), QString("Visible"));
    }

    void files()
    {
        QTemporaryDir tmp;
        QVERIFY(tmp.isValid());
        QDir dir(tmp.path());
        QVERIFY(dir.mkdir("notes"));
        const QString path = dir.filePath("notes/one.md");
        Document doc;
        QString error;
        doc.text = "Hello";
        QVERIFY(doc.write(path, error));
        QVERIFY(!doc.modified());
        Document second;
        QVERIFY(second.read(path, error));
        QCOMPARE(second.text, doc.text);
        QVERIFY(!second.changedOnDisk());
        doc.text.append(QChar::Null);
        QVERIFY(!doc.write(path, error));
        QVERIFY(doc.modified());
        QVERIFY(!second.changedOnDisk());
        doc.text = QString(QChar(0xd800));
        QVERIFY(!doc.write(path, error));
        QVERIFY(!second.changedOnDisk());
        doc.text = "revised";
        QVERIFY(doc.write(path, error));
        QVERIFY(second.changedOnDisk());
        QVERIFY(doc.write(dir.filePath("other.md"), error));
        QVERIFY(QFile::link(doc.path, dir.filePath("notes/escape")));
        QCOMPARE(second.relativeFile(path), QString("one.md"));
        QVERIFY(second.relativeFile(doc.path).isEmpty());
        QVERIFY(second.relativeFile(dir.filePath("notes/escape")).isEmpty());
    }

    void visualEditing()
    {
        Document doc;
        QString error;
        QVERIFY(doc.decode("# Main\r\n\r\nHello\r\n\r\n## More\r\n\r\nHello\r\n", error));
        Editor editor(doc, Editor::Preview);
        editor.resize(1000, 700);
        editor.show();
        QTRY_VERIFY_WITH_TIMEOUT(editor.ready, 10000);
        QTRY_COMPARE(editor.headings.size(), 2);
        QCOMPARE(evaluate(editor, "document.querySelector('h1').textContent").toString(), QString("Main"));
        editor.find("Hello");
        QTRY_COMPARE(editor.matches, 2);
        editor.find("Hello", 1);
        QTRY_COMPARE(editor.matchIndex, 2);
        editor.command("bold");
        QVERIFY(editor.flush());
        QVERIFY(editor.doc.text.endsWith("**Hello**\n"));
        QVERIFY(editor.doc.encode().endsWith("**Hello**\r\n"));
        editor.command("undo");
        QVERIFY(editor.flush());
        QCOMPARE(editor.doc.text, doc.text);
        QVERIFY(editor.setMode(Editor::Source));
        editor.source->moveCursor(QTextCursor::End);
        editor.source->insertPlainText("\n# Another");
        QVERIFY(editor.setMode(Editor::Preview));
        QTRY_COMPARE(editor.headings.size(), 3);
        QCOMPARE(evaluate(editor, "document.querySelectorAll('h1').length").toInt(), 2);
        editor.find("Another");
        QTRY_COMPARE(editor.matches, 1);
        QVERIFY(editor.setMode(Editor::Source));
        editor.find("hello");
        QCOMPARE(editor.matches, 2);
        QCOMPARE(editor.selectedText(), QString("Hello"));
        editor.find("hello", -1);
        QCOMPARE(editor.matchIndex, 2);
        editor.navigate(editor.headings.last().toObject());
        QCOMPARE(editor.source->textCursor().block().text(), QString("# Another"));
    }

    void failedVisualLoad()
    {
        Document doc;
        QString error;
        QVERIFY(doc.decode("Old text", error));
        Editor editor(doc, Editor::Edit);
        editor.show();
        QTRY_VERIFY_WITH_TIMEOUT(editor.ready, 10000);
        QVERIFY(editor.setMode(Editor::Source));
        editor.source->setPlainText("Keep these changes");
        QVERIFY(evaluate(editor, "window.mdview.load = () => {"
                                 "window.webkit.messageHandlers.mdview.postMessage({type:'change',markdown:'stale'});"
                                 "return false; }; true").toBool());
        QVERIFY(editor.setMode(Editor::Edit));
        // A save immediately after the switch may race the load callback.
        editor.flush();
        QTRY_COMPARE(editor.mode, Editor::Source);
        QVERIFY(!editor.ready);
        QCOMPARE(editor.doc.text, QString("Keep these changes"));
        QCOMPARE(editor.source->toPlainText(), editor.doc.text);
        QVERIFY(editor.doc.modified());
    }

    void sourceFindAndAutosave()
    {
        Document doc;
        QString error;
        QVERIFY(doc.decode("One two ONE", error));
        Editor editor(doc, Editor::Source);
        editor.find("one");
        QCOMPARE(editor.matches, 2);
        QCOMPARE(editor.selectedText(), QString("One"));
        editor.find("one", -1);
        QCOMPARE(editor.selectedText(), QString("ONE"));
        editor.source->insertPlainText("three");
        QVERIFY(editor.prepareAutosave());
        QCOMPARE(editor.doc.text, QString("One two three"));
        QCOMPARE(editor.matches, 1);
        QCOMPARE(editor.matchIndex, 0);
        editor.find("one", 1);
        QCOMPARE(editor.selectedText(), QString("One"));
        editor.source->insertPlainText("four");
        QTRY_COMPARE(editor.matches, 0);
        editor.find("three");
        QCOMPARE(editor.matches, 1);
        QCOMPARE(editor.selectedText(), QString("three"));
    }

    void sourceRoundTrip()
    {
        Document doc;
        QString error;
        const QByteArray bytes = QString("A\u00a0word\u2029another\r\n\n").toUtf8();
        QVERIFY(doc.decode(bytes, error));
        Editor editor(doc, Editor::Source);
        QVERIFY(editor.flush());
        QVERIFY(!editor.doc.modified());
        QCOMPARE(editor.doc.encode(), bytes);
    }

    void typographyAndPrint()
    {
        Window window;
        window.setAttribute(Qt::WA_DeleteOnClose, false);
        window.welcome();
        window.show();
        auto editor = window.current();
        QTRY_VERIFY_WITH_TIMEOUT(editor->ready, 10000);
        QTRY_COMPARE(editor->headings.size(), 4);
        QTimer::singleShot(100, &window, [&] {
            auto dialog = qobject_cast<QDialog *>(QApplication::activeModalWidget());
            QVERIFY(dialog);
            QTimer::singleShot(100, dialog, &QDialog::accept);
            auto styles = dialog->findChild<QComboBox *>();
            QVERIFY(styles);
            const int index = styles->findText("Night Reading");
            QVERIFY(index >= 0);
            styles->setCurrentIndex(index);
            emit styles->activated(index);
        });
        Typography::configure(&window);
        QCOMPARE(Typography::current()["theme"].toString(), QString("dark"));
        QCOMPARE(evaluate(*editor, "getComputedStyle(document.querySelector('.ProseMirror')).fontSize").toString(),
                 QString("20px"));
        QVERIFY(!editor->doc.modified());
        QTemporaryDir dir;
        const QString file = dir.filePath("print.pdf");
        QSignalSpy printed(editor->web, &QWebEngineView::pdfPrintingFinished);
        editor->web->printToPdf(file);
        QVERIFY(printed.wait(10000));
        QVERIFY(printed.first().at(1).toBool());
        QFile pdf(file);
        QVERIFY(pdf.open(QIODevice::ReadOnly));
        QCOMPARE(pdf.read(5), QByteArray("%PDF-"));
        Typography::set(Typography::defaults());
    }
};

int main(int argc, char **argv)
{
    Editor::registerScheme();
    QApplication app(argc, argv);
    QIcon::setFallbackThemeName("breeze");
    QTemporaryDir dir;
    QSettings::setPath(QSettings::NativeFormat, QSettings::UserScope, dir.path());
    app.setOrganizationName("mdview-tests");
    Tests tests;
    return QTest::qExec(&tests, argc, argv);
}

#include "tests.moc"
