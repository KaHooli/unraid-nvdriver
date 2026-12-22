#!/bin/bash
# build-plugin.sh OWNER/REPO VERSION OUTDIR - build the webGUI package and its .plg
set -euo pipefail
repo=$1 version=$2 out=$3 name=unraid-nvdriver
[[ $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ && $version =~ ^[0-9.]+$ ]] || { echo "bad arguments" >&2; exit 2; }
here=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$out"; out=$(cd "$out" && pwd)
stage=$(mktemp -d); trap 'rm -rf "${stage:?}"' EXIT
cp -a "$here/src/." "$stage/"
plug=$stage/usr/local/emhttp/plugins/$name
chmod 755 "$plug"/scripts/* "$plug"/event/*
echo "$repo" > "$plug/repo"
printf '**nvdriver**\n\nInstalls the open source nvdriver kernel module for NVIDIA GPUs and keeps it up to date.\n' > "$plug/README.md"
mkdir -p "$stage/install"
printf '%s: %s\n' "$name" "nvdriver control panel for Unraid" > "$stage/install/slack-desc"
pkg=$name-$version-noarch-1.txz
"$here/ci/mkpkg.sh" "$stage" "$out/$pkg"
sha=$(sha256sum "$out/$pkg" | cut -d' ' -f1)
sed -e "s|@VERSION@|$version|" -e "s|@REPO@|$repo|" -e "s|@AUTHOR@|${repo%%/*}|" -e "s|@SHA256@|$sha|" \
  "$here/$name.plg.in" > "$out/$name.plg"
