// SPDX-License-Identifier: AGPL-3.0-or-later
#include "window.h"

#include <QApplication>
#include <QCommandLineParser>
#include <QSettings>

int main(int argc, char **argv)
{
    Editor::registerScheme();
    QApplication app(argc, argv);
    app.setOrganizationName("Lava Goat Software");
    app.setOrganizationDomain("jonerik.com");
    app.setApplicationName("mdview");
    app.setApplicationVersion(MDVIEW_VERSION);
    app.setDesktopFileName("com.jonerik.mdview");
    app.setWindowIcon(QIcon(":/mdview.png"));
    QIcon::setFallbackThemeName("breeze");

    QCommandLineParser parser;
    parser.setApplicationDescription("Read and edit Markdown documents.");
    parser.addHelpOption();
    parser.addVersionOption();
    parser.addPositionalArgument("files", "Local Markdown files to open.", "[files…]");
    parser.process(app);

    auto window = new Window;
    for (const QString &file : parser.positionalArguments())
        window->open(file);
    if (!window->current()) {
        if (parser.positionalArguments().isEmpty() && !QSettings().value("welcomeShown").toBool()) {
            window->welcome();
            QSettings().setValue("welcomeShown", true);
        } else {
            window->newTab();
        }
    }
    window->show();
    return app.exec();
}
