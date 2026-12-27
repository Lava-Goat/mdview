// SPDX-License-Identifier: AGPL-3.0-or-later
#include "document.h"

#include <QDir>
#include <QFile>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStringTokenizer>

QString Document::title() const
{
    return path.isEmpty() ? QStringLiteral("Untitled") : QFileInfo(path).fileName();
}

QString Document::folder() const
{
    return path.isEmpty() ? QString() : QFileInfo(path).absolutePath();
}

bool Document::read(const QString &fileName, QString &error)
{
    QFile file(fileName);
    if (!QFileInfo(file).isFile() || !file.open(QIODevice::ReadOnly)) {
        error = QFileInfo(file).isFile() ? file.errorString() : "This is not a regular file.";
        return false;
    }
    const QByteArray bytes = file.readAll();
    if (file.error() != QFileDevice::NoError) {
        error = file.errorString();
        return false;
    }
    if (!decode(bytes, error))
        return false;
    path = QFileInfo(file).canonicalFilePath();
    return true;
}

bool Document::decode(const QByteArray &bytes, QString &error)
{
    Document doc;
    if (bytes.startsWith("\xff\xfe")) {
        doc.bom = bytes.left(2);
        doc.encoding = QStringConverter::Utf16LE;
    } else if (bytes.startsWith("\xfe\xff")) {
        doc.bom = bytes.left(2);
        doc.encoding = QStringConverter::Utf16BE;
    } else if (bytes.startsWith("\xef\xbb\xbf")) {
        doc.bom = bytes.left(3);
    }

    QStringDecoder decoder(doc.encoding, QStringConverter::Flag::Stateless
                                         | QStringConverter::Flag::ConvertInitialBom);
    QString text = decoder(QByteArrayView(bytes).sliced(doc.bom.size()));
    if (decoder.hasError() || !text.isValidUtf16() || text.contains(QChar::Null)
        || (doc.bom.size() == 2 && bytes.size() % 2 != 0)) {
        error = "Open a UTF-8 file or a UTF-16 file with a byte order mark.";
        return false;
    }

    // Both editors work with LF. Keep the exact input for unedited mixed-ending files.
    if (text.contains("\r\n"))
        doc.ending = "\r\n";
    else if (text.contains('\r') && !text.contains('\n'))
        doc.ending = "\r";
    doc.text = doc.saved = text.replace("\r\n", "\n").replace('\r', '\n');
    doc.original = bytes;
    *this = std::move(doc);
    return true;
}

QByteArray Document::encode() const
{
    if (!modified())
        return original;
    QStringEncoder encoder(encoding);
    QString output = text;
    if (ending != "\n")
        output.replace("\n", ending);
    QByteArray body = encoder(output);
    return bom + body;
}

bool Document::changedOnDisk() const
{
    if (path.isEmpty())
        return false;
    QFile file(path);
    return !QFileInfo(file).isFile() || !file.open(QIODevice::ReadOnly)
        || file.readAll() != original || file.error() != QFileDevice::NoError;
}

bool Document::write(const QString &fileName, QString &error)
{
    // Match decode(): a paste must not replace a good file with one that
    // mdview cannot reopen, or let the encoder truncate an unpaired surrogate.
    if (!text.isValidUtf16() || text.contains(QChar::Null)) {
        error = "The document contains invalid Unicode or a NUL character. Remove it before saving.";
        return false;
    }
    const QByteArray bytes = encode();
    QSaveFile file(fileName);
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit()) {
        error = file.errorString();
        return false;
    }
    original = bytes;
    saved = text;
    path = QFileInfo(fileName).canonicalFilePath();
    return true;
}

QString Document::relativeFile(const QString &fileName) const
{
    if (path.isEmpty() || !QFileInfo(fileName).isFile())
        return {};
    const QString base = QDir(folder()).canonicalPath();
    const QString file = QFileInfo(fileName).canonicalFilePath();
    if (base.isEmpty() || file.isEmpty())
        return {};
    const QString relative = QDir(base).relativeFilePath(file);
    if (relative.startsWith("../") || QDir::isAbsolutePath(relative))
        return {};
    return relative;
}

bool isMarkdown(const QString &path)
{
    static const QStringList extensions{"md", "markdown", "mdown", "mkd", "mkdn"};
    return extensions.contains(QFileInfo(path).suffix().toLower());
}

int countWords(const QString &text)
{
    static const QRegularExpression pattern(R"([\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)*)");
    int words = 0;
    auto matches = pattern.globalMatch(text);
    while (matches.hasNext()) {
        matches.next();
        ++words;
    }
    return words;
}

// The native outline uses UTF-16 offsets, matching QTextCursor. As in SourceOutline.swift,
// ignore front matter, indented code and fenced examples, including longer outer fences.
QJsonArray sourceHeadings(const QString &text)
{
    static const QRegularExpression heading(R"(^ {0,3}(#{1,6})(?:[ \t]+(.*))?$)");
    static const QRegularExpression closing(R"((?:^|[ \t]+)#+$)");
    static const QRegularExpression underline(R"(^ {0,3}(=+|-+)\s*$)");
    static const QRegularExpression opening(R"(^ {0,3}(`{3,}(?!`)|~{3,})(.*)$)");
    static const QRegularExpression frontEnd(R"(\n(?:---|\.\.\.)[ \t]*(?:\n|$))");
    static const QRegularExpression excluded(R"(^(?: {4}|\t)|^\s*(?:[#>|<]|(?:[-+*]|\d{1,9}[.)])(?:\s|$)|([-*_])(?:\s*\1){2,}\s*$))");
    QJsonArray result;
    QString fence;
    QStringView paragraph;
    int previous = 0, offset = 0, firstContent = 0;
    for (QStringView row : QStringView(text).tokenize(u'\n')) {
        const int position = offset;
        offset += row.size() + 1;
        const QStringView trimmed = row.trimmed();
        // A leading thematic break is front matter only if it has a closer.
        if (position == 0 && trimmed == u"---")
            firstContent = frontEnd.matchView(text).capturedEnd();
        if (position < firstContent)
            continue;
        if (!fence.isEmpty()) {
            if (trimmed.startsWith(fence) && !row.startsWith(u"    ") && !row.startsWith(u'\t')
                && trimmed.count(fence.front()) == trimmed.size())
                fence.clear();
            continue;
        }
        const auto start = opening.matchView(row);
        if (start.hasMatch() && (start.captured(1).startsWith('~') || !start.captured(2).contains('`'))) {
            fence = start.captured(1);
            paragraph = {};
            continue;
        }
        const auto atx = heading.matchView(row);
        if (atx.hasMatch()) {
            const QString title = atx.captured(2).trimmed().remove(closing);
            result.append(QJsonObject{{"level", atx.capturedLength(1)}, {"position", position},
                                      {"title", title.isEmpty() ? "Untitled section" : title}});
        } else if (!paragraph.isEmpty() && underline.matchView(row).hasMatch()) {
            result.append(QJsonObject{{"level", trimmed.front() == '=' ? 1 : 2}, {"position", previous},
                                      {"title", paragraph.toString()}});
            paragraph = {};
            continue;
        }
        paragraph = excluded.matchView(row).hasMatch() ? QStringView() : trimmed;
        previous = position;
    }
    return result;
}
