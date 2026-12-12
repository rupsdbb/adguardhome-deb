#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Upgrade of an installed, set-up AdGuard Home through a signed APT repository, as a client
# sees it:
#
#   tests/upgrade-test.sh <old.deb> <new.deb>
#
# Publishes <old.deb> with publish-adguardhome-deb.sh into a throw-away repository
# (/srv/apt/adguardhome-upgrade-test, its own apt keyring), installs it with apt on this
# machine, finishes the setup through the wizard's API (DNS on 127.0.0.1:53), adds filtering
# rules, an edit of /etc/default/adguardhome and a systemd drop-in, then publishes <new.deb>
# into the same repository and upgrades with apt-get. Checks the version change, that the
# settings, rules, edit and drop-in survive, that the service was restarted and runs the new
# program, and dpkg --verify.
#
# TEST MACHINE ONLY: like tests/package-test.sh it purges adguardhome and deletes
# /var/lib/adguardhome and /etc/adguardhome; 127.0.0.1:53 and port 3000 must be free. Needs
# config.env (MAINTAINER, and REPO_KEY or none: publish --init then makes a key and records
# it there).
set -u
KIT=$(cd "$(dirname "$0")/.." && pwd)
OLD=$(readlink -f "$1"); NEW=$(readlink -f "$2")
[ -f "$OLD" ] && [ -f "$NEW" ] || { echo "usage: $0 <old.deb> <new.deb>" >&2; exit 2; }
OLDV=$(dpkg-deb -f "$OLD" Version); NEWV=$(dpkg-deb -f "$NEW" Version)
dpkg --compare-versions "$NEWV" gt "$OLDV" || { echo "$NEWV is not newer than $OLDV" >&2; exit 2; }
P=0 F=0
t() { local what=$1; shift; if "$@" >/dev/null 2>&1; then echo "PASS: $what"; P=$((P + 1)); else echo "FAIL: $what"; F=$((F + 1)); fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cp "$KIT/tests/adg.py" "$T/"; chmod 0755 "$T"
A() { python3 -I "$T/adg.py" "$@"; }
answers() { for _ in $(seq 30); do [ "$(A query 127.0.0.1 53 "$1" 2>/dev/null)" = "$2" ] && return 0; sleep 0.5; done; return 1; }
export -f A answers; export T
R=/srv/apt/adguardhome-upgrade-test
KR=/etc/apt/keyrings/adguardhome-upgrade-test.gpg
SRC=/etc/apt/sources.list.d/adguardhome-upgrade-test.sources
DEF=/etc/default/adguardhome
DROPIN=/etc/systemd/system/adguardhome.service.d/upgrade-test.conf
WEB=3001
wipe() {
  sudo systemctl stop adguardhome 2>/dev/null; sudo apt-get purge -y -qq adguardhome >/dev/null 2>&1 || true
  sudo rm -rf /var/lib/adguardhome /etc/adguardhome /etc/systemd/system/adguardhome.service.d "$R" "$SRC" "$KR"
  sudo systemctl daemon-reload
  sudo apt-get update -qq >/dev/null 2>&1 || true
}
wipe
echo "--- $OLDV from the repository"
t "publish $OLDV (--init: repository, key, client files)" "$KIT/publish-adguardhome-deb.sh" --init --repo "$R" --keyring "$KR" --url "file://$R" "$OLD"
t "client set up from the published adguardhome.sources" sudo cp "$R/adguardhome.sources" "$SRC"
t "apt update accepts the signed repository (no errors or warnings)" bash -c "! sudo apt-get update 2>&1 | grep -E '^(W|E|Err):' && apt-cache policy adguardhome | grep -q 'Candidate: $OLDV'"
t "apt install adguardhome gets $OLDV" bash -c "sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq adguardhome && [ \"\$(dpkg-query -W -f='\${Version}' adguardhome)\" = '$OLDV' ]"
t "setup through the wizard" bash -c "A wizard 3000 && A configure 3000 127.0.0.1 $WEB 127.0.0.1 53"
t "rules answer" bash -c "for _ in \$(seq 30); do A rules $WEB '||blocked.upgrade.test^' && break; sleep 1; done; answers blocked.upgrade.test 0.0.0.0"
sudo sed -i 's/^ADGUARDHOME_OPTS=.*/ADGUARDHOME_OPTS=--verbose/' $DEF
sudo install -d /etc/systemd/system/adguardhome.service.d
printf '[Service]\nEnvironment=UPGRADE_TEST=kept\n' | sudo tee $DROPIN >/dev/null
sudo systemctl daemon-reload; sudo systemctl restart adguardhome
t "edited settings in effect (--verbose)" bash -c "for _ in \$(seq 30); do tr '\0' ' ' < /proc/\$(systemctl show -P MainPID adguardhome)/cmdline 2>/dev/null | grep -q -- --verbose && exit 0; sleep 1; done; exit 1"
DEF_SUM=$(sha256sum $DEF | cut -d' ' -f1)
PID1=$(systemctl show -P MainPID adguardhome)

echo "--- upgrade to $NEWV"
t "publish $NEWV into the same repository" "$KIT/publish-adguardhome-deb.sh" --repo "$R" --keyring "$KR" "$NEW"
t "apt sees $NEWV as the candidate" bash -c "sudo apt-get update -qq && apt-cache policy adguardhome | grep -q 'Candidate: $NEWV'"
t "apt-get upgrade installs it" bash -c "sudo env DEBIAN_FRONTEND=noninteractive apt-get upgrade -y -qq && [ \"\$(dpkg-query -W -f='\${Version}' adguardhome)\" = '$NEWV' ]"
t "  the old version stays available for a rollback" bash -c "apt-cache madison adguardhome | grep -q ' $OLDV '"
t "  service restarted (new process)" bash -c "for _ in \$(seq 60); do systemctl is-active --quiet adguardhome && [ \"\$(systemctl show -P MainPID adguardhome)\" != '$PID1' ] && exit 0; sleep 1; done; exit 1"
want=$(dpkg-deb --fsys-tarfile "$NEW" | tar -xO ./usr/bin/adguardhome | sha256sum | cut -d' ' -f1)
t "  the running adguardhome is the new package's program" bash -c "[ \"\$(sudo sha256sum /proc/\$(systemctl show -P MainPID adguardhome)/exe | cut -d' ' -f1)\" = '$want' ]"
t "  /etc/default/adguardhome unchanged (administrator's edit kept)" bash -c "[ \"\$(sha256sum $DEF | cut -d' ' -f1)\" = '$DEF_SUM' ]"
t "  systemd drop-in kept and in effect" bash -c "systemctl show -P Environment adguardhome | grep -q UPGRADE_TEST=kept"
t "  settings kept: no setup wizard, new version, rules still answer" bash -c "for _ in \$(seq 30); do A get $WEB /control/status 2>/dev/null | grep -q '\"version\":\"v${NEWV%-*}\"' && break; sleep 1; done; ! ss -Hlnt | awk '{print \$4}' | grep -qE ':3000\$' && A get $WEB /control/status | grep -q '\"version\":\"v${NEWV%-*}\"' && answers blocked.upgrade.test 0.0.0.0"
t "  still enabled" systemctl is-enabled --quiet adguardhome
t "  dpkg --verify clean" bash -c "[ -z \"\$(dpkg --verify adguardhome)\" ]"
t "  no files of the old package left behind" bash -c "[ -z \"\$(comm -23 <(dpkg-deb -c '$OLD' | awk '{print \$6}' | sed 's#^\./#/#; s#/\$##' | sort) <(dpkg-deb -c '$NEW' | awk '{print \$6}' | sed 's#^\./#/#; s#/\$##' | sort) | while read -r f; do [ -e \"\$f\" ] && echo \"\$f\"; done)\" ]"

wipe
printf '\n%s passed, %s failed\n' "$P" "$F"; [ "$F" = 0 ]
