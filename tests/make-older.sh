#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Make a stand-in "previous version" of a package for tests/upgrade-test.sh when no older
# release has been built: the same package with Debian revision 0 (…-1 -> …-0), so dpkg
# and apt see a real version change and run the upgrade scripts. The programs are the same,
# so it tests the packaging's upgrade path, not a change of binaries.
#
#   tests/make-older.sh <new.deb> <out-dir>     prints the path of the older .deb
set -euo pipefail
NEW=$(readlink -f "$1"); OUT=$2
ver=$(dpkg-deb -f "$NEW" Version); arch=$(dpkg-deb -f "$NEW" Architecture)
old=${ver%-*}-0
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
dpkg-deb -R "$NEW" "$T/pkg"
sed -i "s/^Version: .*/Version: $old/" "$T/pkg/DEBIAN/control"
mkdir -p "$OUT"; deb=$OUT/adguardhome_${old}_$arch.deb
dpkg-deb --root-owner-group -Zxz --build "$T/pkg" "$deb" >/dev/null
(cd "$OUT" && sha256sum "$(basename "$deb")") > "$deb.sha256"
echo "$deb"
