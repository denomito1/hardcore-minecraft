#!/usr/bin/env bash
#
# gen-checksums.sh — generates JSON {filename: sha256} for all .jar files in ./mods
#
# Usage:
#   ./gen-checksums.sh                 # reads ./mods, writes ./checksums.json
#   ./gen-checksums.sh -d DIR -o FILE  # custom directory and output file
#   ./gen-checksums.sh -p              # pretty-print (with indentation)
#
set -euo pipefail

MODS_DIR="./mods"
OUT_FILE="./checksums.json"
PRETTY=0

usage() {
  sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

while getopts ":d:o:ph" opt; do
  case "$opt" in
    d) MODS_DIR="$OPTARG" ;;
    o) OUT_FILE="$OPTARG" ;;
    p) PRETTY=1 ;;
    h) usage 0 ;;
    \?) echo "Unknown flag: -$OPTARG" >&2; usage 1 ;;
    :)  echo "Flag -$OPTARG requires an argument" >&2; usage 1 ;;
  esac
done
shift $((OPTIND - 1))

if [[ ! -d "$MODS_DIR" ]]; then
  echo "Error: directory '$MODS_DIR' not found" >&2
  exit 1
fi

# Detect an available hashing utility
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

json_escape() {
  # Escape a string for JSON: \, ", control characters
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

# Ensure deterministic ordering and proper handling of spaces/unicode
export LC_ALL=C

TMP_OUT="$(mktemp "${OUT_FILE}.XXXXXX")"
trap 'rm -f "$TMP_OUT"' EXIT

count=0
first=1

# pretty-print: open the object
if [[ $PRETTY -eq 1 ]]; then
  printf '{\n' > "$TMP_OUT"
else
  printf '{' > "$TMP_OUT"
fi

# Find .jar files (case-insensitive extension) in the top level only (non-recursive),
# matching what the updater program expects.
while IFS= read -r -d '' file; do
  name="$(basename -- "$file")"

  # Skip non-regular files (symlinks etc.)
  [[ -f "$file" && ! -L "$file" ]] || continue

  hash="$("${SHA_CMD[@]}" -- "$file" | awk '{print $1}')"
  hash="${hash,,}" # lowercase

  if [[ $PRETTY -eq 1 ]]; then
    if [[ $first -eq 0 ]]; then
      printf ',\n' >> "$TMP_OUT"
    fi
    printf '  "%s": "%s"' "$(json_escape "$name")" "$hash" >> "$TMP_OUT"
  else
    if [[ $first -eq 0 ]]; then
      printf ',' >> "$TMP_OUT"
    fi
    printf '"%s":"%s"' "$(json_escape "$name")" "$hash" >> "$TMP_OUT"
  fi

  first=0
  count=$((count + 1))
  printf '\rProcessed: %d' "$count" >&2
done < <(find "$MODS_DIR" -maxdepth 1 -type f \( -iname '*.jar' \) -print0 | sort -z)

# Close the object
if [[ $PRETTY -eq 1 ]]; then
  printf '\n}\n' >> "$TMP_OUT"
else
  printf '}\n' >> "$TMP_OUT"
fi

mv -- "$TMP_OUT" "$OUT_FILE"
trap - EXIT

echo >&2
echo "Done: $count file(s) -> $OUT_FILE" >&2
