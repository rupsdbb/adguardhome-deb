# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck shell=bash
# Release lookup on GitHub, shared by the build, the watcher, the README badge and CI.
# Sourced; needs curl and python3.
#
# RELEASES_API is the GitHub API URL of the repository's release list
# (https://api.github.com/repos/AdguardTeam/AdGuardHome/releases). For tests it may be a
# file:// URL of a directory holding releases.json (the same JSON, saved).
# Only stable releases count: tags vX.Y.Z that are neither drafts nor pre-releases
# (AdGuard's betas are tagged vX.Y.Z-b.N and marked as pre-releases).

valid_release() { [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; }

# The release list as JSON on stdout (the newest 100 releases, betas included). With
# GITHUB_TOKEN set (GitHub Actions) the request is authenticated: GitHub limits anonymous
# API requests to 60 an hour per address, which shared runners exhaust.
releases_json() {  # releases-api-url
  if [[ $1 == file://* ]]; then cat "${1#file://}/releases.json"; return; fi
  local auth=()
  [ -z "${GITHUB_TOKEN:-}" ] || auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
  curl -fsSL --max-time 60 --retry 3 -H 'Accept: application/vnd.github+json' \
    -H 'X-GitHub-Api-Version: 2022-11-28' "${auth[@]}" "$1?per_page=100"
}

# Lines "<version> ..." on stdin, sorted oldest first by version.
sort_releases() { LC_ALL=C sort -t. -k1,1n -k2,2n -k3,3n; }

# Every stable release, newest first. (The whole list is read before printing: a reader that
# stops early must not make the writer fail under pipefail.)
list_releases() {  # releases-api-url
  local json; json=$(releases_json "$1") || return 1
  python3 -I -c '
import json, re, sys
rows = json.loads(sys.stdin.read())
vs = [r["tag_name"][1:] for r in rows
      if not r.get("draft") and not r.get("prerelease")
      and re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", r.get("tag_name", ""))]
for v in sorted(set(vs), key=lambda v: tuple(map(int, v.split("."))), reverse=True):
    print(v)' <<<"$json"
}

latest_release() {  # releases-api-url
  local all; all=$(list_releases "$1") || return 1
  sed -n 1p <<<"$all"
}

# GitHub's own sha256 of each asset of release <version>: lines "<sha256> <asset name>".
# Fails if the release is not in the list, is a draft or pre-release, or an asset has no digest.
asset_digests() {  # releases-api-url version
  local json; json=$(releases_json "$1") || return 1
  python3 -I -c '
import json, re, sys
tag = "v" + sys.argv[1]
rows = [r for r in json.loads(sys.stdin.read()) if r.get("tag_name") == tag]
if len(rows) != 1 or rows[0].get("draft") or rows[0].get("prerelease"):
    sys.exit(f"{tag}: no such stable release in the list")
for a in rows[0]["assets"]:
    m = re.fullmatch(r"sha256:([0-9a-f]{64})", a.get("digest") or "")
    if not m:
        sys.exit(tag + ": asset " + a["name"] + " has no sha256 digest")
    print(m.group(1), a["name"])' "$2" <<<"$json"
}

# The newest release in an upstream-reviewed/releases file.
newest_accepted() { sort_releases < "$1" | sed -n '$s/ .*//p'; }

# Where a release's files are downloaded from.
release_url() { echo "$1/v$2"; }   # download-url version
