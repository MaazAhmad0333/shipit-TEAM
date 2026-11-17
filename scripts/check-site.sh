#!/usr/bin/env bash
# Checks the site folder:
#   1. every .html file has a non-empty <title>
#   2. every internal link (href/src) points to a file that exists
#   3. total site size is under 1 MB
#
# Usage: bash scripts/check-site.sh [site_dir]   (default: site)

set -u

SITE_DIR="${1:-site}"
MAX_BYTES=1048576   # 1 MB
errors=0

fail() {
  echo "FAIL: $*"
  errors=$((errors + 1))
}

if [ ! -d "$SITE_DIR" ]; then
  echo "FAIL: folder '$SITE_DIR' not found"
  exit 1
fi

html_count=0

while IFS= read -r file; do
  html_count=$((html_count + 1))

  # strip Windows line endings so checks work on CRLF files too
  content=$(tr -d '\r' < "$file")

  # 1. <title> must exist and not be empty
  if ! printf '%s' "$content" | tr '\n' ' ' \
      | grep -qiE '<title>[[:space:]]*[^<[:space:]][^<]*</title>'; then
    fail "$file: <title> missing or empty"
  fi

  # 2. internal links
  dir=$(dirname "$file")
  while IFS= read -r link; do
    [ -z "$link" ] && continue

    case "$link" in
      http://*|https://*|//*|mailto:*|tel:*|javascript:*|data:*|'#'*|/live/*) continue ;;
    esac

    path="${link%%#*}"    # drop #fragment
    path="${path%%\?*}"   # drop ?query
    [ -z "$path" ] && continue

    case "$path" in
      /*) target="$SITE_DIR$path" ;;
      *)  target="$dir/$path" ;;
    esac

    if [ ! -e "$target" ]; then
      fail "$file: broken link -> $link"
    fi
  done < <(printf '%s\n' "$content" \
            | grep -oE "(href|src)=[\"'][^\"']*[\"']" \
            | sed -E "s/^(href|src)=[\"']//; s/[\"']\$//")

done < <(find "$SITE_DIR" -type f -name '*.html' | sort)

if [ "$html_count" -eq 0 ]; then
  fail "no .html files found in $SITE_DIR"
fi

# 3. total size
total=$(find "$SITE_DIR" -type f -exec cat {} + | wc -c | tr -d ' ')
total=${total:-0}
if [ "$total" -ge "$MAX_BYTES" ]; then
  fail "site size is $total bytes (limit: $MAX_BYTES)"
fi

echo "Checked $html_count HTML file(s), total size $total bytes."

if [ "$errors" -gt 0 ]; then
  echo "$errors problem(s) found."
  exit 1
fi

echo "All checks passed."
