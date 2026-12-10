#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# The README's "AdGuard Home" badge names the newest release in upstream-reviewed/releases
# (the one the GitHub workflow builds).
#
#   badge.sh update <kit-dir>   rewrite the badge line for the newest release
#   badge.sh check  <kit-dir>   exit 1 if the badge names another release
set -euo pipefail
MODE=$1 KIT=$2
README=$KIT/README.md
# shellcheck source=releases.sh
. "$(dirname "$0")/releases.sh"
newest=$(newest_accepted "$KIT/upstream-reviewed/releases" 2>/dev/null || true)
[ -n "$newest" ] || { echo "no accepted release in upstream-reviewed/releases" >&2; exit 1; }
# shields.io static badge: label-message-colour (no dashes in a release version)
want="[![AdGuard Home](https://img.shields.io/badge/AdGuard_Home-v$newest-green)](https://github.com/AdguardTeam/AdGuardHome/releases/tag/v$newest)"
have=$(grep -m1 '^\[!\[AdGuard Home\](' "$README" || true)
[ -n "$have" ] || { echo "$README has no AdGuard Home badge line" >&2; exit 1; }
case $MODE in
  check)
    [ "$have" = "$want" ] && { echo "README badge: $newest"; exit 0; }
    echo "README badge does not name the newest accepted release $newest:" >&2
    echo "  have: $have" >&2; echo "  want: $want" >&2
    echo "  fix: lib/badge.sh update . (or build-adguardhome-deb.sh $newest --accept-upstream)" >&2
    exit 1 ;;
  update)
    [ "$have" = "$want" ] && exit 0
    python3 -I - "$README" "$want" <<'PYEOF'
import sys
p, want = sys.argv[1], sys.argv[2]
lines = open(p).read().split("\n")
i = next(n for n, l in enumerate(lines) if l.startswith("[![AdGuard Home]("))
lines[i] = want
open(p, "w").write("\n".join(lines))
PYEOF
    echo "README badge now names $newest (commit it with upstream-reviewed/)" ;;
  *) echo "usage: badge.sh update|check <kit-dir>" >&2; exit 2 ;;
esac
