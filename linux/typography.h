// SPDX-License-Identifier: AGPL-3.0-or-later
#pragma once

#include <QJsonObject>
#include <QWidget>

namespace Typography {
QJsonObject defaults();
QJsonObject current();
void set(const QJsonObject &settings);
void configure(QWidget *parent);
QFont font(const QJsonObject &settings, bool source);
QPalette palette(const QJsonObject &settings);
QJsonObject colors(const QPalette &palette);
}
