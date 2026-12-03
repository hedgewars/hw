/*
 * Hedgewars, a free turn based strategy game
 * Copyright (c) 2006-2007 Ulyanov Igor <iulyanov@gmail.com>
 * Copyright (c) 2004-2015 Andrey Korotaev <unC0Rr@gmail.com>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; version 2 of the License
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA
 */

#include "hwmap.h"

#include <QBitmap>

#include "hwconsts.h"

HWMap::HWMap(QObject *parent) : TCPBase(false, false, parent) {
  templateFilter = 0;
  m_mapgen = MAPGEN_REGULAR;
  m_maze_size = 0;
  m_feature_size = 50;
  m_previewScale = 1;
}

HWMap::~HWMap() {}

bool HWMap::couldBeRemoved() { return !m_hasStarted; }

void HWMap::getImage(const QString &seed, int filter, MapGenerator mapgen,
                     int maze_size, const QByteArray &drawMapData,
                     QString &script, QString &scriptparam, int feature_size,
                     int previewScale) {
  m_seed = seed;
  m_script = script;
  m_scriptparam = scriptparam;
  templateFilter = filter;
  m_mapgen = mapgen;
  m_maze_size = maze_size;
  m_feature_size = feature_size;
  m_previewScale = previewScale;
  if (mapgen == MAPGEN_DRAWN) m_drawMapData = drawMapData;
  Start(true);
}

QStringList HWMap::getArguments() {
  QStringList arguments;
  arguments << QStringLiteral("--internal");
  arguments << QStringLiteral("--port");
  arguments << QStringLiteral("%1").arg(ipc_port);
  arguments << QStringLiteral("--user-prefix");
  arguments << cfgdir.absolutePath();
  arguments << QStringLiteral("--prefix");
  arguments << datadir.absolutePath();
  arguments << QStringLiteral("--landpreview");
  return arguments;
}

void HWMap::onClientDisconnect() {
  if (readbuffer.size() == 128 * 32 + 1) {
    quint8 *buf = (quint8 *)readbuffer.constData();
    QImage im(buf, 256, 128, QImage::Format_Mono);
    im.setColorCount(2);

    QPixmap px(QSize(256, 128));
    px.fill(Qt::yellow);
    QBitmap bm = QBitmap::fromImage(im);
    px.setMask(bm);

    Q_EMIT HHLimitReceived(buf[128 * 32]);
    Q_EMIT ImageReceived(px);
    return;
  }

  int alphaScale = 0;
  if (readbuffer.size() == 128 * 256 + 1)
    alphaScale = 1;
  else if (readbuffer.size() == 256 * 512 + 1)
    alphaScale = 2;

  if (alphaScale > 0) {
    const int width = 256 * alphaScale;
    const int height = 128 * alphaScale;
    const int pixelCount = width * height;

    QVector<QRgb> colorTable(256);
    for (int i = 0; i < 256; ++i) colorTable[i] = qRgba(255, 255, 0, i);

    const quint8 *buf = reinterpret_cast<const quint8 *>(readbuffer.constData());
    QImage im(buf, width, height, QImage::Format_Indexed8);
    im.setColorTable(colorTable);

    QPixmap px = QPixmap::fromImage(im, Qt::ColorOnly);
    px.setDevicePixelRatio(alphaScale);

    Q_EMIT HHLimitReceived(buf[pixelCount]);
    Q_EMIT ImageReceived(px);
  }
}

void HWMap::SendToClientFirst() {
  SendIPC(QStringLiteral("eseed %1").arg(m_seed).toUtf8());
  SendIPC(QStringLiteral("e$template_filter %1").arg(templateFilter).toUtf8());
  SendIPC(QStringLiteral("e$mapgen %1").arg(m_mapgen).toUtf8());
  SendIPC(QStringLiteral("e$feature_size %1").arg(m_feature_size).toUtf8());
  if (m_previewScale > 1)
    SendIPC(QStringLiteral("e$preview_scale %1").arg(m_previewScale).toUtf8());
  if (!m_script.isEmpty()) {
    SendIPC(QStringLiteral("escript Scripts/Multiplayer/%1.lua")
                .arg(m_script)
                .toUtf8());
    SendIPC(QStringLiteral("e$scriptparam %1").arg(m_scriptparam).toUtf8());
  }

  switch (m_mapgen) {
    case MAPGEN_MAZE:
    case MAPGEN_PERLIN:
      SendIPC(QStringLiteral("e$maze_size %1").arg(m_maze_size).toUtf8());
      break;

    case MAPGEN_DRAWN: {
      QByteArray data = m_drawMapData;
      while (data.size() > 0) {
        QByteArray tmp = data;
        tmp.truncate(200);
        SendIPC("edraw " + tmp);
        data.remove(0, 200);
      }
      break;
    }
    default:;
  }

  SendIPC("!");
}
