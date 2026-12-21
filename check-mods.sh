#!/usr/bin/env bash
# Prüft alle .jar-Mods in den angegebenen Ordnern gegen die Modrinth-API,
# erkennt sie per SHA1-Hash und sucht nach neueren Versionen.
#
# Aufruf:  check-mods.sh [ORDNER ...]          (Standard: /mods)
#
# Umgebungsvariablen:
#   MC_VERSION   Minecraft-Version                  (Standard: 26.3)
#   LOADER       Mod-Loader                         (Standard: fabric)
#   MODE         check = nur anzeigen, update = neue Versionen herunterladen
#   ALLOW_BETA   true = auch Beta/Alpha-Versionen als Update zählen (Standard: false)
#   BACKUP_DIR   Ziel für alte Jars bei MODE=update (Standard: /backup)
#   EXCLUDE      Mods, die nicht aktualisiert werden sollen, mit Komma getrennt.
#                Erlaubt: Modrinth-Slug (vanilla-permissions), Projekt-ID
#                oder Dateinamen-Muster (vanilla-permissions-*.jar)

set -euo pipefail

MC_VERSION="${MC_VERSION:-26.3}"
LOADER="${LOADER:-fabric}"
MODE="${MODE:-check}"
ALLOW_BETA="${ALLOW_BETA:-false}"
BACKUP_DIR="${BACKUP_DIR:-/backup}"
EXCLUDE="${EXCLUDE:-}"
API="https://api.modrinth.com/v2"
UA="mod-checker/1.0 (SMP server maintenance)"

