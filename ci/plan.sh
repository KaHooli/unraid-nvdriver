#!/bin/bash
# plan.sh [KERNELS] [VERSION] - print the builds still missing as a JSON matrix.
# Defaults: the newest six Unraid kernels and nvdriver's newest stable tag.
set -euo pipefail
kernels=${1:-} version=${2:-}
tags() { git ls-remote --tags --refs "https://github.com/$1" | sed 's|.*refs/tags/||'; }
[ -n "$kernels" ] || kernels=$(tags ich777/unraid_kernel | grep -E '^[0-9.]+-Unraid$' | sort -V | tail -n 6)
[ -n "$version" ] || version=$(tags nvdriver/nvdriver | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1)
version=${version#v}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "bad version" >&2; exit 2; }
sep="" out='{"include":['
for k in $kernels; do
  [[ $k =~ ^[0-9.]+-Unraid$ ]] || { echo "bad kernel $k" >&2; exit 2; }
  # packages.txt is written last, so an entry there means the build is complete
  if curl -fsL "https://github.com/${GITHUB_REPOSITORY:-none/none}/releases/download/$k/packages.txt" 2>/dev/null | grep -q "^$version "; then continue; fi
  out+="$sep{\"kernel\":\"$k\",\"version\":\"$version\"}"; sep=,
done
echo "$out]}"
