#!/bin/bash
# Runs nvdriverctl against a fake Unraid tree with stubbed kernel and package tools.
# No module is loaded and nothing outside a temporary directory is changed.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "${tmp:?}"' EXIT
K=6.18.64-Unraid
fails=0
ok()   { if "${@:2}"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); sed 's/^/     | /' "$tmp/log"; fi; }
no()   { ! "$@"; }
has()  { grep -q -- "$1" "$tmp/log"; }
mod()  { grep -q "^$1 " "$R/proc/modules"; }
ctl()  { "$CTL" "$@" > "$tmp/log" 2>&1; }

# --- stubs -------------------------------------------------------------------
bin=$tmp/bin; mkdir -p "$bin"
stub() { { echo '#!/bin/bash'; cat; } > "$bin/$1"; chmod +x "$bin/$1"; }
stub uname <<<"echo $K"
stub logger <<<'exit 0'
stub sync <<<'exit 0'
stub depmod <<<'exit 0'
stub udevadm <<<'exit 0'
stub update_cron <<<'exit 0'
stub dmesg <<<'echo "nvidia_rs: simulated failure"'
stub removepkg <<<'exit 0'
stub nvidia-ctk <<<'exit 0'
stub nvidia-modprobe <<<'exit 1'
stub mknod <<<'echo "mknod $*" >> "$R/calls"; touch "$3"'
stub pgrep <<<'[ -e "$R/emhttpd-running" ]'
stub upgradepkg <<<'for a; do :; done; tar -xJf "$a" -C "$R"'
stub nvidia-smi <<<'[ -e "$R/smi-broken" ] && grep -q "^nvidia_rs " "$R/proc/modules" && exit 1; grep -qE "^nvidia(_rs)? " "$R/proc/modules" && echo "GPU 0: Quadro P620"'
stub modprobe <<'EOF'
echo "modprobe $*" >> "$R/calls"
if [ "$1" = nvidia_rs ]; then
  [ -e "$R/rs-broken" ] && exit 1
  touch "$R/dev/nvidia-rs-rmapi-ctl"
  # as in sysfs: a bound GPU is a link here, and it pins the module until it is unbound
  d=$R/sys/bus/pci/drivers/nvidia_rs; mkdir -p "$d"; : > "$d/unbind"
  ln -sfn ../../devices/0000:10:00.0 "$d/0000:10:00.0"
