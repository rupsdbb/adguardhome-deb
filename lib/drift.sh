#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Upstream files the packaging depends on, compared with the copies last reviewed.
#
#   drift.sh snapshot <release-dir> <reviewed-dir>   record them as reviewed
#   drift.sh compare  <reviewed-dir> <release-dir>   exit 1 (diff on stdout) if changed
#
# release-dir: the unpacked release tarball (its AdGuardHome/ directory).
#   LICENSE.txt     the licence (copied into the package's copyright file)
#   release-files   the tarball's file list (what the package picks from)
#   help-output     "AdGuardHome --help": the command-line options adguardhome.service and
#                   the default settings file use
set -euo pipefail
gather() {  # release out
  mkdir -p "$2"
  cp "$1/LICENSE.txt" "$2/LICENSE.txt"
  (cd "$1" && find . -mindepth 1 \( -type f -o -type l \) ! -name .done -printf '%P\n' | LC_ALL=C sort) > "$2/release-files"
  # (the usage line names the program as it was started: made path-independent; --help
  # exits with status 64)
  { "$1/AdGuardHome" --help 2>&1 || true; } | sed "s#$1/AdGuardHome#AdGuardHome#g; s#\./AdGuardHome#AdGuardHome#g" > "$2/help-output"
}
case $1 in
  snapshot) gather "$2" "$3" ;;
  compare)
    T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
    gather "$3" "$T"
    rc=0
    for f in LICENSE.txt release-files help-output; do
      diff -u --label "reviewed/$f" --label "release/$f" "$2/$f" "$T/$f" || rc=1
    done
    exit $rc ;;
  *) echo "usage: drift.sh snapshot|compare ..." >&2; exit 2 ;;
esac
