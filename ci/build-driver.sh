#!/bin/bash
# build-driver.sh KERNEL VERSION OUTDIR
# Runs inside ghcr.io/ich777/unraid_kernel, the toolchain Unraid modules are built with, on the
# files fetch-driver.sh put in /work. KERNEL is `uname -r` of the target, e.g. 6.18.64-Unraid.
set -euo pipefail
kernel=$1 version=$2 out=$3
here=$(cd "$(dirname "$0")" && pwd)
work=${WORK:-/work}
export PATH=$work/rustup/current/bin:$PATH
export LD_LIBRARY_PATH=$work/lib   # one library the image is missing

missing=
for t in gcc ld make python3 rustc modinfo strip objcopy objdump readelf nm tar xz; do
  "$t" --version >/dev/null 2>&1 || missing+=" $t"
done
[ -z "$missing" ] || { echo "missing or broken in the builder image:$missing" >&2; exit 1; }
rustc --version

[ "$(cat "$work/linux/include/config/kernel.release")" = "$kernel" ]
want=$(sed -n 's/^CONFIG_CC_VERSION_TEXT="\(.*\)"$/\1/p' "$work/linux/.config")
have=$(gcc --version | head -n1)
[ "$want" = "$have" ] || { echo "compiler mismatch: kernel used '$want', this image has '$have'" >&2; exit 1; }
commit=$(cat "$work/commit")
cd "$work/nvdriver"

# Upstream's own module checks run as part of this target and fail the build.
# delay-objtool: nvdriver 0.5.0 runs the kernel's objtool on its Rust object, which is already linked
# and so is refused without --link. This is the kernel's own switch (used for IBT and LTO) to run
# objtool once, with --link, on each finished module instead of on every object.
make modules KERNEL_UNAME="$kernel" KERNEL_SOURCES="$work/linux" KERNEL_OUTPUT="$work/linux" delay-objtool=y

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
parms=$(modinfo -F parm "$mods/nvidia_rs.ko")   # not piped: grep -q would stop modinfo early and fail the pipe
for p in compat_chardev_major uvm_sysfs_compat runtime_engines pci_target; do
  grep -q "^$p:" <<<"$parms" || { echo "module option $p is gone; the plugin needs updating" >&2; exit 1; }
done
install -m 755 tools/bind_dev_nodes.sh tools/fetch_580_kernel_object.sh tools/extract_gv100_firmware.py "$share/tools/"
cp LICENSE NOTICE.txt licenses/* "$share/licenses/"
echo "$version" > "$share/VERSION"; echo "$commit" > "$share/COMMIT"
echo "nvdriver: nvdriver $version ($commit) for Unraid kernel $kernel" > "$stage/install/slack-desc"
"$here/mkpkg.sh" "$stage" "$out/nvdriver-$version-${kernel//-/_}-1.txz"