DIRS=("$@")
[ ${#DIRS[@]} -eq 0 ] && DIRS=("/mods")

api_post() {  # $1 = Endpunkt, $2 = JSON-Body
  curl -sS --fail-with-body --retry 3 -X POST \
    -H "Content-Type: application/json" -H "User-Agent: $UA" \
    -d "$2" "$API/$1"
}

api_get() {   # $1 = Endpunkt, weitere Args = --data-urlencode ...
  local ep="$1"; shift
  curl -sS --fail-with-body --retry 3 -G -H "User-Agent: $UA" "$@" "$API/$ep"
}

# --- 1. Alle Jars einsammeln und hashen -------------------------------------
declare -A FILE_BY_HASH=()
for dir in "${DIRS[@]}"; do
  if [ ! -d "$dir" ]; then
    echo "WARNUNG: Ordner $dir existiert nicht, übersprungen." >&2
    continue
  fi
  shopt -s nullglob
  for f in "$dir"/*.jar; do
    h=$(sha1sum "$f" | cut -d' ' -f1)
    FILE_BY_HASH[$h]="$f"
  done
  shopt -u nullglob
done

if [ ${#FILE_BY_HASH[@]} -eq 0 ]; then
  echo "Keine .jar-Dateien gefunden in: ${DIRS[*]}"
  exit 0
fi

HASHES_JSON=$(printf '%s\n' "${!FILE_BY_HASH[@]}" | jq -R . | jq -s .)
echo "Prüfe ${#FILE_BY_HASH[@]} Mods für Minecraft $MC_VERSION ($LOADER) ..."
echo

# --- 2. Aktuelle Versionen erkennen ------------------------------------------
CURRENT=$(api_post "version_files" \
  "$(jq -n --argjson h "$HASHES_JSON" '{hashes: $h, algorithm: "sha1"}')")

# --- 3. Neueste passende Versionen holen -------------------------------------
LATEST=$(api_post "version_files/update" \
  "$(jq -n --argjson h "$HASHES_JSON" --arg l "$LOADER" --arg gv "$MC_VERSION" \
     '{hashes: $h, algorithm: "sha1", loaders: [$l], game_versions: [$gv]}')")

# --- 4. Projektnamen nachladen -----------------------------------------------
PROJECT_IDS=$(jq -c '[.[].project_id] | unique' <<<"$CURRENT")
if [ "$PROJECT_IDS" != "[]" ]; then
  PROJECTS=$(api_get "projects" --data-urlencode "ids=$PROJECT_IDS" \
    | jq 'map({(.id): {title: .title, slug: .slug}}) | add')
else
  PROJECTS='{}'
fi

# EXCLUDE-Liste aufbereiten (Leerzeichen entfernen, leere Einträge weglassen)
EXCLUDES=()
IFS=',' read -ra _ex <<<"$EXCLUDE"
for e in "${_ex[@]}"; do
  e="${e//[[:space:]]/}"
  [ -n "$e" ] && EXCLUDES+=("$e")
done

is_excluded() {  # $1 = Dateiname, $2 = Slug, $3 = Projekt-ID
  local e
  for e in "${EXCLUDES[@]+"${EXCLUDES[@]}"}"; do
    [ "${e,,}" = "${2,,}" ] && return 0
    [ "$e" = "$3" ] && return 0
    # shellcheck disable=SC2053  # Absicht: $e als Glob-Muster
    [[ "$1" == $e ]] && return 0
  done
  return 1
}

# --- 5. Auswerten ------------------------------------------------------------
n_ok=0; n_upd=0; n_beta=0; n_nocompat=0; n_unknown=0; n_excl=0
UPDATES=()   # "hash|latest_version_json" für den Update-Modus
REPORT_OK=(); REPORT_UPD=(); REPORT_BETA=(); REPORT_NOCOMPAT=(); REPORT_UNKNOWN=(); REPORT_EXCL=()

for h in "${!FILE_BY_HASH[@]}"; do
  file="${FILE_BY_HASH[$h]}"
  fname=$(basename "$file")
  cur=$(jq -c --arg h "$h" '.[$h] // empty' <<<"$CURRENT")

  # Nicht auf Modrinth: Name/Version aus fabric.mod.json lesen
  if [ -z "$cur" ]; then
    if is_excluded "$fname" "" ""; then
      REPORT_EXCL+=("$fname"); n_excl=$((n_excl+1)); continue
    fi
    meta=$(unzip -p "$file" fabric.mod.json 2>/dev/null \
      | jq -r '"\(.name // .id) \(.version)"' 2>/dev/null || true)
    REPORT_UNKNOWN+=("$fname${meta:+  ($meta)}")
    n_unknown=$((n_unknown+1))
    continue
  fi

  pid=$(jq -r '.project_id' <<<"$cur")
  name=$(jq -r --arg p "$pid" '.[$p].title // $p' <<<"$PROJECTS")
  slug=$(jq -r --arg p "$pid" '.[$p].slug // ""' <<<"$PROJECTS")
  cur_id=$(jq -r '.id' <<<"$cur")
  cur_ver=$(jq -r '.version_number' <<<"$cur")

  if is_excluded "$fname" "$slug" "$pid"; then
    REPORT_EXCL+=("$name  $cur_ver")
    n_excl=$((n_excl+1))
    continue
  fi

  latest=$(jq -c --arg h "$h" '.[$h] // empty' <<<"$LATEST")

  if [ -z "$latest" ]; then
    REPORT_NOCOMPAT+=("$name  $cur_ver  (keine Version für $MC_VERSION/$LOADER)")
    n_nocompat=$((n_nocompat+1))
    continue
  fi

  lat_id=$(jq -r '.id' <<<"$latest")
  lat_ver=$(jq -r '.version_number' <<<"$latest")
  lat_type=$(jq -r '.version_type' <<<"$latest")

  if [ "$lat_id" = "$cur_id" ]; then
    REPORT_OK+=("$name  $cur_ver")
    n_ok=$((n_ok+1))
  elif [ "$lat_type" != "release" ] && [ "$ALLOW_BETA" != "true" ]; then
    REPORT_BETA+=("$name  $cur_ver -> $lat_ver [$lat_type]")
    n_beta=$((n_beta+1))
  else
    REPORT_UPD+=("$name  $cur_ver -> $lat_ver${lat_type:+ [$lat_type]}")
    UPDATES+=("$h")
    n_upd=$((n_upd+1))
  fi
done

print_section() {  # $1 = Titel, Rest = Zeilen
  local title="$1"; shift
  [ $# -eq 0 ] && return
  echo "== $title =="
  printf '%s\n' "$@" | sort -f | sed 's/^/  /'
  echo
}

print_section "Update verfügbar ($n_upd)"                     "${REPORT_UPD[@]+"${REPORT_UPD[@]}"}"
print_section "Nur Beta/Alpha neuer ($n_beta)"                "${REPORT_BETA[@]+"${REPORT_BETA[@]}"}"
print_section "Keine Version für $MC_VERSION ($n_nocompat)"   "${REPORT_NOCOMPAT[@]+"${REPORT_NOCOMPAT[@]}"}"
print_section "Nicht auf Modrinth gefunden ($n_unknown)"      "${REPORT_UNKNOWN[@]+"${REPORT_UNKNOWN[@]}"}"
print_section "Ausgeschlossen per EXCLUDE ($n_excl)"         "${REPORT_EXCL[@]+"${REPORT_EXCL[@]}"}"
print_section "Aktuell ($n_ok)"                              "${REPORT_OK[@]+"${REPORT_OK[@]}"}"

# --- 6. Optional: Updates herunterladen --------------------------------------
if [ "$MODE" != "update" ] || [ ${#UPDATES[@]} -eq 0 ]; then
  [ "$MODE" != "update" ] && [ $n_upd -gt 0 ] && \
    echo "Zum Installieren mit MODE=update erneut starten."
  exit 0
fi

STAMP=$(date +%Y-%m-%d_%H-%M-%S)
DEST_BACKUP="$BACKUP_DIR/$STAMP"
mkdir -p "$DEST_BACKUP"
echo "Installiere $n_upd Updates (alte Jars -> $DEST_BACKUP) ..."

for h in "${UPDATES[@]}"; do
  old="${FILE_BY_HASH[$h]}"
  dir=$(dirname "$old")
  latest=$(jq -c --arg h "$h" '.[$h]' <<<"$LATEST")
  fileinfo=$(jq -c '(.files | map(select(.primary)) | first) // .files[0]' <<<"$latest")
  url=$(jq -r '.url' <<<"$fileinfo")
  newname=$(jq -r '.filename' <<<"$fileinfo")
  want_sha=$(jq -r '.hashes.sha1' <<<"$fileinfo")

  tmp=$(mktemp)
  if ! curl -sS --fail --retry 3 -L -H "User-Agent: $UA" -o "$tmp" "$url"; then
    echo "  FEHLER beim Download: $newname" >&2; rm -f "$tmp"; continue
  fi
  got_sha=$(sha1sum "$tmp" | cut -d' ' -f1)
  if [ "$got_sha" != "$want_sha" ]; then
    echo "  FEHLER Hash stimmt nicht: $newname" >&2; rm -f "$tmp"; continue
  fi

  mv "$old" "$DEST_BACKUP/"
  mv "$tmp" "$dir/$newname"
  chmod 644 "$dir/$newname"
  echo "  OK  $(basename "$old")  ->  $newname"
done

echo
echo "Fertig. Neue Abhängigkeiten werden NICHT automatisch installiert –"
echo "nach dem Update den Server-Log beim Start prüfen."
