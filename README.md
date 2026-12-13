# adguardhome-deb

[![build](https://github.com/rupsdbb/adguardhome-deb/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/rupsdbb/adguardhome-deb/actions/workflows/build.yml)
[![AdGuard Home](https://img.shields.io/badge/AdGuard_Home-v1.0.2-green)](https://github.com/AdguardTeam/AdGuardHome/releases/tag/v1.0.2)

Build and publish a Debian package of [AdGuard Home](https://github.com/AdguardTeam/AdGuardHome)
for your own APT repository. The package holds AdGuard's **official release program,
unchanged**: every build checks it against the release's `checksums.txt` and GitHub's own
digests, and verifies its signature against AdGuard's release key, before anything is
packaged. The service updates through apt only: AdGuard Home's self-updater is off.

```sh
cp config.env.example config.env && $EDITOR config.env       # once: set MAINTAINER
./build-adguardhome-deb.sh --check                           # preflight: newest release, checksums, signature, review gate
./build-adguardhome-deb.sh                                   # build the newest release (this machine's architecture)
./publish-adguardhome-deb.sh --init --url file:///srv/apt/adguardhome \
    ~/adguardhome-deb-build/out/adguardhome_*.deb            # first time: creates the repository
sudo cp /srv/apt/adguardhome/adguardhome.sources /etc/apt/sources.list.d/   # this machine as a client
sudo apt update && sudo apt install adguardhome
```

Other machines use the repository over HTTP: see "Clients on other machines" below.

| Package | Architecture | Contents |
|---|---|---|
| `adguardhome` | amd64 / arm64 (the build machine's) | `/usr/bin/adguardhome` (the release program); `adguardhome.service` (user `adguardhome`, only the capabilities to bind port 53 and for DHCP, hardened); service settings `/etc/default/adguardhome`; working directory (`AdGuardHome.yaml`, query log, statistics) `/var/lib/adguardhome`; `adguardhome-nginx` and a disabled nginx HTTPS site for the web interface, with certificate issuing from your own CA and an optional renewal timer; manual pages. |

## Why the release program, not a build from source

AdGuard signs each release program with its release key. Shipping exactly that file keeps
the signature meaningful: anyone can check that `/usr/bin/adguardhome` is the file AdGuard
signed (`gpg --verify AdGuardHome.sig /usr/bin/adguardhome` with the `.sig` from the release
tarball). A build from source on the build machine would give a program nobody else has
checked. The program is a static Go build, so it needs nothing but the kernel; Lintian's
`statically-linked-binary` is overridden for it.

## Requirements

- Debian 13 (trixie) on **amd64 or arm64**; build on each architecture you install on.
- About 200 MB free for the workspace. A build takes under a minute plus the download
  (~13 MB).
- A user with working `sudo` (missing tools — `gnupg`, `gpgv`, `dpkg-dev`, `lintian`,
  `help2man`, `iproute2`… — are installed with `apt-get`; publishing writes with `sudo install`).
- Unprivileged user namespaces (`unshare -rn`): the smoke test runs AdGuard Home without network.
- Network access to github.com and api.github.com (60 API requests an hour without a token:
  a build uses one or two).

## config.env

| Setting | Meaning |
|---|---|
| `MAINTAINER` | name and address in the package's control file, changelog and copyright file (required) |
| `DIST` | Debian release named in the changelog and indexed by the repository; empty: the build machine's |
| `COPYRIGHT_YEARS` | year(s) for the packaging files' copyright |
| `RELEASES_API` | GitHub API URL of AdGuard Home's release list |
| `DOWNLOAD_URL` | where release files are downloaded (`<DOWNLOAD_URL>/v<version>/<file>`) |
| `WORKSPACE` | build workspace (default `~/adguardhome-deb-build`; `ADGUARDHOME_DEB_WORKSPACE` or `--workspace` override it) |
| `WATCH_NOTIFY` | command that receives the release watcher's report on standard input |
| `REPO_KEY` | fingerprint of the repository's signing key (written by `publish-adguardhome-deb.sh --init`) |

## build-adguardhome-deb.sh

`build-adguardhome-deb.sh [VERSION] [--check] [--revision N] [--message TEXT] [--workspace DIR]
[--no-lintian] [--clean] [--accept-upstream] [--prune N]`

`VERSION` is an AdGuard Home release such as `1.0.2`; by default the newest stable release on
GitHub. Betas (`v1.1.0-b.2`, marked as pre-releases) and drafts are never taken.

| What | From | Verified by |
|---|---|---|
| GitHub's digests of the release files | the API's release list (`RELEASES_API`) | the release must be a published, stable release |
| `checksums.txt` | `<DOWNLOAD_URL>/v<VERSION>/` (fetched on every build) | GitHub's digest of it |
| `AdGuardHome_linux_<amd64\|arm64>.tar.gz` | the same place | its line in `checksums.txt` **and** GitHub's digest of it |
| `AdGuardHome` in the tarball | — | `AdGuardHome.sig` (same tarball) by the key in `upstream-reviewed/signing-key.asc` |
| the release | `upstream-reviewed/releases` | one line per accepted release with the SHA-256 of its `checksums.txt`; must match on every build |

**Signing key.** `upstream-reviewed/signing-key.asc` is AdGuard's release key
`28645AC9776EC4C00BCE2AFC0FE641E7235E2EC6` (`AdGuard <devteam@adguard.com>`), from
keys.openpgp.org; the same fingerprint is published in AdGuard Home's wiki
([Verify releases](https://github.com/AdguardTeam/AdGuardHome/wiki/Verify-Releases)). The file
must hold that one key. A signature counts only when gpgv reports it good and valid and made
by that key: a bad signature, a missing or empty `.sig`, an expired or revoked key and any
other key (also one that only claims AdGuard's name) are refused (`tests/verify-test.sh`
checks each of these). If AdGuard ever changes its key, the build stops until you have
checked the new one and replaced the file.

**Review gate.** A release not yet in `upstream-reviewed/releases` stops the build (exit 3)
with the link to its release notes, and with a diff of whatever changed in the upstream files
below since the newest reviewed release (also in `logs/upstream-drift.diff`): accepting the
release records them as the new reviewed copies, so check `packaging/` against that diff too.
Read them, then
`build-adguardhome-deb.sh <version> --accept-upstream` and commit `upstream-reviewed/` (and
`README.md`, whose release badge it updates when this is the newest release). A release
whose `checksums.txt` changed after it was accepted is refused outright, also with
`--accept-upstream`. The build also stops when one of these changed since the last review
(diff in `logs/upstream-drift.diff`): the licence (`LICENSE.txt`), the tarball's file list,
or the program's command-line options (`adguardhome --help`, which `adguardhome.service`
and `/etc/default/adguardhome` rely on). These are recorded for the newest accepted release
only: accepting an older release (a rollback target, the start of the upgrade test) records
it in `releases` and leaves them as they are, and building it skips that comparison.

**Checks before packaging:** the program is a static ELF program of this architecture and
reports the expected version; `systemd-analyze verify` of the units (shown, not fatal);
`md5sums`; manual pages generated with help2man from `--help` (upstream ships none); smoke
test: in a network namespace with only loopback the program starts as the unit starts it,
serves the setup wizard, is set up through the wizard's API (web interface and DNS on
127.0.0.1, an administrator), answers a blocked name with `0.0.0.0` over DNS after a rule is
added through the authenticated API, has saved its settings, and stops cleanly on SIGTERM;
Lintian with `-I --pedantic` (errors and warnings stop the build; info and pedantic tags
are shown). Overrides: `statically-linked-binary` (see above) and
`initial-upload-closes-no-bugs` (a private package closes no Debian bug; reported as
unused, at info level, after revision 1).

**Output:** `out/adguardhome_<version>-<rev>_<arch>.deb` with `.sha256` (written only after
every check passed; the publish script requires it), `.buildinfo`, `.lintian` (the full
Lintian report) and `.provenance.json`: the upstream release and URL, the SHA-256 of
`checksums.txt`, of the tarball and of the program, the fingerprint of the key whose
signature verified, the kit commit that built it (`+dirty` if uncommitted changes went in),
the full input fingerprint and the package's SHA-256.

**Reproducible:** every timestamp in the package comes from its changelog entry, so the same
inputs give a byte-identical package. A new changelog entry is dated from `SOURCE_DATE_EPOCH`
when it is set (otherwise the current time): two builds of the same kit commit with the same
`SOURCE_DATE_EPOCH`, even in empty workspaces or on another machine, give the same `.deb`.

**Versions:** release `1.0.2` → `1.0.2-1`. Debian revision: 1 for a new release, the same
again if nothing changed, +1 for a rebuild with different inputs (packaging, kit,
`MAINTAINER`, `DIST`). Changelog and state per architecture in `state/<arch>/` of the
workspace: **keep `state/`**, or a rebuild starts again at revision 1 and the repository
refuses the different file under a published name. A workspace builds forward only: an older
release than its last build needs another workspace (`--workspace`).

**Pruning:** `--prune N` keeps, after a successful build, the N most recently built releases in
the workspace (downloads in `cache/`, unpacked files in `build/`, their packages in `out/`) and
deletes the rest. The release watcher passes `--prune 2` unless given other build options.
`state/` and `logs/` are never pruned.

## publish-adguardhome-deb.sh

Adds checked `.deb` files to `/srv/apt/adguardhome` (`--repo`), signs and verifies the
indexes, never replaces a pool file with different content (unless `--replace`), and
`--prune-pool N` keeps N versions per architecture (N ≥ 2, so the previous version stays for
a rollback; old files go only after the new indexes are published). `--init` creates the
layout and a signing key (recorded as `REPO_KEY`; back it up: see "Signing key" below) and
puts `adguardhome.sources` and the public key in the repository root. See
`./publish-adguardhome-deb.sh --help`.

**Interrupted publishing.** New pool files are copied first, then the indexes, each also under
`by-hash/SHA256/` and `by-hash/SHA512/<checksum>`, and the signed `Release` files last
(`InRelease` last of all). Every file is written under a temporary `.new` name and renamed.
An apt client over HTTP fetches the indexes the `InRelease` it read names, by their checksum,
so if publishing stops at any point (a crash, a power cut) it still sees the old repository
or the new one, never a mix; the next publish removes the leftover `.new` files and
finishes. `tests/publish-test.sh` stops a publish after each stage and checks exactly that.
A `file://` source (the publishing machine itself) is the exception: apt reads its plain index
names, so between an interrupted publish and the next one `apt update` there reports a hash
mismatch.

## Signing key

The repository is signed with a GPG key in the publishing user's keyring (`REPO_KEY` in
`config.env`). `--init` generates it without a passphrase, so publishing can run unattended:
protect that account. It expires after 5 years.

**Back it up** once, and keep the file offline (an encrypted USB stick, a password manager);
it is the only copy of the private key:

```sh
gpg --armor --export-secret-keys <REPO_KEY> > adguardhome-repo-key.asc
```

**Restore** on a new or reinstalled publishing machine: copy the kit with its `config.env`,
then

```sh
gpg --import adguardhome-repo-key.asc
./publish-adguardhome-deb.sh --init --url <the URL clients use>   # installs the apt keyring here
```

Clients need nothing: the key is the same.

**Expiry.** The publish script warns from 180 days before the key expires and refuses once it
has. Clients check expiry against their own copy of the public key, so extending it means
giving them the new copy before the old date:

```sh
gpg --quick-set-expire <REPO_KEY> 5y
./publish-adguardhome-deb.sh --init       # refreshes this machine's keyring and the key file in the repository
# on each client (the key file named in its adguardhome.sources, Signed-By:)
curl -fsSL http://<host>/adguardhome/adguardhome-archive-keyring.gpg | sudo tee /etc/apt/keyrings/adguardhome-archive-keyring.gpg >/dev/null
```

**A new key** (the old one lost or compromised) cannot be introduced without a break: remove
`REPO_KEY` from `config.env` and the old key file
(`/etc/apt/keyrings/adguardhome-archive-keyring.gpg`) on the publishing machine, run `--init`
(it makes a new key), and give every client the new key file as above. Until a client has
it, that client still accepts anything the old key signs: if the key was stolen, update the
clients first.

## Releasing a new version

```sh
./watch-adguardhome-releases.sh --check        # or: wait for the timer's report
./build-adguardhome-deb.sh 1.0.3               # stops for review: read the release notes
./build-adguardhome-deb.sh 1.0.3 --accept-upstream
git add upstream-reviewed README.md && git commit -m "Accept AdGuard Home 1.0.3"
./publish-adguardhome-deb.sh --prune-pool 2 ~/adguardhome-deb-build/out/adguardhome_1.0.3-1_*.deb
```

On the arm64 machine: sync the kit (with the committed `upstream-reviewed/`), build, copy the
`.deb` and its `.sha256` to the repository host and publish them there. Revisions are counted
per architecture, so one release may be `-3` on amd64 and `-1` on arm64; apt compares versions
per architecture, so that is fine.

`watch-adguardhome-releases.sh` looks for a newer stable release, builds it and never
publishes; since every new release stops for review, its usual report is "stopped for review"
with the command to run. A release is tried once (`--retry` to repeat), `--min-age HOURS`
waits until a release has been seen that long (AdGuard sometimes follows a release with a
fix within days), `--notify CMD` (or `WATCH_NOTIFY`) sends the report on, and options after
`--` go to the build (default `--prune 2`). A daily systemd user timer is in `systemd/` (it
expects the kit in `~/adguardhome-deb`, and builds a release once it is 3 days old:
`--min-age 72`):

```sh
mkdir -p ~/.config/systemd/user && cp systemd/adguardhome-deb-watch.* ~/.config/systemd/user/
systemctl --user daemon-reload && systemctl --user enable --now adguardhome-deb-watch.timer
sudo loginctl enable-linger "$USER"    # run without a login session
```

## Clients on other machines

Serve the repository's parent directory (`/srv/apt`) over HTTP (nginx:
`location /adguardhome/ { alias /srv/apt/adguardhome/; }`), run
`publish-adguardhome-deb.sh --init --url http://<host>/adguardhome` once more (it prints the
client commands), then on each client:

```sh
curl -fsSL http://<host>/adguardhome/adguardhome.sources | sudo tee /etc/apt/sources.list.d/adguardhome.sources >/dev/null
K=$(sed -n 's/^Signed-By: *//p' /etc/apt/sources.list.d/adguardhome.sources)   # where apt expects the key
sudo install -d "$(dirname "$K")"
curl -fsSL "http://<host>/adguardhome/$(basename "$K")" | sudo tee "$K" >/dev/null
sudo apt update && sudo apt install adguardhome
```

Fetch the key over a network you trust (or copy it out of band): plain HTTP does not
authenticate it. A DNS server's own clients may depend on it for name resolution: keep the
repository reachable by address, or install from a client that resolves names elsewhere.

## On the client

`apt install adguardhome` creates the `adguardhome` system user and `/etc/default/adguardhome`,
and enables and starts `adguardhome.service`. Until it is set up, AdGuard Home serves its
setup wizard on port 3000 of **every address** of the machine (upstream's default): open
`http://<machine>:3000/` right away and choose the addresses and ports of the web interface
and the DNS server and the administrator's login — until then anyone who reaches port 3000
can.

- Port 53 must be free (no other DNS server listening on all addresses, e.g. systemd-resolved's
  stub listener or dnsmasq): see `README.Debian`.
- Every AdGuard Home setting lives in `AdGuardHome.yaml` in the working directory, written by
  AdGuard Home itself. Edit it by hand only with the service stopped: it does not re-read it
  while running, and rewrites it from memory.
- `/etc/default/adguardhome` sets the working directory (`ADGUARDHOME_WORKDIR`) and extra
  options (`ADGUARDHOME_OPTS`); written once, never changed by upgrades (not a conffile). A
  working directory elsewhere needs a `ReadWritePaths=` drop-in (`systemctl edit
  adguardhome`): see `README.Debian`.
- HTTPS for the web interface through nginx: set `SERVER_NAME` in
  `/etc/adguardhome/nginx.env` and run `adguardhome-nginx enable` with a certificate of your
  own, or let `adguardhome-nginx setup-tls --name adguard.home --ca rootCA.pem --ca-key
  rootCA-key.pem [--timer]` issue one from a CA your devices trust (e.g. mkcert's). The site
  forwards to the web interface's address in `AdGuardHome.yaml`.
- Better: keep your root CA key off the server. Make an intermediate CA for it (signed by
  your root, `pathlen:0`) and give that to `setup-tls --ca` / `--ca-key`, with the root
  certificate as `--root` (required; each new certificate is checked up to it as devices
  check it, before anything changes; `--chain` adds certificates between the two). The site
  serves the certificate plus the intermediate, and devices still trust only the root; a
  stolen server gives away only the intermediate. mkcert's root can't do this: it is made
  with `pathlen:0`, so devices reject anything below an intermediate of it (`setup-tls`
  refuses).
- Each issued pair goes into its own directory under `/etc/adguardhome/tls/versions/`, taken
  into use by switching one `current` symlink: a crash never pairs a new key with an old
  certificate, a pair nginx rejects is switched back, only the pair in use is kept, and the
  timer and a manual run never interleave (lock). Pairs from older package versions are
  moved into this layout by the next renewal, not by the upgrade.
- Upgrades restart an enabled service; `systemctl disable --now adguardhome` is respected.
- `apt remove` stops the service and keeps settings and data; `apt purge` also removes
  `/etc/default/adguardhome`, `/etc/adguardhome` and the nginx site the tool wrote. The
  working directory (all of AdGuard Home's settings, query log, statistics) and the
  `adguardhome` user are never removed by the package.

Details: `/usr/share/doc/adguardhome/README.Debian`, `man adguardhome`,
`man adguardhome-nginx`.

## Rollback

```sh
apt list -a adguardhome                         # versions the repository has
sudo apt install adguardhome=<previous version>
```

A newer AdGuard Home may have migrated `AdGuardHome.yaml` to a newer `schema_version` that an
older one does not understand: stop the service and keep a copy of the file before an
upgrade you may want to undo.

## GitHub Actions (amd64 and arm64)

`.github/workflows/build.yml` builds the package on GitHub's native amd64 and arm64 runners,
inside a `debian:trixie` container, so arm64 is checked without arm64 hardware. It runs the
same `build-adguardhome-deb.sh`, so it does the same checks: checksums, signature, review
gate, smoke test and Lintian, plus `tests/review-test.sh`. A lint job runs `bash -n` and
shellcheck over every script (warnings fail it). Each package is then tested on Debian 13: on each runner a
Debian 13 container with systemd as PID 1 (`tests/debian13-systemd.Dockerfile`) runs
`tests/package-test.sh`, `tests/upgrade-test.sh`, `tests/publish-test.sh`,
`tests/watch-test.sh` and `tests/verify-test.sh`. It runs on pushes to `main`, on pull
requests, and by hand (Actions → build → Run workflow, optionally with a version).

- Builds are dated from the kit commit (`SOURCE_DATE_EPOCH`), and the newest release is built
  a second time in an empty workspace: the two `.deb` files must be identical.
- It builds the newest release in `upstream-reviewed/releases`, so commit an accepted
  release first; a release that is not accepted stops at the review gate there too.
- The upgrade test starts from the accepted release before it, which the workflow builds as
  well. With only one release accepted it starts from the same release repacked as revision
  0 (`tests/make-older.sh`), and the run says so in a notice.
- The badges at the top of this README show the result of the latest run on `main` and the
  release it built; the workflow fails if the release badge names another release than the
  newest accepted one.
- The packages are kept as workflow artifacts for 14 days. They are for checking, not for
  publishing: each run starts with an empty workspace, so its revision is always `-1` and its
  changelog and maintainer differ from your own builds. Publish packages built with your own
  workspace.

## Tests

- `tests/review-test.sh`: the review gate, offline, with stand-in releases signed by a
  throw-away key in a copy of the kit: an unreviewed release stops, accepting records it and
  its upstream files, a new release stops with the diff of its changed licence or file list,
  a release replaced upstream is refused (no sudo once the build tools are installed, no
  network).
- `tests/watch-test.sh`: the release watcher and the release list, offline (a local
  `releases.json` in place of GitHub and a stand-in build; no sudo, no network).
- `tests/verify-test.sh`: the signature check, offline with throw-away keys.
- `tests/publish-test.sh`: the publish script against a throw-away repository and apt keyring
  (sudo; signs with `REPO_KEY`, so run `publish-adguardhome-deb.sh --init` first): what it
  accepts and refuses, pruning, a publish stopped after each stage, and the signing key:
  backup, restore, refusal without the key, and extending an expiring key.
- `tests/package-test.sh <deb>`: install, the setup wizard on all addresses, setup through
  its API, DNS on 127.0.0.1:53 as the unprivileged user, the update check switched off,
  capabilities and sandbox, a hand edit of `AdGuardHome.yaml`, reinstall while enabled and
  disabled, a working directory elsewhere, the nginx site (refusals, HTTPS to the API, HSTS,
  redirect to the HTTPS port, foreign site file), `setup-tls` and renewal (also from
  intermediates one and two levels deep with `--root`/`--chain`; refusing a missing or wrong
  `--root` and a `pathlen:0` root as mkcert makes), renewal failures that must keep the pair
  in use (wrong CA key, nginx rejecting the site, a concurrent run, an interrupted run), the
  move from the older flat layout, `renew` argument checks, `enable` without openssl, remove
  and purge. **Test machine only**: needs 127.0.0.1:53 and port 3000 free, and nginx.
- `tests/upgrade-test.sh <old.deb> <new.deb>`: an upgrade as a client sees it, through a
  throw-away signed repository: settings, rules, an edit of `/etc/default/adguardhome` and a
  systemd drop-in survive, the service runs the new program, `dpkg --verify`, no old file
  left behind. **Test machine only.** `tests/make-older.sh <deb> <dir>` makes a revision-0
  copy when no older release is built.
- `tests/adg.py`: the small API and DNS client the tests use.
- `tests/debian13-systemd.Dockerfile`: a Debian 13 test machine with systemd, for running the
  tests above in a container (the workflow's; locally with docker or podman, see the file).

## Licence

The kit: GPL-3.0-or-later. AdGuard Home: GPL-3.0 (see the package's `copyright` file).
