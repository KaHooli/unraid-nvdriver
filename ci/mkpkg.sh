#!/bin/bash
# mkpkg.sh STAGE OUT.txz - make a Slackware package. The archive's "./" entry sets the
# mode of / on the target, so directory modes are forced to 755.
set -euo pipefail
find "$1" -type d -exec chmod 755 {} +
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime="@${SOURCE_DATE_EPOCH:-$(date +%s)}" -cJf "$2" -C "$1" ./
