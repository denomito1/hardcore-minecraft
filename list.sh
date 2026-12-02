#!/usr/bin/env bash
#
# gen-mods-json.sh — builds mods.json (array of URLs) from .jar files in ./mods
#
# Usage:
#   ./gen-mods-json.sh -u BASE_URL                # reads ./mods, writes ./mods.json
#   ./gen-mods-json.sh -u BASE_URL -d DIR -o FILE # custom dir/output
#   ./gen-mods-json.sh -u BASE_URL -p             # pretty-print (default)
#   ./gen-mods-json.sh -u BASE_URL -c             # compact (single line)
#
set -euo pipefail

MODS_DIR="./mods"
OUT_FILE="./mods.json"
BASE_URL=""
COMPACT=0

usage() {
  sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

while getopts ":u:d:o:pch" opt; do
  case "$opt" in
    u) BASE_URL="$OPTARG" ;;
    d) MODS_DIR="$OPTARG" ;;
    o) OUT_FILE="$OPTARG" ;;
    p) COMPACT=0 ;;
    c) COMPACT=1 ;;
    h) usage 0 ;;
    \?) echo "Unknown flag: -$OPTARG" >&2; usage 1 ;;
    :)  echo "Flag -$OPTARG requires an argument" >&2; usage 1 ;;
  esac
done
shift $((OPTIND - 1))

if [[ -z "$BASE_URL" ]]; then
  echo "Error: -u BASE_URL is required" >&2
  usage 1
fi

# Ensure BASE_URL ends with exactly one '/'
while [[ "$BASE_URL" == */ ]]; do
  BASE_URL="${BASE_URL%/}"
done
BASE_URL="${BASE_URL}/"

if [[ ! -d "$MODS_DIR" ]]; then
  echo "Error: directory '$MODS_DIR' not found" >&2
  exit 1
fi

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
  # Percent-encode a single path segment (spaces, #, ?, %, etc.)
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

TMP_OUT="$(mktemp "${OUT_FILE}.XXXXXX")"
trap 'rm -f "$TMP_OUT"' EXIT

count=0
first=1

if [[ $COMPACT -eq 1 ]]; then
  printf '[' > "$TMP_OUT"
else
  printf '[\n' > "$TMP_OUT"
fi

while IFS= read -r -d '' file; do
  name="$(basename -- "$file")"
  [[ -f "$file" && ! -L "$file" ]] || continue

  encoded="$(url_encode_path "$name")"
  full="${BASE_URL}${encoded}"

  if [[ $COMPACT -eq 1 ]]; then
    [[ $first -eq 0 ]] && printf ',' >> "$TMP_OUT"
    printf '"%s"' "$(json_escape "$full")" >> "$TMP_OUT"
  else
    [[ $first -eq 0 ]] && printf ',\n' >> "$TMP_OUT"
    printf '  "%s"' "$(json_escape "$full")" >> "$TMP_OUT"
  fi

  first=0
  count=$((count + 1))
  printf '\rProcessed: %d' "$count" >&2
done < <(find "$MODS_DIR" -maxdepth 1 -type f -iname '*.jar' -print0 | sort -z)

if [[ $COMPACT -eq 1 ]]; then
  printf ']\n' >> "$TMP_OUT"
else
  [[ $count -gt 0 ]] && printf '\n' >> "$TMP_OUT"
  printf ']\n' >> "$TMP_OUT"
fi

mv -- "$TMP_OUT" "$OUT_FILE"
trap - EXIT

echo >&2
echo "Done: $count URL(s) -> $OUT_FILE" >&2
