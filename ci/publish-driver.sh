#!/bin/bash
# publish-driver.sh DIR - upload DIR/<kernel>/nvdriver-*.txz to the release named after the kernel.
set -euo pipefail
shopt -s nullglob   # nothing built: nothing to publish
for d in "$1"/*/; do
  kernel=$(basename "$d")
  gh release view "$kernel" >/dev/null 2>&1 ||
    gh release create "$kernel" --latest=false --title "Unraid kernel $kernel" --notes "nvdriver packages for Unraid kernel $kernel"
  list=$(mktemp)
  gh release download "$kernel" -p packages.txt -O - > "$list" 2>/dev/null || true
  for f in "$d"nvdriver-*.txz; do
    b=$(basename "$f"); v=${b#nvdriver-}; v=${v%%-*}
    gh release upload "$kernel" "$f" --clobber
    { grep -v "^$v " "$list" || true; echo "$v $b $(sha256sum "$f" | cut -d' ' -f1)"; } | sort -V > "$list.new"
    mv "$list.new" "$list"
  done
  cp "$list" "$d/packages.txt"
  gh release upload "$kernel" "$d/packages.txt" --clobber
done
