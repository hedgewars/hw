/*
 * Hedgewars, a free turn based strategy game
 * Copyright (c) 2009 Martin Minarik <ttsmj@pokec.sk>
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

#include "namegen.h"

#include <QFile>
#include <QFileInfo>
#include <QLineEdit>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QStringList>
#include <QTextStream>

#include "DataManager.h"
#include "hwform.h"
#include "physfs_integration.h"

HWNamegen::HWNamegen() {}

QList<QStringList> HWNamegen::TypesTeamnames;
QList<QStringList> HWNamegen::TypesHatnames;
bool HWNamegen::typesAvailable = false;

void HWNamegen::teamRandomTeamName(HWTeam &team) {
  QString newName = getRandomTeamName(-1);
  if (!newName.isNull()) team.setName(newName);
}

void HWNamegen::teamRandomFlag(HWTeam &team, bool withDLC) {
  team.setFlag(getRandomFlag(withDLC));
}

void HWNamegen::teamRandomVoice(HWTeam &team, bool withDLC) {
  team.setVoicepack(getRandomVoice(withDLC));
}

void HWNamegen::teamRandomGrave(HWTeam &team, bool withDLC) {
  team.setGrave(getRandomGrave(withDLC));
}

void HWNamegen::teamRandomFort(HWTeam &team, bool withDLC) {
  team.setFort(getRandomFort(withDLC));
}

void HWNamegen::teamRandomEverything(HWTeam &team) {
  // load types if not already loaded
  if (!typesAvailable)
    if (!loadTypes()) return;  // abort if loading failed

  // abort if there are no hat types
  if (TypesHatnames.size() <= 0) return;

  // the hat will influence which names the hogs get
  auto *rng = QRandomGenerator::global();
  int kind = rng->bounded(TypesHatnames.size());

  team.setGrave(getRandomGrave());
  team.setFort(getRandomFort());
  team.setFlag(getRandomFlag());
  team.setVoicepack(getRandomVoice());

  QStringList dicts;
  QStringList dict;

  // Randomness mode:
  // 0: Themed hats (from types.ini)
  // 1: Equal hats for all
  // 2: Random hat for each hedgehog
  int r = rng->bounded(10);
  int randomMode;
  if (r <= 4)  // 0-4 (50%)
    randomMode = 0;
  else if (r <= 8)  // 5-8 (40%)
    randomMode = 1;
  else  // 9   (10%)
    randomMode = 2;

  // Generate random hats
  for (int i = 0; i < HEDGEHOGS_PER_TEAM; i++) {
    HWHog hh = team.hedgehog(i);

    if (randomMode == 0) {
      hh.Hat = TypesHatnames[kind][rng->bounded(TypesHatnames[kind].size())];
    } else if (randomMode == 1) {
      if (i == 0) {
        hh.Hat = getRandomHat();
      } else {
        hh.Hat = team.hedgehog(i - 1).Hat;
      }
    } else if (randomMode == 2) {
      hh.Hat = getRandomHat();
    }

    team.setHedgehog(i, hh);

    // there is a chance that this hog has the same hat as the previous one
    // let's reuse the hat-specific dict in this case
    if ((i == 0) || (team.hedgehog(i).Hat != team.hedgehog(i - 1).Hat)) {
      dicts = dictsForHat(team.hedgehog(i).Hat);
      dict = dictContents(dicts[rng->bounded(dicts.size())]);
    }

    // give each hedgehog a random name
    HWNamegen::teamRandomHogName(team, i, dict);
  }

  // If using themed hats, use themed team name.
  // Otherwise, only use “generic” team names from the first team
  // in types.txt.
  if (randomMode == 0)
    team.setName(getRandomTeamName(kind));
  else
    team.setName(getRandomTeamName(0));
}

// Set random hats for entire team
void HWNamegen::teamRandomHats(HWTeam &team, bool withDLC) {
  // 50% chance that all hogs are set to the same hat.
  // 50% chance that each hog gets a random head individually.

  bool sameHogs = QRandomGenerator::global()->bounded(2) == 0;
  for (int i = 0; i < HEDGEHOGS_PER_TEAM; i++) {
    HWHog hh = team.hedgehog(i);
    if (sameHogs && i > 0)
      hh.Hat = team.hedgehog(i - 1).Hat;
    else
      hh.Hat = getRandomHat(withDLC);
    team.setHedgehog(i, hh);
  }
}

void HWNamegen::teamRandomHat(HWTeam &team, const int HedgehogNumber,
                              bool withDLC) {
  HWHog hh = team.hedgehog(HedgehogNumber);

  hh.Hat = getRandomHat(withDLC);

  team.setHedgehog(HedgehogNumber, hh);
}

void HWNamegen::teamRandomHat(HWTeam &team, const int HedgehogNumber,
                              const QStringList &dict) {
  if (dict.isEmpty()) return;

  HWHog hh = team.hedgehog(HedgehogNumber);

  hh.Name = dict[QRandomGenerator::global()->bounded(dict.size())];

  team.setHedgehog(HedgehogNumber, hh);
}

void HWNamegen::teamRandomHogNames(HWTeam &team) {
  QStringList dicts, dict;
  for (int i = 0; i < HEDGEHOGS_PER_TEAM; i++) {
    // there is a chance that this hog has the same hat as the previous one
    // let's reuse the hat-specific dict in this case
    if ((i == 0) || (team.hedgehog(i).Hat != team.hedgehog(i - 1).Hat)) {
      dicts = dictsForHat(team.hedgehog(i).Hat);
      dict = dictContents(
          dicts[QRandomGenerator::global()->bounded(dicts.size())]);
    }

    // give each hedgehog a random name
    HWNamegen::teamRandomHogName(team, i, dict);
  }
}

void HWNamegen::teamRandomHogName(HWTeam &team, const int HedgehogNumber) {
  QStringList dicts = dictsForHat(team.hedgehog(HedgehogNumber).Hat);

  QStringList dict =
      dictContents(dicts[QRandomGenerator::global()->bounded(dicts.size())]);

  teamRandomHogName(team, HedgehogNumber, dict);
}

void HWNamegen::teamRandomHogName(HWTeam &team, const int HedgehogNumber,
                                  const QStringList &dict) {
  QStringList namesDict = dict;

  for (int i = 0; i < HEDGEHOGS_PER_TEAM; i++) {
    namesDict.removeOne(team.hedgehog(i).Name);
  }

  // if our dict doesn't have any new names we'll have to use duplicates
  if (namesDict.size() < 1) namesDict = dict;
  if (namesDict.isEmpty()) return;

  HWHog hh = team.hedgehog(HedgehogNumber);

  hh.Name = namesDict[QRandomGenerator::global()->bounded(namesDict.size())];

  team.setHedgehog(HedgehogNumber, hh);
}

void HWNamegen::teamLocalizedDefaultVoice(HWTeam &team, bool withDLC) {
  team.setVoicepack(getLocalizedDefaultVoice(withDLC));
}

QStringList HWNamegen::dictContents(const QString &filename) {
  QStringList list;

  // find .txt to load the names from
  PhysFsFile file(QStringLiteral("/Names/%1.txt").arg(filename));

  if (file.open(QIODevice::ReadOnly | QIODevice::Text)) {
    QTextStream in(&file);
    QString line;
    do {
      line = in.readLine();

      if (!line.isEmpty()) list.append(line);
    } while (!line.isNull());
  }

  if (list.size() == 0) list.append(filename);

  return list;
}

QStringList HWNamegen::dictsForHat(const QString &hatname) {
  QStringList list;

  // Find and check .cfg to load the dicts from
  QString path = QStringLiteral("/Names/%1.cfg").arg(hatname);

  // Note: The .cfg file is optional; a fallback mechanism is in place (see
  // below)
  PhysFsFile file(path);
  if (file.exists()) {
    if (file.open(QIODevice::ReadOnly | QIODevice::Text)) {
      QTextStream in(&file);
      QString line;
      do {
        line = in.readLine();

        if (!line.isEmpty()) list.append(line);
      } while (!line.isNull());
    }
  }

  // Use Data/Names/generic.cfg by default
  if (list.size() == 0) list.append(QStringLiteral("generic"));

  return list;
}

// loades types from ini files. returns true on success.
bool HWNamegen::loadTypes() {
  typesAvailable = false;

  // find .ini to load the names from
  PhysFsFile file(QStringLiteral("/Names/types.ini"));

  if (file.exists() && file.open(QIODevice::ReadOnly | QIODevice::Text)) {
    int counter = 0;  // counter starts with 0 (teamnames mode)
    TypesTeamnames.append(QStringList());
    TypesHatnames.append(QStringList());

    QTextStream in(&file);
    while (!in.atEnd()) {
      QString line = in.readLine();
      if (line == QStringLiteral("#####")) {
        counter++;  // toggle mode (teamnames || hats)
        if ((counter % 2) == 0) {
          TypesTeamnames.append(QStringList());
          TypesHatnames.append(QStringList());
        }
      } else if ((line == QStringLiteral("*****")) ||
                 (line == QStringLiteral("*END*"))) {
        typesAvailable = true;
        return true;  // bye bye
      } else {
        if ((counter % 2) == 0) {
          // even => teamnames mode
          TypesTeamnames[(counter / 2)].append(line);
        } else {
          // odd => hats mode
          TypesHatnames[((counter - 1) / 2)].append(line);
        }
      }
    }

    typesAvailable = true;
  }

  return typesAvailable;
}

/* Generates a random team name.
kind: Use to select a team name out of a group (types.ini).
Use a negative value if you don't care.
This function may return a null QString on error(this should never happen). */
QString HWNamegen::getRandomTeamName(int kind) {
  // load types if not already loaded
  if (!typesAvailable)
    if (!loadTypes()) return QString();  // abort if loading failed

  // abort if there are no hat types
  if (TypesHatnames.size() <= 0) return QString();

  if (kind < 0)
    kind = QRandomGenerator::global()->bounded(TypesHatnames.size());

  if (!TypesTeamnames.at(kind).isEmpty())
    return TypesTeamnames[kind][QRandomGenerator::global()->bounded(
        TypesTeamnames[kind].size())];
  else
    return QString();
}

