#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Verify AdGuard Home's detached signature of its program.
#
#   verify-sig.sh <AdGuardHome> <AdGuardHome.sig> <signing-key.asc>
#
# signing-key.asc must hold exactly one primary key (AdGuard's release key, as reviewed).
# The signature counts only when gpgv reports it good (GOODSIG) and valid (VALIDSIG) and its
# primary key is that key; a bad signature, an expired or revoked key, any other key, and a
# missing signature do not. Prints "good <fingerprint>" and exits 0, else prints why and
# exits 1 (2: the key file is unusable).
set -euo pipefail
FILE=$1 SIG=$2 KEY=$3
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mapfile -t fprs < <(gpg --batch --with-colons --show-keys "$KEY" 2>/dev/null | awk -F: '/^pub/{p=1; next} p && /^fpr/{print $10; p=0}')
[ "${#fprs[@]}" = 1 ] && [[ ${fprs[0]} =~ ^[0-9A-F]{40}$ ]] \
  || { echo "$KEY: must hold exactly one primary key (found ${#fprs[@]})" >&2; exit 2; }
want=${fprs[0]}
mkdir -m 0700 "$T/g"
gpg --homedir "$T/g" --batch --quiet --import "$KEY" 2>/dev/null
gpg --homedir "$T/g" --batch --export > "$T/keyring.gpg"
[ -s "$SIG" ] || { echo "no signature: $SIG is missing or empty"; exit 1; }
gpgv --status-fd 3 --keyring "$T/keyring.gpg" "$SIG" "$FILE" 3>"$T/status" >/dev/null 2>&1 || true
# gpgv reports a signature as GOODSIG, EXPSIG, EXPKEYSIG, REVKEYSIG, BADSIG or ERRSIG, and a
# cryptographically valid one also as VALIDSIG (even when the key has expired or was revoked).
#   VALIDSIG <sig-key fpr> <date> <ts> <exp> <ver> <res> <pk-algo> <hash> <class> <primary fpr>
verdicts=$(awk '$2 ~ /^(GOODSIG|EXPSIG|EXPKEYSIG|REVKEYSIG|BADSIG|ERRSIG)$/ { print $2 }' "$T/status" | sort -u | paste -sd' ')
primary=$(awk '$2 == "VALIDSIG" { print $NF }' "$T/status" | sort -u)
if [ "$verdicts" = GOODSIG ] && [ "$primary" = "$want" ]; then
  echo "good $want"; exit 0
fi
echo "not trusted: gpgv reported '${verdicts:-nothing}'${primary:+ by primary key $primary}; expected a good signature by $want"
exit 1