elif grep -q "^install $1 " "$R"/etc/modprobe.d/*.conf 2>/dev/null && [ ! -e "$R/var/run/unraid-nvdriver.release" ]; then exit 1; fi
echo "$1 1 0" >> "$R/proc/modules"
EOF
stub rmmod <<'EOF'
echo "rmmod $*" >> "$R/calls"
if [ "$1" = nvidia_rs ] && ! grep -qx 0000:10:00.0 "$R/sys/bus/pci/drivers/nvidia_rs/unbind"; then
  echo "rmmod: ERROR: Module nvidia_rs is in use" >&2; exit 1
fi
grep -v "^$1 " "$R/proc/modules" > "$R/proc/modules.new"; mv "$R/proc/modules.new" "$R/proc/modules"
EOF
export PATH=$bin:$PATH NVDRIVER_POLL=0 NVDRIVER_SETTLE=0

# --- fixtures ----------------------------------------------------------------
publish() { # version
  local s=$tmp/stage-$1 f=nvdriver-$1-${K//-/_}-1.txz
  mkdir -p "$s/lib/modules/$K/updates/nvdriver" "$s/usr/local/share/nvdriver/tools" "$tmp/www/$K"
  echo ko > "$s/lib/modules/$K/updates/nvdriver/nvidia_rs.ko"
  echo "$1" > "$s/usr/local/share/nvdriver/VERSION"
  printf '#!/bin/bash\nexit 0\n' > "$s/usr/local/share/nvdriver/tools/bind_dev_nodes.sh"
  chmod +x "$s/usr/local/share/nvdriver/tools/bind_dev_nodes.sh"
  "$here/ci/mkpkg.sh" "$s" "$tmp/www/$K/$f"
  echo "$1 $f $(sha256sum "$tmp/www/$K/$f" | cut -d' ' -f1)" >> "$tmp/www/$K/packages.txt"
}
fresh() { # a server with the stock 580 plugin and a Quadro P620
  R=$(mktemp -d "$tmp/root.XXXX"); export R NVDRIVER_ROOT=$R NVDRIVER_BASEURL=file://$tmp/www
  local g=$R/sys/bus/pci/devices/0000:10:00.0
  mkdir -p "$R"/{proc,dev,tmp,var/run,usr/lib64,lib/firmware,etc/modprobe.d} "$g" "$R/usr/local/emhttp/webGui/scripts"
  cp -r "$here/src/." "$R/"
  CTL=$R/usr/local/emhttp/plugins/unraid-nvdriver/scripts/nvdriverctl
  F=$R/boot/config/plugins/unraid-nvdriver
  echo 0x10de > "$g/vendor"; echo 0x1cb6 > "$g/device"; echo 0x030000 > "$g/class"
  touch "$R/usr/lib64/libnvidia-ml.so.580.196.07"; ln -s libnvidia-ml.so.580.196.07 "$R/usr/lib64/libnvidia-ml.so.1"
  printf 'nvidia_uvm 1 0\nnvidia 1 1\n' > "$R/proc/modules"
  printf 'Character devices:\n195 nvidia\n241 nvidia-uvm\n' > "$R/proc/devices"; touch "$R/dev/nvidia-uvm"
  printf '#!/bin/bash\necho "$*" >> "$R/notices"\n' > "$R/usr/local/emhttp/webGui/scripts/notify"
  chmod +x "$R/usr/local/emhttp/webGui/scripts/notify"
  touch "$R/emhttpd-running" "$R/calls" "$R/notices"
}
prepared() { fresh; mkdir -p "$F/firmware/nvidia-rs/580.178.04"; echo fw > "$F/firmware/nvidia-rs/580.178.04/gp10x.fw"; ctl setup; }
reboot() { # stock module is not loaded yet; flash modprobe rules are copied as rc.modules.local does
  rm -f "$R"/{emhttpd-running,var/run/unraid-nvdriver.release,var/run/unraid-nvdriver.loaded}; : > "$R/proc/modules"; : > "$R/calls"
  cp "$R"/boot/config/modprobe.d/*.conf "$R/etc/modprobe.d/" 2>/dev/null; modprobe nvidia; : > "$R/calls"
}
setcfg() { mkdir -p "$F"; printf '%s\n' "$@" > "$F/unraid-nvdriver.cfg"; }
publish 0.3.2; publish 0.4.0

# --- tests -------------------------------------------------------------------
prepared
ok "setup downloads and prepares" has "nvdriver is ready"
ok "setup leaves the stock driver running" mod nvidia
ok "newest release is chosen" test -s "$F/packages/$K/nvdriver-0.4.0-6.18.64_Unraid-1.txz"
ctl status
ok "status reports the GPU" has '^gpu=0000:10:00.0 0x1cb6 none$'

ctl start
ok "switch loads nvidia_rs" mod nvidia_rs
ok "switch removes stock" no mod nvidia
ok "module options are passed unglobbed" grep -q 'compat_chardev_major=1.*pci_target=\*$' "$R/calls"
ok "firmware is placed" test -s "$R/lib/firmware/nvidia-rs/580.178.04/gp10x.fw"
modprobe nvidia
ok "stock cannot be pulled in while active" no mod nvidia
ctl stop
ok "switch back restores stock" mod nvidia
ok "switch back recreates the CUDA device node" grep -qx "mknod -m 666 $R/dev/nvidia-uvm c 241 0" "$R/calls"
ok "switch back removes nvidia_rs" no mod nvidia_rs

prepared; ctl start; rm "$R/sys/bus/pci/drivers/nvidia_rs/unbind"; mkfifo "$R/sys/bus/pci/drivers/nvidia_rs/unbind"
: > "$R/calls"; NVDRIVER_UNBIND_WAIT=1 ctl stop
ok "a GPU that will not detach is reported" has "did not detach"
ok "and unloading is then not attempted" no grep -q "^rmmod nvidia_rs$" "$R/calls"
timeout 5 cat "$R/sys/bus/pci/drivers/nvidia_rs/unbind" > /dev/null   # release the waiting writer

# GPUs on which nvdriver cannot run CUDA: expected from the device id, then taken from the driver's own log
gpu_id() { echo "$1" > "$R/sys/bus/pci/devices/0000:10:00.0/device"; ctl status; }
fresh
for id in 0x13c0 0x1401 0x15f8 0x1617 0x17c8 0x1b06 0x1cb6 0x1d01; do gpu_id $id; ok "$id warns" has '^nocuda=0000:10:00.0$'; done
for id in 0x1380 0x13ba 0x1789 0x1d81 0x1e07 0x2204; do gpu_id $id; ok "$id does not warn" no has '^nocuda='; done
prepared
ok "setup warns before anything is switched" has "WARNING: nvdriver cannot run CUDA on GPU 0000:10:00.0"
ctl start
ok "a release that does not log it keeps the warning" has "WARNING: nvdriver cannot run CUDA"
cp "$bin/dmesg" "$tmp/dmesg"; cp -r "$tmp/www" "$tmp/www.bak"; publish 0.5.0
stub dmesg <<'EOF'
echo "[1.0] nvidia_rs 0000:10:00.0: Rust PCI/DMA preparation complete; runtime engines armed for first open"
echo "[1.1] nvidia_rs 0000:10:00.0: CUDA does not run on this GPU yet: nvidia-smi can work"
[ -e "$R/fecs-ok" ] && echo "[2.0] nvidia_rs 0000:10:00.0: Rust PCI/DMA preparation complete; runtime engines armed for first open"
exit 0
EOF
prepared; gpu_id 0x1380; ctl start; ctl status
ok "a GPU the driver reports gets the warning" has '^nocuda=0000:10:00.0$'
ctl stop; ctl status
ok "its report is dropped with the driver" no has '^nocuda='
prepared; touch "$R/fecs-ok"; ctl start
ok "no warning when the driver runs CUDA" no has "cannot run CUDA"
ctl status
ok "an earlier start in the log is ignored" no has '^nocuda='
cp "$tmp/dmesg" "$bin/dmesg"; rm -rf "${tmp:?}/www"; mv "$tmp/www.bak" "$tmp/www"

prepared; touch "$R/rs-broken"; ctl start
ok "failed module load falls back to stock" mod nvidia
prepared; touch "$R/smi-broken"; ctl start
ok "failed nvidia-smi falls back to stock" mod nvidia
ok "failed nvidia-smi unloads nvidia_rs" no mod nvidia_rs

prepared; mkdir -p "$R/proc/4242/fd"; echo ffmpeg > "$R/proc/4242/comm"; ln -s /dev/nvidia0 "$R/proc/4242/fd/5"; : > "$R/calls"; ctl start
ok "a busy GPU is refused" has "PID 4242 ffmpeg"
ok "a busy GPU is not touched" test ! -s "$R/calls"

persist() { # a real process that the fake /proc shows as nvidia-persistenced
  sleep 300 & PD=$!
  mkdir -p "$R/proc/$PD/fd"; echo nvidia-persiste > "$R/proc/$PD/comm"
  printf 'nvidia-persistenced\0--verbose\0' > "$R/proc/$PD/cmdline"; ln -s /dev/nvidia0 "$R/proc/$PD/fd/3"
}
stub nvidia-persistenced <<<'echo "persistenced $*" >> "$R/calls"'
stub sleep <<<'for p in "$R"/proc/[0-9]*; do n=${p##*/}; command kill -0 "$n" 2>/dev/null || rm -rf "${p:?}"; done; exec /bin/sleep "$@"'
prepared; persist; ctl start
ok "nvidia-persistenced does not block the switch" mod nvidia_rs
ok "nvidia-persistenced is stopped" no kill -0 "$PD"
ctl stop
ok "nvidia-persistenced returns with stock" grep -q '^persistenced --verbose$' "$R/calls"
prepared; persist; mkdir -p "$R/proc/$$/fd"; echo ffmpeg > "$R/proc/$$/comm"; ln -s /dev/nvidia0 "$R/proc/$$/fd/5"; ctl start
ok "a real GPU user still blocks the switch" has "ffmpeg"
ok "and nvidia-persistenced is then left alone" kill -0 "$PD"
kill "$PD"
rm -f "$bin/sleep"; hash -r

