#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Offline test of build-adguardhome-deb.sh's review gate: a copy of the kit, a local stand-in
# for GitHub (releases.json and the release files behind file:// URLs), stand-in release
# tarballs whose AdGuardHome is a small script, signed with a throwaway key that replaces the
# copy's upstream-reviewed/signing-key.asc. The builds stop at the review gate, or after it at
# the program check (the stand-in is not AdGuard's static program). No network.
#
#   tests/review-test.sh
set -u
KIT=$(cd "$(dirname "$0")/.." && pwd)
P=0 F=0 FAILS=()
pass() { echo "PASS: $*"; P=$((P + 1)); }
fail() { echo "FAIL: $*"; F=$((F + 1)); FAILS+=("$*"); }
t() { local what=$1; shift; if "$@" >/dev/null 2>&1; then pass "$what"; else fail "$what"; fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
ARCH=$(dpkg --print-architecture)

K=$T/kit
mkdir -p "$K"
(cd "$KIT" && tar --exclude=./.git --exclude=./config.env -cf - .) | tar -xf - -C "$K"
rm -f "$K"/upstream-reviewed/*
cat > "$K/config.env" <<EOT
MAINTAINER="Review Test <test@example.invalid>"
DIST=trixie
COPYRIGHT_YEARS=2026
WORKSPACE=$T/ws
EOT
export ADGUARDHOME_RELEASES_API=file://$T/api ADGUARDHOME_DOWNLOAD_URL=file://$T/dl
mkdir -p "$T/api" "$T/dl"
echo '[]' > "$T/api/releases.json"

export GNUPGHOME=$T/gnupg
mkdir -m 0700 "$GNUPGHOME"
gpg --batch --pinentry-mode loopback --passphrase '' --quick-generate-key "Review Test <test@example.invalid>" ed25519 sign 1d >/dev/null 2>&1
gpg --batch --armor --export > "$K/upstream-reviewed/signing-key.asc"

# mkrel VERSION [licence|newfile]: AdGuardHome_linux_<arch>.tar.gz, checksums.txt and a
# releases.json entry with GitHub's digests
mkrel() {
  local v=$1 var=${2:-} d=$T/src/$1/AdGuardHome
  rm -rf "$T/src/$1"; mkdir -p "$d" "$T/dl/v$v"
  printf '#!/bin/sh\necho "Usage: ./AdGuardHome [options]"\necho "  --work-dir  working directory"\nexit 64\n' > "$d/AdGuardHome"
  chmod 0755 "$d/AdGuardHome"
  gpg --batch --yes --detach-sign -o "$d/AdGuardHome.sig" "$d/AdGuardHome"
  printf 'GNU GENERAL PUBLIC LICENSE\nVersion 3%s\n' "$([ "$var" = licence ] && echo ' (changed)')" > "$d/LICENSE.txt"
  echo "# $v" > "$d/CHANGELOG.md"; echo "AdGuard Home $v" > "$d/README.md"
  [ "$var" != newfile ] || echo extra > "$d/NEW.txt"
  tar -czf "$T/dl/v$v/AdGuardHome_linux_$ARCH.tar.gz" -C "$T/src/$1" ./AdGuardHome
  (cd "$T/dl/v$v" && sha256sum AdGuardHome_linux_*.tar.gz > checksums.txt)
  python3 -I - "$T/api/releases.json" "$T/dl/v$v" "$v" <<'PYEOF'
import hashlib, json, os, sys
p, d, v = sys.argv[1:]
rows = [r for r in json.load(open(p)) if r["tag_name"] != "v" + v]
assets = [{"name": n, "digest": "sha256:" + hashlib.sha256(open(os.path.join(d, n), "rb").read()).hexdigest()}
          for n in sorted(os.listdir(d))]
rows.append({"tag_name": "v" + v, "draft": False, "prerelease": False, "assets": assets})
json.dump(rows, open(p, "w"))
PYEOF
}
build() { bash "$K/build-adguardhome-deb.sh" "$@" > "$T/out" 2>&1; echo $?; }

mkrel 1.0.0
rc=$(build 1.0.0)
t "an unreviewed release stops for review" bash -c "[ $rc = 3 ] && grep -q 'STOPPED FOR REVIEW: release 1.0.0 is not yet reviewed' '$T/out'"
t "  no upstream-file diff without a snapshot" bash -c "! grep -q 'differ from the reviewed snapshot' '$T/out'"
rc=$(build 1.0.0 --accept-upstream)
t "accepting records the release and its upstream files" bash -c "grep -q '^1.0.0 ' '$K/upstream-reviewed/releases' && test -f '$K/upstream-reviewed/release-files' && grep -q 'Version 3$' '$K/upstream-reviewed/LICENSE.txt'"
t "  the build goes on past the gate (and refuses the stand-in program)" bash -c "[ $rc != 3 ] && grep -q 'reviewed (checksums.txt' '$T/out'"

mkrel 1.0.1
rc=$(build 1.0.1)
t "a new release with unchanged upstream files stops without a diff" bash -c "[ $rc = 3 ] && ! grep -q 'differ from the reviewed snapshot' '$T/out'"

mkrel 1.0.2 licence
rc=$(build 1.0.2)
t "a new release stops for review and shows its licence change" bash -c "[ $rc = 3 ] && grep -q '^+Version 3 (changed)' '$T/out' && grep -q 'differ from the reviewed snapshot' '$T/out'"
t "  the diff is kept in the workspace log" grep -q '^+Version 3 (changed)' "$T/ws/logs/upstream-drift.diff"

mkrel 1.0.3 newfile
rc=$(build 1.0.3)
t "a new release stops for review and shows a new file" bash -c "[ $rc = 3 ] && grep -q '^+NEW.txt' '$T/out'"

mkrel 1.0.0 licence
rc=$(build 1.0.0)
t "an accepted release replaced upstream is refused" bash -c "[ $rc != 0 ] && [ $rc != 3 ] && grep -q 'replaced upstream' '$T/out'"

echo
echo "$P passed, $F failed"
[ "$F" = 0 ] || { printf '  failed: %s\n' "${FAILS[@]}"; exit 1; }