QString HWNamegen::getRandomHat(bool withDLC) {
  QStringList Hats;

  // list all available hats
  Hats.append(
      DataManager::instance()
          .entryList(QStringLiteral("Graphics/Hats"), QDir::Files,
                     QStringList("*.png"), withDLC)
          .replaceInStrings(QRegularExpression(QStringLiteral("\\.png$")),
                            QLatin1String("")));

  if (Hats.isEmpty()) {
    // TODO do some serious error handling
    return QStringLiteral("Error");
  }

  // pick a random hat
  return Hats[QRandomGenerator::global()->bounded(Hats.size())];
}

QString HWNamegen::getRandomGrave(bool withDLC) {
  QStringList Graves;

  // list all available Graves
  Graves.append(
      DataManager::instance()
          .entryList(QStringLiteral("Graphics/Graves"), QDir::Files,
                     QStringList("*.png"), withDLC)
          .replaceInStrings(QRegularExpression(QStringLiteral("\\.png$")),
                            QLatin1String("")));

  if (Graves.size() == 0) {
    // TODO do some serious error handling
    return QStringLiteral("Error");
  }

  // pick a random grave
  return Graves[QRandomGenerator::global()->bounded(Graves.size())];
}

QString HWNamegen::getRandomFlag(bool withDLC) {
  QStringList Flags;

  // list all available flags
  Flags.append(
      DataManager::instance()
          .entryList(QStringLiteral("Graphics/Flags"), QDir::Files,
                     QStringList("*.png"), withDLC)
          .replaceInStrings(QRegularExpression(QStringLiteral("\\.png$")),
                            QLatin1String("")));
  // remove internal flags and @2x HiDPI variants
  Flags.removeIf([](const QString &f) {
    return f == QLatin1String("cpu") || f == QLatin1String("cpu_plain") ||
           f.endsWith(QLatin1String("@2x"));
  });

  if (Flags.size() == 0) {
    // TODO do some serious error handling
    return QStringLiteral("Error");
  }

  // pick a random flag
  return Flags[QRandomGenerator::global()->bounded(Flags.size())];
}