# A release whose extractor changed: old packs keep working and are refreshed on request.
stub zstd <<<'exit 0'
stub python3 <<<'while [ $# -gt 0 ]; do if [ "$1" = --out ]; then echo new > "${2%/*}/gp10x.fw"; fi; shift; done'
prepared
tools=$R/usr/local/share/nvdriver/tools; fw=$F/firmware/nvidia-rs/580.178.04/gp10x.fw
echo v2 > "$tools/extract_gv100_firmware.py"; echo 'exit 1' > "$tools/fetch_580_kernel_object.sh"
ctl status
ok "firmware from another release is reported" has '^firmware_stale=yes$'
ctl setup
ok "a failed refresh keeps the old firmware" grep -qx fw "$fw"
ctl start
ok "older firmware does not block the switch" mod nvidia_rs
ok "older firmware is mentioned" has "prepared by another nvdriver release"
echo 'exit 0' > "$tools/fetch_580_kernel_object.sh"; ctl setup
ok "setup refreshes older firmware" grep -qx new "$fw"
ctl status
ok "refreshed firmware is current" has '^firmware_stale=no$'
rm -f "$bin/python3" "$bin/zstd"; hash -r

prepared; ln -sf libnvidia-ml.so.595.71.05 "$R/usr/lib64/libnvidia-ml.so.1"; ctl start
ok "unsupported userspace is refused" has "needs a 580"
fresh; ctl start
ok "missing firmware is refused" has "firmware has not been prepared"
ok "missing firmware leaves stock" mod nvidia

fresh; setcfg 'BOOT="yes"'; ctl settings
ok "boot cannot be enabled before setup" grep -q 'BOOT="no"' "$F/unraid-nvdriver.cfg"
fresh; setcfg 'MODARGS="x=1; reboot"' 'VERSION="$(id)"'; ctl settings
ok "hostile module options are cleared" grep -q 'MODARGS=""' "$F/unraid-nvdriver.cfg"
ok "hostile version is reset" grep -q 'VERSION="latest"' "$F/unraid-nvdriver.cfg"

