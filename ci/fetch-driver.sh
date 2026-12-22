#!/bin/bash
# fetch-driver.sh KERNEL VERSION WORKDIR
# Downloads everything a driver build needs. Runs on the host, because the builder image's
# curl is broken; build-driver.sh then compiles offline.
set -euo pipefail
kernel=$1 version=$2 work=$3
[[ $kernel =~ ^[0-9.]+-Unraid$ && $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "bad arguments" >&2; exit 2; }
mkdir -p "$work/linux"
curl -fsSL --retry 3 "https://github.com/ich777/unraid_kernel/releases/download/$kernel/linux-$kernel.tar.xz" | tar -xJ -C "$work/linux"
git clone -q --depth 1 --branch "v$version" https://github.com/nvdriver/nvdriver "$work/nvdriver"
git -C "$work/nvdriver" rev-parse HEAD > "$work/commit"
channel=$(sed -n 's/^channel = "\([^"]*\)".*/\1/p' "$work/nvdriver/rust-toolchain.toml")
export RUSTUP_HOME=$work/rustup
rustup toolchain install "$channel" --profile minimal --target x86_64-unknown-none --no-self-update
ln -s "toolchains/$channel-x86_64-unknown-linux-gnu" "$work/rustup/current"

# The builder image lacks libnghttp3.so.9, which its objdump needs for nvdriver's module checks.
ng=nghttp3-1.8.0
curl -fsSL --retry 3 -o "$work/$ng.tar.xz" "https://github.com/ngtcp2/nghttp3/releases/download/v${ng#*-}/$ng.tar.xz"
echo "a9dd28970977e6802a3eaf2cfaeae6d0fae60c8d2c0f2c4ce600036a7998ee9a  $work/$ng.tar.xz" | sha256sum -c -
tar -xJf "$work/$ng.tar.xz" -C "$work"
(cd "$work/$ng" && ./configure -q --enable-lib-only --disable-static && make -s -j"$(nproc)") > "$work/$ng.log" 2>&1 || { tail -n 30 "$work/$ng.log" >&2; exit 1; }
mkdir -p "$work/lib"
cp -L "$work/$ng/lib/.libs/libnghttp3.so.9" "$work/lib/"
