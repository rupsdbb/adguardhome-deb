#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Offline test of watch-adguardhome-releases.sh (and of lib/releases.sh's release list): a
# copy of the kit whose build script is a stand-in, and a local releases.json (file:// URL) in
# place of GitHub's release list. No network, no sudo.
set -u
KIT=$(cd "$(dirname "$0")/.." && pwd)
P=0 F=0
ok() { if [ "$1" = "$2" ]; then echo "PASS: $3"; P=$((P + 1)); else echo "FAIL: $3 (got '$1', want '$2')"; F=$((F + 1)); fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/kit/lib" "$T/api"; cp "$KIT/watch-adguardhome-releases.sh" "$T/kit/"; cp "$KIT/lib/releases.sh" "$T/kit/lib/"
cat > "$T/kit/config.env" <<EOT
RELEASES_API=file://$T/api
WORKSPACE=$T/ws
WATCH_NOTIFY="cat >> $T/notified"
EOT
# Stand-in build: the result comes from $T/result; records its arguments; writes state as the
# real build does on success.
cat > "$T/kit/build-adguardhome-deb.sh" <<'EOT'
#!/bin/bash
echo "$@" >> "$T_DIR/calls"
r=$(cat "$T_DIR/result")
case $r in
  ok) a=$(dpkg --print-architecture); mkdir -p "$T_DIR/ws/state/$a"
      printf 'LAST_RELEASE=%s\nLAST_UPSTREAM=%s\n' "$1" "$1" > "$T_DIR/ws/state/$a/last.env"
      echo "  /out/adguardhome_$1-1_$a.deb"; exit 0 ;;
  review) echo "STOPPED FOR REVIEW: release $1 is not yet reviewed"; exit 3 ;;
  *) echo "boom"; exit 1 ;;
esac
EOT
chmod +x "$T/kit/build-adguardhome-deb.sh"; export T_DIR=$T
# rel TAG [prerelease] [draft]: add a release to the list (GitHub lists newest first, but the
# order is not relied upon)
echo '[]' > "$T/api/releases.json"
rel() {
  python3 -I - "$T/api/releases.json" "$1" "${2:-false}" "${3:-false}" <<'PYEOF'
import json, sys
p, tag, pre, draft = sys.argv[1], sys.argv[2], sys.argv[3] == "true", sys.argv[4] == "true"
rows = json.load(open(p))
rows.append({"tag_name": tag, "prerelease": pre, "draft": draft, "assets": [
    {"name": "checksums.txt", "digest": "sha256:" + "a" * 64},
    {"name": "AdGuardHome_linux_amd64.tar.gz", "digest": "sha256:" + "b" * 64}]})
json.dump(rows, open(p, "w"))
PYEOF
}
W() { "$T/kit/watch-adguardhome-releases.sh" "$@" >"$T/out" 2>&1; echo $?; }
calls() { wc -l < "$T/calls" 2>/dev/null | tr -d ' ' || echo 0; }

ok "$(W)" 1 "no release: lookup fails"
rel v0.107.79; rel v1.0.1; rel v0.107.80; rel v1.0.0; rel v1.1.0-b.2 true; rel v1.9.0 false true; rel v1.0.10-rc1
ok "$(W --check)" 4 "--check reports a new release"
grep -q 'new AdGuard Home release: 1.0.1 ' "$T/out"; ok $? 0 "newest stable by version (betas, drafts and other tags ignored)"
echo review > "$T/result"
ok "$(W)" 3 "new release stops for review"
grep -q 'accept-upstream' "$T/notified"; ok $? 0 "review report sent to the notify command"
ok "$(sed -n 1p "$T/calls")" "1.0.1 --prune 2" "build called with the release and --prune 2"
ok "$(W)" 0 "not retried automatically"; ok "$(calls)" 1 "  (no second build)"
echo ok > "$T/result"
ok "$(W --retry)" 0 "--retry builds it"
ok "$(W)" 0 "built release: nothing to do"; ok "$(calls)" 2 "  (no further build)"
rel v1.0.2; echo fail > "$T/result"
ok "$(W -- --no-lintian)" 1 "failed build reported"
ok "$(sed -n 3p "$T/calls")" "1.0.2 --no-lintian" "build options after -- replace the default"
ok "$(W -- --accept-upstream)" 2 "--accept-upstream refused for unattended builds"
rel v1.0.10
ok "$(W --check)" 4 "1.0.10 is found"
grep -q 'release: 1.0.10 ' "$T/out"; ok $? 0 "  and it is newer than 1.0.2 (numeric, not text order)"
ok "$(W --min-age 1)" 0 "--min-age waits for a newly seen release"; ok "$(calls)" 3 "  (no build yet)"

echo "--- lib/releases.sh"
. "$KIT/lib/releases.sh"
ok "$(asset_digests "file://$T/api" 1.0.2 | head -1)" "$(printf 'a%.0s' $(seq 64)) checksums.txt" "asset_digests lists GitHub's digests"
asset_digests "file://$T/api" 1.1.0-b.2 >/dev/null 2>&1; ok $? 1 "asset_digests refuses a pre-release"
asset_digests "file://$T/api" 9.9.9 >/dev/null 2>&1; ok $? 1 "asset_digests refuses an unknown release"
printf '1.0.2 x\n0.107.80 y\n1.0.10 z\n' > "$T/rel"
ok "$(newest_accepted "$T/rel")" 1.0.10 "newest_accepted orders numerically"
valid_release 1.1.0-b.2; ok $? 1 "valid_release rejects a beta"

printf '\n%s passed, %s failed\n' "$P" "$F"; [ "$F" = 0 ]