QString HWNamegen::getRandomFort(bool withDLC) {
  QStringList Forts;

  // list all available Forts
  Forts.append(
      DataManager::instance()
          .entryList(QStringLiteral("Forts"), QDir::Files,
                     QStringList("*L.png"), withDLC)
          .replaceInStrings(QRegularExpression(QStringLiteral("L\\.png$")),
                            QLatin1String("")));

  if (Forts.size() == 0) {
    // TODO do some serious error handling
    return QStringLiteral("Error");
  }

  // pick a random fort
  return Forts[QRandomGenerator::global()->bounded(Forts.size())];
}

QString HWNamegen::getRandomVoice(bool withDLC) {
  QStringList Voices;

  // list all available voices
  Voices.append(DataManager::instance().entryList(
      QStringLiteral("Sounds/voices"), QDir::Dirs | QDir::NoDotAndDotDot,
      QStringList("*"), withDLC));

  if (Voices.size() == 0) {
    // TODO do some serious error handling
    return QStringLiteral("Error");
  }

  // pick a random voice
  return Voices[QRandomGenerator::global()->bounded(Voices.size())];
}

QString HWNamegen::getLocalizedDefaultVoice(bool withDLC) {
  QStringList entries = DataManager::instance().entryList(
      QStringLiteral("Sounds/voices"), QDir::Dirs | QDir::NoDotAndDotDot,
      QStringList("*"), withDLC);

  QString loc = QLocale().name();
  if (entries.contains(QStringLiteral("Default_") + loc)) {
    return QString(QStringLiteral("Default_") + loc);
  } else if (entries.contains(QStringLiteral("Default_") + loc.left(2))) {
    return QString(QStringLiteral("Default_") + loc.left(2));
  } else {
    return QStringLiteral("Default");
  }
}
