#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Offline tests of lib/verify-sig.sh, the check that decides whether a release's program is
# trusted. Throw-away keys are generated in a temporary GPG home; no network, no sudo, the
# user's own keyring is not touched.
#
#   tests/verify-test.sh
set -u
KIT=$(cd "$(dirname "$0")/.." && pwd)
V=$KIT/lib/verify-sig.sh
P=0 F=0
T=$(mktemp -d); trap 'gpgconf --homedir "$T/g" --kill all >/dev/null 2>&1; rm -rf "$T"' EXIT
export GNUPGHOME=$T/g; mkdir -m 0700 "$GNUPGHOME"
G() { gpg --batch --quiet --pinentry-mode loopback --passphrase '' "$@"; }
now=$(date +%s); past="$((now - 3 * 86400))"
mk() {  # name [extra gpg options...]
  local n=$1; shift
  G "$@" --quick-generate-key "$n <$n@test.invalid>" ed25519 sign "${KEYEXP:-0}" 2>/dev/null
  gpg --batch --with-colons --list-keys "=$n <$n@test.invalid>" | awk -F: '/^fpr/{print $10; exit}' > "$T/$n.fpr"
}
for n in release other; do mk "$n"; done
KEYEXP=1d mk expired --faked-system-time "$past!"   # made 3 days ago, valid for one day
mk revoked
ex() { G --armor --export "$(cat "$T/$1.fpr")" > "$T/$1.asc"; }
for n in release other expired; do ex "$n"; done
head -c 4096 /dev/urandom > "$T/AdGuardHome"
sig() {  # signer [file] -> $T/AdGuardHome.sig (binary, like upstream's)
  local s=$1 f=${2:-$T/AdGuardHome}
  case $s in
    expired) G --faked-system-time "$((past + 3600))!" -u "$(cat "$T/expired.fpr")" --detach-sign -o "$T/AdGuardHome.sig" "$f" ;;
    *) G --yes -u "$(cat "$T/$s.fpr")" --detach-sign -o "$T/AdGuardHome.sig" "$f" ;;
  esac
}
run() { bash "$V" "$T/AdGuardHome" "$T/AdGuardHome.sig" "$1" > "$T/out" 2>&1; echo $?; }
ok() { if [ "$1" = "$2" ]; then echo "PASS: $3"; P=$((P + 1)); else echo "FAIL: $3 (got '$1', want '$2')"; sed 's/^/    /' "$T/out"; F=$((F + 1)); fi; }
has() { if grep -q "$1" "$T/out"; then echo "PASS:   $2"; P=$((P + 1)); else echo "FAIL:   $2"; sed 's/^/    /' "$T/out"; F=$((F + 1)); fi; }
# Revoke "revoked" after its signature exists: the key file carries the revocation.
sig revoked; cp "$T/AdGuardHome.sig" "$T/sig.revoked"
sed 's/^:-----/-----/' "$GNUPGHOME/openpgp-revocs.d/$(cat "$T/revoked.fpr").rev" > "$T/rev.asc"
G --import "$T/rev.asc" 2>/dev/null; ex revoked
gpg --batch --with-colons --show-keys "$T/revoked.asc" 2>/dev/null | grep -q '^pub:r:' \
  || { echo "setup: could not revoke the test key" >&2; exit 2; }

echo "--- accepted"
sig release;                 ok "$(run "$T/release.asc")" 0 "a good signature by the reviewed key"
has "^good $(cat "$T/release.fpr")\$" "  and its fingerprint is printed"

echo "--- refused"
sig other;                   ok "$(run "$T/release.asc")" 1 "a signature by another key"
sig release; cp "$T/AdGuardHome" "$T/orig"; printf x >> "$T/AdGuardHome"
                             ok "$(run "$T/release.asc")" 1 "a modified program (bad signature)"
has 'BADSIG' "  (reported as a bad signature)"
cp "$T/orig" "$T/AdGuardHome"
sig expired;                 ok "$(run "$T/expired.asc")" 1 "a signature by an expired key"
has 'EXPKEYSIG\|ERRSIG' "  (reported as expired, or as unusable)"
cp "$T/sig.revoked" "$T/AdGuardHome.sig"
                             ok "$(run "$T/revoked.asc")" 1 "a signature by a revoked key"
has 'REVKEYSIG' "  (reported as revoked)"
# Substitution: a key with the same user ID as the release key, but not the reviewed one.
G --yes --quick-generate-key "release <release@test.invalid>" ed25519 sign 0 2>/dev/null
fake=$(gpg --batch --with-colons --list-keys "=release <release@test.invalid>" | awk -F: '/^fpr/{print $10}' | grep -vx "$(cat "$T/release.fpr")" | head -1)
G --yes -u "$fake" --detach-sign -o "$T/AdGuardHome.sig" "$T/AdGuardHome"
                             ok "$(run "$T/release.asc")" 1 "a key that only claims the release key's name"
rm -f "$T/AdGuardHome.sig";  ok "$(run "$T/release.asc")" 1 "no signature file"
: > "$T/AdGuardHome.sig";    ok "$(run "$T/release.asc")" 1 "an empty signature file"
sig release; cat "$T/release.asc" "$T/other.asc" > "$T/two.asc"
                             ok "$(run "$T/two.asc")" 2 "a key file with two keys is refused"
: > "$T/none.asc";           ok "$(run "$T/none.asc")" 2 "an empty key file is refused"

printf '\n%s passed, %s failed\n' "$P" "$F"; [ "$F" = 0 ]
