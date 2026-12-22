#!/bin/bash
# build-driver.sh KERNEL VERSION OUTDIR
# Runs inside ghcr.io/ich777/unraid_kernel, the toolchain Unraid modules are built with.
# KERNEL is `uname -r` of the target, for example 6.18.64-Unraid.
set -euo pipefail
kernel=$1 version=$2 out=$3
[[ $kernel =~ ^[0-9.]+-Unraid$ && $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "bad arguments" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
work=${WORK:-/work}; mkdir -p "$work/linux" "$out"

echo "== kernel tree"
curl -fsSL --retry 3 "https://github.com/ich777/unraid_kernel/releases/download/$kernel/linux-$kernel.tar.xz" | tar -xJ -C "$work/linux"
[ "$(cat "$work/linux/include/config/kernel.release")" = "$kernel" ]
want=$(sed -n 's/^CONFIG_CC_VERSION_TEXT="\(.*\)"$/\1/p' "$work/linux/.config")
have=$(gcc --version | head -n1)
[ "$want" = "$have" ] || { echo "compiler mismatch: kernel used '$want', this image has '$have'" >&2; exit 1; }

echo "== nvdriver v$version"
git clone -q --depth 1 --branch "v$version" https://github.com/nvdriver/nvdriver "$work/nvdriver"
cd "$work/nvdriver"
commit=$(git rev-parse HEAD)
channel=$(sed -n 's/^channel = "\([^"]*\)".*/\1/p' rust-toolchain.toml)
curl -fsSL --retry 3 https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init -o "$work/rustup-init"
curl -fsSL --retry 3 https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init.sha256 | awk -v f="$work/rustup-init" '{print $1"  "f}' | sha256sum -c -
chmod +x "$work/rustup-init"
"$work/rustup-init" -y -q --profile minimal --default-toolchain "$channel" --component rustfmt,clippy --target x86_64-unknown-none
export PATH=$HOME/.cargo/bin:$PATH

# Upstream's own module checks run as part of this target and fail the build.
make modules KERNEL_UNAME="$kernel" KERNEL_SOURCES="$work/linux" KERNEL_OUTPUT="$work/linux"

echo "== package"
stage=$work/stage
mods=$stage/lib/modules/$kernel/updates/nvdriver share=$stage/usr/local/share/nvdriver
mkdir -p "$mods" "$share/tools" "$share/licenses" "$stage/install"
for m in nvidia_rs nvidia_rs_modeset nvidia_rs_drm nvidia_rs_peermem; do
  ko=kernel-open/$m.ko
  if [ ! -f "$ko" ]; then [ "$m" != nvidia_rs ] || exit 1; continue; fi
  magic=$(modinfo -F vermagic "$ko")
  [ "${magic%% *}" = "$kernel" ] || { echo "$m built for '$magic'" >&2; exit 1; }
  strip --strip-debug -o "$mods/$m.ko" "$ko"
done
for p in compat_chardev_major uvm_sysfs_compat runtime_engines pci_target; do
  modinfo -F parm "$mods/nvidia_rs.ko" | grep -q "^$p:" || { echo "module option $p is gone; the plugin needs updating" >&2; exit 1; }
done
install -m 755 tools/bind_dev_nodes.sh tools/fetch_580_kernel_object.sh tools/extract_gv100_firmware.py "$share/tools/"
cp LICENSE NOTICE.txt licenses/* "$share/licenses/"
echo "$version" > "$share/VERSION"; echo "$commit" > "$share/COMMIT"
echo "nvdriver: nvdriver $version ($commit) for Unraid kernel $kernel" > "$stage/install/slack-desc"
"$here/mkpkg.sh" "$stage" "$out/nvdriver-$version-${kernel//-/_}-1.txz"
