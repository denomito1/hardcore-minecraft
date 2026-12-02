#!/usr/bin/env bash
#
# gen-mods.sh — builds mods.json (array of URLs) and checksums.json ({filename: sha256})
#               from .jar files in ./mods, using a base URL from link.txt
#
# Usage:
#   ./gen-mods.sh                      # reads ./link.txt, ./mods -> ./mods.json, ./checksums.json
#   ./gen-mods.sh -l FILE              # custom link file
#   ./gen-mods.sh -d DIR               # custom mods directory
#   ./gen-mods.sh -m FILE -s FILE      # custom output files (mods / checksums)
#   ./gen-mods.sh -p                   # pretty-print (default)
#   ./gen-mods.sh -c                   # compact JSON
#
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

LINK_FILE="$SCRIPT_DIR/link.txt"
MODS_DIR="./mods"
OUT_MODS="./mods.json"
OUT_SUMS="./checksums.json"
COMPACT=0

usage() {
  sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

while getopts ":l:d:m:s:pch" opt; do
  case "$opt" in
    l) LINK_FILE="$OPTARG" ;;
    d) MODS_DIR="$OPTARG" ;;
    m) OUT_MODS="$OPTARG" ;;
    s) OUT_SUMS="$OPTARG" ;;
    p) COMPACT=0 ;;
    c) COMPACT=1 ;;
    h) usage 0 ;;
    \?) echo "Unknown flag: -$OPTARG" >&2; usage 1 ;;
    :)  echo "Flag -$OPTARG requires an argument" >&2; usage 1 ;;
  esac
done
shift $((OPTIND - 1))

# ---------- read base URL from link.txt ----------
if [[ ! -f "$LINK_FILE" ]]; then
  echo "Error: link file '$LINK_FILE' not found" >&2
  exit 1
fi

BASE_URL=""
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line%$'\r'}"                                   # strip CR (Windows)
  line="${line#"${line%%[![:space:]]*}"}"                # ltrim
  line="${line%"${line##*[![:space:]]}"}"                # rtrim
  line="${line#$'\xEF\xBB\xBF'}"                         # strip UTF-8 BOM
  [[ -z "$line" || "$line" == \#* ]] && continue
  BASE_URL="$line"
  break
done < "$LINK_FILE"

if [[ -z "$BASE_URL" ]]; then
  echo "Error: '$LINK_FILE' contains no non-empty line" >&2
  exit 1
fi

while [[ "$BASE_URL" == */ ]]; do
  BASE_URL="${BASE_URL%/}"
done
BASE_URL="${BASE_URL}/"
echo "Base URL: $BASE_URL" >&2

# ---------- sanity ----------
if [[ ! -d "$MODS_DIR" ]]; then
  echo "Error: directory '$MODS_DIR' not found" >&2
  exit 1
fi

if command -v sha256sum >/dev/null 2>&1; then
  SHA_CMD=(sha256sum)
elif command -v shasum >/dev/null 2>&1; then
  SHA_CMD=(shasum -a 256)
elif command -v openssl >/dev/null 2>&1; then
  SHA_CMD=(openssl dgst -sha256 -r)
else
  echo "Error: sha256sum, shasum or openssl is required" >&2
  exit 1
fi

# ---------- helpers ----------
json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

url_encode_path() {
  local s="$1" out="" c i
  for (( i=0; i<${#s}; i++ )); do
    c="${s:i:1}"
    case "$c" in
      [a-zA-Z0-9._~-]) out+="$c" ;;
      *) printf -v c '%%%02X' "'$c"; out+="$c" ;;
    esac
  done
  printf '%s' "$out"
}

export LC_ALL=C

TMP_MODS="$(mktemp "${OUT_MODS}.XXXXXX")"
TMP_SUMS="$(mktemp "${OUT_SUMS}.XXXXXX")"
trap 'rm -f "$TMP_MODS" "$TMP_SUMS"' EXIT

# ---------- open JSON ----------
if [[ $COMPACT -eq 1 ]]; then
  printf '[' > "$TMP_MODS"
  printf '{' > "$TMP_SUMS"
else
  printf '[\n' > "$TMP_MODS"
  printf '{\n' > "$TMP_SUMS"
fi

count=0
first=1

# ---------- main loop ----------
while IFS= read -r -d '' file; do
  name="$(basename -- "$file")"
  [[ -f "$file" && ! -L "$file" ]] || continue

  # --- mods.json entry (URL) ---
  encoded="$(url_encode_path "$name")"
  full="${BASE_URL}${encoded}"
  if [[ $COMPACT -eq 1 ]]; then
    [[ $first -eq 0 ]] && printf ',' >> "$TMP_MODS"
    printf '"%s"' "$(json_escape "$full")" >> "$TMP_MODS"
  else
    [[ $first -eq 0 ]] && printf ',\n' >> "$TMP_MODS"
    printf '  "%s"' "$(json_escape "$full")" >> "$TMP_MODS"
  fi

  # --- checksums.json entry ---
  hash="$("${SHA_CMD[@]}" -- "$file" | awk '{print $1}')"
  hash="${hash,,}"
  if [[ $COMPACT -eq 1 ]]; then
    [[ $first -eq 0 ]] && printf ',' >> "$TMP_SUMS"
    printf '"%s":"%s"' "$(json_escape "$name")" "$hash" >> "$TMP_SUMS"
  else
    [[ $first -eq 0 ]] && printf ',\n' >> "$TMP_SUMS"
    printf '  "%s": "%s"' "$(json_escape "$name")" "$hash" >> "$TMP_SUMS"
  fi

  first=0
  count=$((count + 1))
  printf '\rProcessed: %d' "$count" >&2
done < <(find "$MODS_DIR" -maxdepth 1 -type f -iname '*.jar' -print0 | sort -z)

# ---------- close JSON ----------
if [[ $COMPACT -eq 1 ]]; then
  printf ']\n' >> "$TMP_MODS"
  printf '}\n' >> "$TMP_SUMS"
else
  [[ $count -gt 0 ]] && printf '\n' >> "$TMP_MODS"
  printf ']\n' >> "$TMP_MODS"
  [[ $count -gt 0 ]] && printf '\n' >> "$TMP_SUMS"
  printf '}\n' >> "$TMP_SUMS"
fi

mv -- "$TMP_MODS" "$OUT_MODS"
mv -- "$TMP_SUMS" "$OUT_SUMS"
trap - EXIT

echo >&2
echo "Done: $count file(s)" >&2
echo "  URLs      -> $OUT_MODS" >&2
echo "  Checksums -> $OUT_SUMS" >&2
