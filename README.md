# mod-checker

Prüft alle Mods eines Minecraft-Servers gegen [Modrinth](https://modrinth.com) und zeigt, wofür es Updates gibt. Auf Wunsch lädt er die Updates auch herunter.

- erkennt jede `.jar` über ihren SHA1-Hash, Dateinamen spielen keine Rolle
- sucht die neueste Version für die eingestellte Minecraft-Version und den Mod-Loader
- trennt echte Updates von reinen Beta- oder Alpha-Versionen
- listet Mods ohne passende Version und Mods, die es nicht auf Modrinth gibt (mit Name und Version aus der `fabric.mod.json`)
- im Update-Modus: prüft den Hash jedes Downloads und schiebt die alten Jars in einen Backup-Ordner mit Zeitstempel

## Nutzung mit Docker

```bash
docker build -t mod-checker .

# nur prüfen
docker run --rm -v /pfad/zum/server/mods:/mods:ro mod-checker

# Updates installieren (alte Jars landen in /pfad/zum/backup/<Datum>)
docker run --rm -e MODE=update \
  -v /pfad/zum/server/mods:/mods \
  -v /pfad/zum/backup:/backup \
  mod-checker
```

Mehrere Ordner gehen auch:

```bash
docker run --rm -v /srv/mods:/a:ro -v /srv/client-mods:/b:ro mod-checker /a /b
```

Ohne Docker läuft das Skript direkt mit `bash`, `curl`, `jq` und `unzip`:

```bash
./check-mods.sh /pfad/zum/server/mods
```

## Einstellungen

| Variable | Standard | Bedeutung |
|---|---|---|
| `MC_VERSION` | `26.3` | Minecraft-Version, für die Updates gesucht werden |
| `LOADER` | `fabric` | Mod-Loader (`fabric`, `quilt`, `neoforge`, `forge`) |
| `MODE` | `check` | `check` = nur anzeigen, `update` = neue Versionen herunterladen |
| `ALLOW_BETA` | `false` | `true` = Beta- und Alpha-Versionen zählen als Update |
| `BACKUP_DIR` | `/backup` | Ziel für die alten Jars bei `MODE=update` |
| `EXCLUDE` | leer | Mods, die nie aktualisiert werden, mit Komma getrennt: Modrinth-Slug, Projekt-ID oder Dateinamen-Muster |

Beispiel: Vanilla Permissions auf der aktuellen Version festhalten:

```bash
docker run --rm -e MODE=update -e EXCLUDE=vanilla-permissions \
  -v /pfad/zum/server/mods:/mods -v /pfad/zum/backup:/backup mod-checker
```

Ausgeschlossene Mods erscheinen in der Ausgabe unter „Ausgeschlossen per EXCLUDE“.

## Beispielausgabe

```
Prüfe 84 Mods für Minecraft 26.3 (fabric) ...

== Update verfügbar (3) ==
  Lithium  mc26.3-0.18.0 -> mc26.3-0.18.1
  ...
== Nur Beta/Alpha neuer (1) ==
== Keine Version für 26.3 (0) ==
== Nicht auf Modrinth gefunden (2) ==
== Aktuell (78) ==
```

## Hinweise

- **Server vorher stoppen**, bevor du mit `MODE=update` Mods austauschst.
- Neue Abhängigkeiten installiert der mod-checker **nicht** mit. Dafür gibt es den [dependency-checker](https://github.com/QuasarHafen/dependency-checker).
- Er nutzt die öffentliche Modrinth-API, ein API-Schlüssel ist nicht nötig.

## Lizenz

MIT
