// SPDX-License-Identifier: AGPL-3.0-or-later
#pragma once

#include "editor.h"
#include <QMainWindow>
#include <QPrinter>

class QTreeWidget;
class QTabWidget;
class QSplitter;
class QLabel;
class QToolButton;
class QLineEdit;

class Window final : public QMainWindow {
    Q_OBJECT
public:
    Window();
    ~Window() override;
    Editor *current() const;
    void open(const QString &path);
    void newTab(Document doc = {}, Editor::Mode mode = Editor::Edit);
    void welcome();
    void changeEvent(QEvent *event) override;

protected:
    void closeEvent(QCloseEvent *event) override;

private:
    void buildActions();
    void buildFindBar();
    void showFind(bool visible);
    void findStep(int step);
    void updateActions();
    void updateOutline();
    void switchTab();
    void recent(const QString &path);
    void chooseFiles();
    bool save(Editor *editor, bool saveAs = false);
    void autosave(Editor *editor);
    void moveDocument();
    void revert();
    void duplicate();
    bool confirmClose(Editor *editor);
    void closeTab(int index);
    void insertLink(bool image);
    void print();
    void zoom(int delta);

    QTabWidget *tabs;
    QSplitter *split;
    QTreeWidget *outline;
    QLabel *status, *count, *matches, *encoding;
    QWidget *findBar;
    QLineEdit *query;
    QAction *undo, *redo, *revertAction, *moveAction, *outlineAction, *printAction;
    QAction *modes[3];
    QMap<QString, QAction *> formatting;
    QMenu *formatMenu;
    QToolButton *insert;
    QPrinter printer;
    Editor *printing = nullptr;
};
