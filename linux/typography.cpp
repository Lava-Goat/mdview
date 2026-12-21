// SPDX-License-Identifier: AGPL-3.0-or-later
#include "typography.h"
#include "editor.h"

#include <cmath>
#include <QApplication>
#include <QComboBox>
#include <QDialogButtonBox>
#include <QDoubleSpinBox>
#include <QFontDatabase>
#include <QFontInfo>
#include <QFormLayout>
#include <QGroupBox>
#include <QInputDialog>
#include <QJsonDocument>
#include <QMessageBox>
#include <QPushButton>
#include <QSettings>
#include <QToolButton>

namespace Typography {
QJsonObject defaults()
{
    return {{"fontFamily", "serif"}, {"fontSize", 18}, {"lineHeight", 1.68},
            {"sourceFontFamily", "mono"}, {"sourceFontSize", 15}, {"sourceLineHeight", 1.45},
            {"contentWidth", 720}, {"theme", "system"}};
}

static QJsonObject starters()
{
    auto paper = defaults(), night = defaults(), compact = defaults();
    paper["fontSize"] = 19;
    paper["lineHeight"] = 1.75;
    paper["contentWidth"] = 680;
    paper["theme"] = "light";
    paper["sourceFontSize"] = 14;
    night["fontSize"] = 20;
    night["lineHeight"] = 1.8;
    night["contentWidth"] = 640;
    night["theme"] = "dark";
    compact["fontFamily"] = "sans";
    compact["fontSize"] = 15;
    compact["lineHeight"] = 1.5;
    compact["contentWidth"] = 900;
    compact["sourceFontSize"] = 13;
    compact["sourceLineHeight"] = 1.3;
    return {{"Default", defaults()}, {"Paper", paper}, {"Night Reading", night}, {"Compact", compact}};
}

static QJsonObject read(const QString &key, const QJsonObject &fallback)
{
    const auto data = QJsonDocument::fromJson(QSettings().value(key).toByteArray());
    return data.isObject() ? data.object() : fallback;
}

QJsonObject current()
{
    return read("typography", defaults());
}

void set(const QJsonObject &settings)
{
    QSettings().setValue("typography", QJsonDocument(settings).toJson(QJsonDocument::Compact));
    for (QWidget *widget : QApplication::topLevelWidgets())
        for (Editor *editor : widget->findChildren<Editor *>())
            editor->applyStyle();
}

QFont font(const QJsonObject &settings, bool source)
{
    const auto family = settings[source ? "sourceFontFamily" : "fontFamily"].toString();
    QFont result;
    if (family == "mono")
        result = QFontDatabase::systemFont(QFontDatabase::FixedFont);
    else if (family == "serif")
        result = QFont(QFontInfo(QFont("serif")).family());
    else if (family == "sans")
        result = QApplication::font();
    else
        result = QFont(family);
    result.setPixelSize(settings[source ? "sourceFontSize" : "fontSize"].toInt(16));
    return result;
}

QPalette palette(const QJsonObject &settings)
{
    auto p = QApplication::palette();
    const QString theme = settings["theme"].toString();
    if (theme != "system") {
        const bool dark = theme == "dark";
        p.setColor(QPalette::Base, QColor(dark ? "#1b1e20" : "#ffffff"));
        p.setColor(QPalette::Text, QColor(dark ? "#eff0f1" : "#232629"));
        p.setColor(QPalette::Link, QColor(dark ? "#6dbcf1" : "#0069aa"));
    }
    return p;
}

QJsonObject colors(const QPalette &p)
{
    const auto paper = p.base().color(), ink = p.text().color();
    auto tint = [paper](QColor c, double alpha) {
        return QColor::fromRgbF(std::lerp(paper.redF(), c.redF(), alpha),
                                std::lerp(paper.greenF(), c.greenF(), alpha),
                                std::lerp(paper.blueF(), c.blueF(), alpha)).name();
    };
    return {{"paper", paper.name()}, {"ink", ink.name()}, {"accent", p.link().color().name()},
            {"muted", tint(ink, .64)}, {"quote", tint(ink, .8)}, {"code", tint(ink, .055)},
            {"rule", tint(ink, .19)}, {"select", p.highlight().color().name()},
            {"selected-ink", p.highlightedText().color().name()}};
}

void configure(QWidget *parent)
{
    QDialog dialog(parent);
    dialog.setWindowTitle("Typography");
    auto layout = new QVBoxLayout(&dialog);
    auto styleRow = new QHBoxLayout;
    auto styles = new QComboBox;
    styles->setAccessibleName("Typography style");
    auto save = new QPushButton(QIcon::fromTheme("document-save-as"), "Save As…");
    auto remove = new QToolButton;
    remove->setIcon(QIcon::fromTheme("edit-delete"));
    remove->setToolTip("Delete style");
    styleRow->addWidget(styles, 1);
    styleRow->addWidget(save);
    styleRow->addWidget(remove);
    layout->addLayout(styleRow);

    QJsonObject saved = read("styles", starters());
    const auto original = current();
    auto settings = original;
    QMap<QString, QComboBox *> choices;
    QMap<QString, QDoubleSpinBox *> numbers;
    auto group = [&](const QString &label) {
        auto box = new QGroupBox(label);
        layout->addWidget(box);
        auto form = new QFormLayout(box);
        form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        return form;
    };
    auto family = [&](QFormLayout *form, const QString &key) {
        auto combo = new QComboBox;
        combo->addItem("System Serif", "serif");
        combo->addItem("System Sans Serif", "sans");
        combo->addItem("System Monospace", "mono");
        combo->insertSeparator(3);
        for (const auto &name : QFontDatabase::families())
            combo->addItem(name, name);
        combo->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
        combo->setMinimumContentsLength(21);
        form->addRow("&Typeface", combo);
        choices.insert(key, combo);
    };
    auto number = [&](QFormLayout *form, const QString &label, const QString &key,
                      double low, double high, double step) {
        auto spin = new QDoubleSpinBox;
        spin->setDecimals(step < 1 ? 2 : 0);
        if (step >= 1)
            spin->setSuffix(" px");
        spin->setRange(low, high);
        spin->setSingleStep(step);
        form->addRow(label, spin);
        numbers.insert(key, spin);
    };
    auto reading = group("Preview and Edit");
    family(reading, "fontFamily");
    number(reading, "Text si&ze", "fontSize", 6, 144, 1);
    number(reading, "&Line spacing", "lineHeight", 1.2, 2.4, .05);
    number(reading, "Page &width", "contentWidth", 440, 1200, 20);
    auto source = group("Source");
    family(source, "sourceFontFamily");
    number(source, "Text size", "sourceFontSize", 6, 144, 1);
    number(source, "Line spacing", "sourceLineHeight", 1.0, 2.4, .05);
    auto theme = new QComboBox;
    theme->addItem("System", "system");
    theme->addItem("Light", "light");
    theme->addItem("Dark", "dark");
    auto themeRow = new QFormLayout;
    themeRow->addRow("&Document colors", theme);
    layout->addLayout(themeRow);
    choices.insert("theme", theme);
    auto buttons = new QDialogButtonBox(QDialogButtonBox::RestoreDefaults | QDialogButtonBox::Close);
    layout->addWidget(buttons);

    auto identify = [&] {
        QString match;
        for (auto it = saved.begin(); it != saved.end(); ++it)
            if (it.value().toObject() == settings)
                match = it.key();
        styles->setCurrentIndex(match.isEmpty() ? 0 : styles->findText(match));
        remove->setEnabled(!match.isEmpty());
    };
    auto refresh = [&] {
        styles->clear();
        styles->addItem("Custom");
        styles->addItems(saved.keys());
        for (auto [key, choice] : choices.asKeyValueRange())
            choice->setCurrentIndex(choice->findData(settings[key].toString()));
        for (auto [key, spin] : numbers.asKeyValueRange()) {
            QSignalBlocker block(spin);
            spin->setValue(settings[key].toDouble());
        }
        identify();
    };
    auto persist = [&] {
        QSettings().setValue("styles", QJsonDocument(saved).toJson(QJsonDocument::Compact));
        refresh();
    };
    for (auto [key, choice] : choices.asKeyValueRange()) {
        QObject::connect(choice, &QComboBox::activated, &dialog, [&, key = key, choice = choice] {
            settings[key] = choice->currentData().toString();
            set(settings);
            identify();
        });
    }
    for (auto [key, spin] : numbers.asKeyValueRange()) {
        QObject::connect(spin, &QDoubleSpinBox::valueChanged, &dialog, [&, key = key](double value) {
            settings[key] = value;
            set(settings);
            identify();
        });
    }
    QObject::connect(styles, &QComboBox::activated, &dialog, [&](int index) {
        settings = index ? saved[styles->currentText()].toObject() : original;
        refresh();
        set(settings);
    });
    QObject::connect(save, &QPushButton::clicked, &dialog, [&] {
        const QString name = QInputDialog::getText(&dialog, "Save Typography Style", "Style name").trimmed();
        if (name.isEmpty() || name == "Custom")
            return;
        if (saved.contains(name) && QMessageBox::question(&dialog, "Replace Style",
                "Replace the existing style “" + name + "”?") != QMessageBox::Yes)
            return;
        saved[name] = settings;
        persist();
        styles->setCurrentText(name);
    });
    QObject::connect(remove, &QToolButton::clicked, &dialog, [&] {
        const QString name = styles->currentText();
        if (QMessageBox::question(&dialog, "Delete Style", "Delete “" + name + "”?") == QMessageBox::Yes) {
            saved.remove(name);
            persist();
        }
    });
    QObject::connect(buttons->button(QDialogButtonBox::RestoreDefaults), &QPushButton::clicked, &dialog, [&] {
        settings = defaults();
        set(settings);
        refresh();
    });
    QObject::connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::accept);
    refresh();
    dialog.exec();
}
}
