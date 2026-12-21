// SPDX-License-Identifier: AGPL-3.0-or-later
#pragma once

#include <QJsonArray>
#include <QStringConverter>

struct Document {
    QString path;
    QString text;
    QString saved;
    QByteArray original;
    QByteArray bom;
    QStringConverter::Encoding encoding = QStringConverter::Utf8;
    QString ending = "\n";

    bool modified() const { return text != saved; }
    QString title() const;
    QString folder() const;
    bool read(const QString &fileName, QString &error);
    bool decode(const QByteArray &bytes, QString &error);
    QByteArray encode() const;
    bool changedOnDisk() const;
    bool write(const QString &fileName, QString &error);
    QString relativeFile(const QString &fileName) const;
};

bool isMarkdown(const QString &path);
QJsonArray sourceHeadings(const QString &text);
int countWords(const QString &text);