prepared; setcfg 'BOOT="yes"'; ctl settings; reboot
ok "stock is kept off at boot" no mod nvidia
ctl boot
ok "boot starts nvdriver" mod nvidia_rs
sleep 0.3
ok "a stable boot clears the marker" test ! -e "$F/boot-pending"
reboot; touch "$F/boot-pending"; ctl boot
ok "a crashed boot returns to stock" mod nvidia
ok "a crashed boot disables autostart" grep -q 'BOOT="no"' "$F/unraid-nvdriver.cfg"
ok "a crashed boot notifies" grep -q "went down" "$R/notices"

prepared; setcfg 'BOOT="yes"'; ctl settings; find "$F/packages" -name '*.txz' -delete; reboot
NVDRIVER_BASEURL=file://$tmp/nowhere ctl boot
ok "no build for a new kernel falls back to stock" mod nvidia
prepared; setcfg 'BOOT="yes"'; ctl settings; ctl boot
ok "installing the plugin by hand switches nothing" no mod nvidia_rs
prepared; reboot; ctl boot
ok "boot is off by default" no mod nvidia_rs

prepared; publish 0.5.0; ctl start; cp "$F/packages/$K/nvdriver-0.4.0-6.18.64_Unraid-1.txz" "$tmp/x" ; ctl cron
ok "daily check downloads a new release" test -s "$F/packages/$K/nvdriver-0.5.0-6.18.64_Unraid-1.txz"
ok "a running driver is not replaced" grep -q '0.4.0' "$R/var/run/unraid-nvdriver.loaded"
ctl start
ok "switching again uses the new release" grep -q '0.5.0' "$R/var/run/unraid-nvdriver.loaded"
publish 0.6.0; setcfg 'UPDATES="notify"'; ctl cron
ok "notify-only does not download" test ! -e "$F/packages/$K/nvdriver-0.6.0-6.18.64_Unraid-1.txz"
setcfg 'VERSION="0.3.2"'; ctl setup; ctl start
ok "a pinned release is honoured" grep -q '0.3.2' "$R/var/run/unraid-nvdriver.loaded"

fresh; sed -i 's/[0-9a-f]\{64\}$/0000000000000000000000000000000000000000000000000000000000000000/' "$tmp/www/$K/packages.txt"; ctl download
ok "a bad checksum is rejected" has "checksum mismatch"
ok "a rejected download leaves nothing" test -z "$(find "$F/packages" -type f 2>/dev/null)"

prepared; ctl start; ctl remove
ok "remove returns to stock" mod nvidia
ok "remove cleans up" test ! -e "$F" -a ! -e "$R/etc/modprobe.d/unraid-nvdriver.conf"

# --- plugin file -------------------------------------------------------------
"$here/ci/build-plugin.sh" someone/unraid-nvdriver 2026.01.01.0000 "$tmp/dist" > "$tmp/log" 2>&1
pkg=$tmp/dist/unraid-nvdriver-2026.01.01.0000-noarch-1.txz
if command -v php >/dev/null; then
  php -r '$x=simplexml_load_file($argv[1],null,LIBXML_NOCDATA|LIBXML_NOENT); exit($x && (string)$x->FILE[1]->SHA256===hash_file("sha256",$argv[2]) && basename($x->FILE[1]["Name"])===basename($argv[2]) ? 0 : 1);' "$tmp/dist/unraid-nvdriver.plg" "$pkg" 2>> "$tmp/log"
  ok ".plg parses and matches its package" test $? = 0
  sed '1,/^---$/d' "$here/src/usr/local/emhttp/plugins/unraid-nvdriver/unraid-nvdriver.page" > "$tmp/page.php"
  # Unraid replaces _(text)_ before PHP sees the page (parse_text in Translations.php), so check the result of that
  php -r 'file_put_contents($argv[1], preg_replace_callback("/_\((.+?)\)_/m", fn($m) => $m[1], file_get_contents($argv[1])));' "$tmp/page.php"
  php -d short_open_tag=1 -l "$tmp/page.php" >> "$tmp/log" 2>&1; ok "settings page is valid PHP" test $? = 0
  php -l "$here/src/usr/local/emhttp/plugins/unraid-nvdriver/scripts/nvdriver_task" >> "$tmp/log" 2>&1; ok "task runner is valid PHP" test $? = 0
fi
ok "package root is mode 755 and root-owned" grep -q '^drwxr-xr-x 0/0' <(tar -tvJf "$pkg" | head -n1)

echo; if [ $fails = 0 ]; then echo "all tests passed"; else echo "$fails failed"; exit 1; fi
