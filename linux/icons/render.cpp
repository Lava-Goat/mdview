// SPDX-License-Identifier: AGPL-3.0-or-later
#include <QCoreApplication>
#include <QDir>
#include <QImageReader>

// Render the two icon sizes with Qt's own SVG plugin. No display server or fonts required.
int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    const auto args = app.arguments();
    if (args.size() < 5 || !QDir().mkpath(args[3]))
        return 1;
    for (const QString &size : args.mid(4)) {
        const int pixels = size.toInt();
        QImageReader svg(pixels <= 32 ? args[1] : args[2]);
        svg.setScaledSize({pixels, pixels});
        const auto image = svg.read();
        if (image.size() != QSize(pixels, pixels)
            || !image.save(QDir(args[3]).filePath(size + ".png"))) {
            qCritical("Unable to render %d px icon. Check the Qt SVG plugin: %s",
                      pixels, qPrintable(svg.errorString()));
            return 1;
        }
    }
}
