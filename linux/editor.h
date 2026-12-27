// SPDX-License-Identifier: AGPL-3.0-or-later
#pragma once

#include "document.h"
#include <QJsonObject>
#include <QStackedWidget>
#include <QTextEdit>
#include <QTimer>
#include <QWebEngineView>

namespace KSyntaxHighlighting { class SyntaxHighlighter; }

// Keep the web channel surface small. The editor can post notifications only.
class Bridge final : public QObject {
    Q_OBJECT
public:
    using QObject::QObject;
public slots:
    void post(const QJsonObject &message) { emit received(message); }
signals:
    void received(const QJsonObject &message);
};

class Editor final : public QStackedWidget {
    Q_OBJECT
public:
    enum Mode { Preview, Edit, Source };
    static void registerScheme();
    explicit Editor(Document document, Mode initialMode, QWidget *parent = nullptr);
    ~Editor() override;

    Document doc;
    Mode mode;
    QWebEngineView *web;
    QTextEdit *source;
    QJsonArray headings;
    QJsonObject selection;
    bool ready = false;
    int words = 0, matches = 0, matchIndex = 0;
    bool canUndo = false, canRedo = false;

    bool flush();
    bool prepareAutosave();
    bool setMode(Mode target);
    void focusEditor();
    void reload();
    void locationChanged();
    void applyStyle();
    void command(const QString &name, const QJsonObject &payload = {});
    void navigate(const QJsonObject &heading);
    void find(const QString &query, int step = 0);
    void insertFile(const QString &fileName);
    void editAction(QWebEnginePage::WebAction action);
    QString selectedText() const;

signals:
    void updated();
    void outlineChanged();
    void message(const QString &text);
    void openFile(const QString &path);

private:
    bool eventFilter(QObject *target, QEvent *event) override;
    void receive(const QJsonObject &message);
    void js(const QString &method, const QJsonArray &args = {});
    void openLink(const QUrl &url);
    void loadSource();
    void updateSource();
    void updateSourceMatches();
    void loadWeb(bool preserveHistory);
    void setLineHeight();
    void fallback();

    QWebEngineProfile *profile;
    KSyntaxHighlighting::SyntaxHighlighter *highlight;
    QTimer sourceTimer;
    QString webText;
    int loadSerial = 0;
    QJsonArray webHeadings;
    QString search;
    QList<int> sourceHits;
    bool flushing = false;
    bool failed = false;
};
