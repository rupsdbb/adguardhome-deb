#!/bin/bash
# shellcheck disable=SC2024  # the logs of sudo commands are meant to be files of the user running the test
# SPDX-License-Identifier: GPL-3.0-or-later
# Lifecycle test of the installed adguardhome package: maintainer scripts, the service, its
# capabilities and sandbox, the setup wizard, DNS on port 53, updates through apt only, a
# working directory elsewhere, reinstall, the nginx site and setup-tls, removal and purge.
#
#   tests/package-test.sh <adguardhome_*.deb for this machine>
#
# TEST MACHINE ONLY: it installs, reinstalls, removes and purges the package and deletes
# /var/lib/adguardhome, /srv/adguardhome-test and /etc/adguardhome at the start and the end.
# The DNS server is set up on 127.0.0.1:53 (which must be free) and the web interface on
# 127.0.0.1:3001; the nginx site uses 127.0.0.1:8443/8080. Needs: sudo without a password,
# curl, python3, openssl, ss, nginx.
set -u
KIT=$(cd "$(dirname "$0")/.." && pwd)
DEB=$(readlink -f "${1:?usage: $0 <adguardhome_*.deb>}")
P=0 F=0 FAILS=()
pass() { echo "PASS: $*"; P=$((P + 1)); }
fail() { echo "FAIL: $*"; F=$((F + 1)); FAILS+=("$*"); }
t() { local what=$1; shift; if "$@" >/dev/null 2>&1; then pass "$what"; else fail "$what"; fi; }
section() { printf '\n########## %s\n' "$*"; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cp "$KIT/tests/adg.py" "$T/"; chmod 0755 "$T"; chmod 0644 "$T/adg.py"
A() { python3 -I "$T/adg.py" "$@"; }
export -f A; export T
WEB=3001
q() { A query 127.0.0.1 53 "$1" 2>/dev/null; }
# answers NAME WANT: the DNS server gives WANT for NAME within 15 s
answers() { for _ in $(seq 30); do [ "$(q "$1")" = "$2" ] && return 0; sleep 0.5; done; return 1; }
export -f q answers
up() { for _ in $(seq 30); do A get $WEB /control/status >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
pid() { systemctl show -P MainPID adguardhome; }
wipe() {
  sudo systemctl stop adguardhome 2>/dev/null; sudo apt-get purge -y adguardhome >/dev/null 2>&1
  sudo rm -rf /var/lib/adguardhome /srv/adguardhome-test /etc/systemd/system/adguardhome.service.d \
    /etc/adguardhome /etc/default/adguardhome /root/adg-test-ca
  sudo systemctl daemon-reload
}
v=$(dpkg-deb -f "$DEB" Version); v=${v%-*}

section "0. Test machine"
t "127.0.0.1:53 is free (the DNS test needs it)" bash -c "! ss -Hlnu | awk '{print \$4}' | grep -qE '^(127\.0\.0\.1|0\.0\.0\.0|\*|\[::\]):53\$'"
t "port 3000 is free (the setup wizard needs it)" bash -c "! ss -Hlnt | awk '{print \$4}' | grep -qE ':3000\$'"
wipe
t "no renewal timer enabled before the test" bash -c "! test -L /etc/systemd/system/timers.target.wants/adguardhome-tls-renew.timer"

section "1. Fresh install"
T_START=$(date '+%F %T'); sleep 1   # (journal checks look only at this run)
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "$DEB" > "$T/install.log" 2>&1; rc=$?
t "apt installs the package" [ "$rc" = 0 ]
t "  and says where to finish the setup" grep -q 'finish the setup in a browser: http://<this machine>:3000/' "$T/install.log"
t "user adguardhome exists (system user, no shell)" bash -c "getent passwd adguardhome | grep -q ':/var/lib/adguardhome:/usr/sbin/nologin\$'"
t "/etc/default/adguardhome written 0644, not a conffile" bash -c "[ \"\$(stat -c '%a %U' /etc/default/adguardhome)\" = '644 root' ] && cmp -s /etc/default/adguardhome /usr/share/adguardhome/adguardhome.default && ! dpkg-query -W -f='\${Conffiles}' adguardhome | grep -q ."
t "/etc/adguardhome is root-only 0750, with nginx.env" bash -c "[ \"\$(sudo stat -c '%a %U:%G' /etc/adguardhome)\" = '750 root:root' ] && sudo test -f /etc/adguardhome/nginx.env"
t "working directory /var/lib/adguardhome 0700 adguardhome" bash -c "[ \"\$(sudo stat -c '%a %U' /var/lib/adguardhome)\" = '700 adguardhome' ]"
t "service enabled" systemctl is-enabled --quiet adguardhome
t "service active" bash -c "for _ in \$(seq 30); do systemctl is-active --quiet adguardhome && exit 0; sleep 1; done; exit 1"
t "setup wizard answers on port 3000" A wizard 3000
t "  on every address (upstream's default)" bash -c "ss -Hlnt | awk '{print \$4}' | grep -qE '^(0\.0\.0\.0|\*|\[::\]):3000\$'"
t "runs as adguardhome, not root" bash -c "[ \"\$(ps -o user= -p \$(systemctl show -P MainPID adguardhome))\" = adguardhome ]"
t "with --no-check-update and the working directory" bash -c "tr '\0' ' ' < /proc/\$(systemctl show -P MainPID adguardhome)/cmdline | grep -q -- '--no-check-update --work-dir /var/lib/adguardhome'"
t "capabilities: only NET_BIND_SERVICE and NET_RAW" bash -c "[ \"\$(systemctl show -P CapabilityBoundingSet adguardhome)\" = 'cap_net_bind_service cap_net_raw' ]"
t "sandbox: ProtectSystem=strict, NoNewPrivileges" bash -c "[ \"\$(systemctl show -P ProtectSystem adguardhome)\" = strict ] && [ \"\$(systemctl show -P NoNewPrivileges adguardhome)\" = yes ]"
t "manual pages installed" bash -c "[ -f /usr/share/man/man1/AdGuardHome.1.gz ] && [ -f /usr/share/man/man8/adguardhome-nginx.8.gz ]"
t "upstream changelog installed" test -f /usr/share/doc/adguardhome/changelog.gz
t "AdGuardHome --version reports $v" bash -c "AdGuardHome --version | grep -qx 'AdGuard Home, version v$v'"
t "dpkg --verify clean" bash -c "[ -z \"\$(dpkg --verify adguardhome)\" ]"

section "2. Setup through the wizard, DNS on port 53"
A configure 3000 127.0.0.1 $WEB 127.0.0.1 53 > "$T/configure.log" 2>&1; rc=$?
t "the wizard accepts web 127.0.0.1:$WEB, DNS 127.0.0.1:53" [ "$rc" = 0 ]
t "web interface answers with authentication" up
t "status reports version v$v" bash -c "A get $WEB /control/status | grep -q '\"version\":\"v$v\"'"
t "AdGuardHome.yaml written by the service (0600 adguardhome)" bash -c "[ \"\$(sudo stat -c '%a %U' /var/lib/adguardhome/AdGuardHome.yaml)\" = '600 adguardhome' ]"
t "the wizard is gone from port 3000" bash -c "! ss -Hlnt | awk '{print \$4}' | grep -qE ':3000\$'"
A rules $WEB '||blocked.package.test^' '127.0.0.9 local.package.test' >/dev/null 2>&1
t "DNS on 127.0.0.1:53 (as non-root, through the capability)" answers local.package.test 127.0.0.9
t "a blocking rule answers 0.0.0.0" answers blocked.package.test 0.0.0.0
t "the ARP table is readable (clients named from it): no arpdb error" bash -c "! sudo journalctl -u adguardhome --since '$T_START' --no-pager | grep -q 'arpdb failed'"
t "no update check: the version API says updates are disabled" bash -c "A post $WEB /control/version.json '{\"recheck_now\": true}' | grep -q '\"disabled\":true'"
sudo systemctl stop adguardhome
sudo sed -i "s/^  - '||blocked.package.test^'\$/&\n  - '||edited.package.test^'/" /var/lib/adguardhome/AdGuardHome.yaml
sudo systemctl start adguardhome
t "a hand edit of AdGuardHome.yaml made while stopped is in effect after start" answers edited.package.test 0.0.0.0

section "3. Reinstall and upgrade path"
p1=$(pid)
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --reinstall "$DEB" > "$T/reinstall.log" 2>&1; rc=$?
t "reinstall" [ "$rc" = 0 ]
t "  restarts the enabled service" bash -c "for _ in \$(seq 30); do systemctl is-active --quiet adguardhome && [ \"\$(systemctl show -P MainPID adguardhome)\" != '$p1' ] && exit 0; sleep 1; done; exit 1"
t "  keeps the settings (rules still answer)" answers blocked.package.test 0.0.0.0
t "  no setup message once set up" bash -c "! grep -q 'finish the setup' '$T/reinstall.log'"
sudo systemctl disable --now adguardhome >/dev/null 2>&1
sudo dpkg -i "$DEB" >/dev/null 2>&1
t "reinstall while disabled leaves it stopped and disabled" bash -c "! systemctl is-active --quiet adguardhome && ! systemctl is-enabled --quiet adguardhome"
sudo systemctl enable --now adguardhome >/dev/null 2>&1; up >/dev/null

section "4. Working directory elsewhere"
sudo systemctl stop adguardhome
sudo install -d -o adguardhome -g adguardhome -m 0700 /srv/adguardhome-test
sudo sh -c 'cp -a /var/lib/adguardhome/. /srv/adguardhome-test/'
sudo sed -i 's|^ADGUARDHOME_WORKDIR=.*|ADGUARDHOME_WORKDIR=/srv/adguardhome-test|' /etc/default/adguardhome
since=$(date '+%F %T'); sudo systemctl start adguardhome
t "without the drop-in it fails: the sandbox keeps the directory read-only" bash -c "for _ in \$(seq 20); do sudo journalctl -u adguardhome --since '$since' --no-pager | grep -q 'srv/adguardhome-test.*read-only file system' && exit 0; sleep 1; done; exit 1"
sudo systemctl stop adguardhome
sudo install -d /etc/systemd/system/adguardhome.service.d
printf '[Unit]\nRequiresMountsFor=/srv/adguardhome-test\n[Service]\nReadWritePaths=/srv/adguardhome-test\n' \
  | sudo tee /etc/systemd/system/adguardhome.service.d/workdir.conf >/dev/null
sudo systemctl daemon-reload; sudo systemctl reset-failed adguardhome 2>/dev/null; sudo systemctl restart adguardhome
t "with the drop-in it runs from the other directory" bash -c "for _ in \$(seq 30); do tr '\0' ' ' < /proc/\$(systemctl show -P MainPID adguardhome)/cmdline 2>/dev/null | grep -q -- '--work-dir /srv/adguardhome-test' && break; sleep 1; done; answers blocked.package.test 0.0.0.0"
A rules $WEB '||blocked.package.test^' '127.0.0.9 local.package.test' '||moved.package.test^' >/dev/null 2>&1
t "  and saves its settings there" bash -c "sleep 1; sudo grep -q moved.package.test /srv/adguardhome-test/AdGuardHome.yaml && ! sudo grep -q moved.package.test /var/lib/adguardhome/AdGuardHome.yaml"
sudo systemctl stop adguardhome
sudo sed -i 's|^ADGUARDHOME_WORKDIR=.*|ADGUARDHOME_WORKDIR=/var/lib/adguardhome|' /etc/default/adguardhome
sudo rm -rf /etc/systemd/system/adguardhome.service.d /srv/adguardhome-test
sudo systemctl daemon-reload; sudo systemctl start adguardhome; up >/dev/null

section "5. nginx site"
NG=/etc/adguardhome/nginx.env
t "site not enabled after installation" bash -c "! test -e /etc/nginx/sites-enabled/adguardhome"
t "enable refuses without SERVER_NAME" bash -c "! sudo adguardhome-nginx enable 2>&1 | grep -q enabled; ! test -e /etc/nginx/sites-available/adguardhome"
sudo sed -i -e 's/^SERVER_NAME=.*/SERVER_NAME=adg.test/' -e 's/^LISTEN_HTTPS=.*/LISTEN_HTTPS=127.0.0.1:8443/' \
    -e 's/^LISTEN_HTTP=.*/LISTEN_HTTP=127.0.0.1:8080/' $NG
t "enable refuses without a certificate" bash -c "! sudo adguardhome-nginx enable && ! test -e /etc/nginx/sites-enabled/adguardhome"
sudo install -d -m 0750 /etc/adguardhome/tls
sudo openssl req -x509 -newkey rsa:2048 -nodes -days 90 -subj /CN=other.test -addext subjectAltName=DNS:other.test \
    -keyout /etc/adguardhome/tls/privkey.pem -out /etc/adguardhome/tls/fullchain.pem >/dev/null 2>&1
t "enable refuses a certificate for another name" bash -c "! sudo adguardhome-nginx enable && ! test -e /etc/nginx/sites-enabled/adguardhome"
sudo openssl req -x509 -newkey rsa:2048 -nodes -days 90 -subj /CN=adg.test -addext subjectAltName=DNS:adg.test \
    -keyout /etc/adguardhome/tls/privkey.pem -out /etc/adguardhome/tls/fullchain.pem >/dev/null 2>&1
sudo adguardhome-nginx enable > "$T/enable.log" 2>&1; rc=$?
t "enable with a matching certificate" [ "$rc" = 0 ]
t "  forwards to the http address from AdGuardHome.yaml (127.0.0.1:$WEB)" grep -q "proxy_pass http://127.0.0.1:$WEB;" /etc/nginx/sites-available/adguardhome
c=(curl -fsS -k -m 5 -u admin:package-test-password --resolve adg.test:8443:127.0.0.1)
t "HTTPS through nginx reaches the API (version v$v)" bash -c "${c[*]} https://adg.test:8443/control/status | grep -q '\"version\":\"v$v\"'"
t "HTTPS serves the login page" bash -c "curl -fsS -k -m 5 --resolve adg.test:8443:127.0.0.1 https://adg.test:8443/login.html | grep -qi '<html'"
t "HSTS header sent" bash -c "curl -sS -k -D - -o /dev/null --resolve adg.test:8443:127.0.0.1 https://adg.test:8443/login.html | grep -qi '^strict-transport-security: max-age=31536000'"
t "HTTP redirects to HTTPS on its port (8443)" bash -c "curl -sS -o /dev/null -w '%{http_code} %{redirect_url}' --resolve adg.test:8080:127.0.0.1 http://adg.test:8080/x | grep -qx '301 https://adg.test:8443/x'"
sudo sed -i 's/^HSTS_MAX_AGE=.*/HSTS_MAX_AGE=bad/' $NG
cp_site=$(cat /etc/nginx/sites-available/adguardhome)
t "invalid settings refused, site unchanged" bash -c "! sudo adguardhome-nginx enable && [ \"\$(cat /etc/nginx/sites-available/adguardhome)\" = \"\$0\" ]" "$cp_site"
sudo sed -i 's/^HSTS_MAX_AGE=.*/HSTS_MAX_AGE=31536000/' $NG
sudo apt-get install -y --reinstall "$DEB" >/dev/null 2>&1
t "reinstall keeps the site enabled and working" bash -c "for _ in \$(seq 20); do ${c[*]} https://adg.test:8443/control/status >/dev/null 2>&1 && exit 0; sleep 1; done; exit 1"
t "status reports enabled" bash -c "sudo adguardhome-nginx status | grep -q '^enabled'"
t "as another user: says to run as root" bash -c "sudo -u nobody /usr/sbin/adguardhome-nginx status 2>&1 | grep -q 'run as root: sudo adguardhome-nginx status'"
sudo adguardhome-nginx disable >/dev/null 2>&1
t "disable removes the link and the site stops answering" bash -c "! test -e /etc/nginx/sites-enabled/adguardhome && for i in \$(seq 10); do curl -fsS -k -m 3 --resolve adg.test:8443:127.0.0.1 https://adg.test:8443/login.html >/dev/null 2>&1 || exit 0; sleep 1; done; exit 1"
sudo adguardhome-nginx enable >/dev/null 2>&1
sudo mv /etc/nginx/sites-available/adguardhome "$T/ours"; echo "# someone else's" | sudo tee /etc/nginx/sites-available/adguardhome >/dev/null
t "enable refuses to overwrite a foreign site file" bash -c "! sudo adguardhome-nginx enable && grep -qx \"# someone else's\" /etc/nginx/sites-available/adguardhome"
sudo mv -f "$T/ours" /etc/nginx/sites-available/adguardhome
sudo adguardhome-nginx disable >/dev/null 2>&1
sudo rm -rf /etc/adguardhome/tls   # test certificate (purge leaves files it did not create)

section "6. setup-tls from your own CA, renewal"
CA=/root/adg-test-ca
sudo install -d -m 0700 $CA
sudo openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj /CN=adg-test-ca \
    -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign \
    -keyout $CA/rootCA-key.pem -out $CA/rootCA.pem >/dev/null 2>&1
sudo openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj /CN=not-a-ca \
    -addext basicConstraints=critical,CA:FALSE -keyout $CA/leaf-key.pem -out $CA/leaf.pem >/dev/null 2>&1
sudo cat $CA/rootCA.pem > "$T/ca.pem"
serial() { sudo openssl x509 -in /etc/adguardhome/tls/fullchain.pem -noout -serial; }
cc=(curl -fsS -m 5 --cacert "$T/ca.pem" --resolve adg.guard.test:8443:127.0.0.1)
t "refuses a certificate that is not a CA" bash -c "! sudo adguardhome-nginx setup-tls --name adg.guard.test --ca $CA/leaf.pem --ca-key $CA/leaf-key.pem; ! sudo test -e /etc/adguardhome/tls/fullchain.pem"
sudo adguardhome-nginx setup-tls --name adg.guard.test --ca $CA/rootCA.pem --ca-key $CA/rootCA-key.pem > "$T/st.log" 2>&1; rc=$?
t "setup-tls issues and enables (SERVER_NAME becomes the name)" bash -c "[ $rc = 0 ] && sudo grep -qx 'SERVER_NAME=adg.guard.test' $NG"
t "a client trusting only the CA connects (no -k)" "${cc[@]}" https://adg.guard.test:8443/login.html
t "key and renewal settings root-only" bash -c "[ \"\$(sudo stat -c %a /etc/adguardhome/tls/privkey.pem /etc/adguardhome/tls/renew.env | sort -u)\" = 600 ]"
t "renewal timer stays off by default" bash -c "! systemctl is-enabled adguardhome-tls-renew.timer"
s0=$(serial)
t "renew when not due: unchanged" bash -c "sudo adguardhome-nginx renew && [ \"\$(sudo openssl x509 -in /etc/adguardhome/tls/fullchain.pem -noout -serial)\" = '$s0' ]"
sudo adguardhome-nginx setup-tls --name adg.guard.test --ca $CA/rootCA.pem --ca-key $CA/rootCA-key.pem --timer > "$T/st.log" 2>&1; rc=$?
t "setup-tls --timer enables the renewal timer" bash -c "[ $rc = 0 ] && systemctl is-enabled adguardhome-tls-renew.timer && systemctl is-active adguardhome-tls-renew.timer"
s1=$(serial)
sudo sed -i 's/^RENEW_BEFORE=.*/RENEW_BEFORE=400/' /etc/adguardhome/tls/renew.env
sudo systemctl start adguardhome-tls-renew.service; rc=$?
t "renewal service (sandboxed) reissues when due" bash -c "[ $rc = 0 ] && [ \"\$(sudo openssl x509 -in /etc/adguardhome/tls/fullchain.pem -noout -serial)\" != '$s1' ]"
t "the renewed certificate is served and trusted" bash -c "sleep 2; ${cc[*]} https://adg.guard.test:8443/login.html"
sudo sed -i 's/^RENEW_BEFORE=.*/RENEW_BEFORE=30/' /etc/adguardhome/tls/renew.env

section "7. Remove and purge"
sudo apt-get remove -y adguardhome >/dev/null 2>&1
t "remove stops the service" bash -c "! systemctl is-active --quiet adguardhome"
t "remove keeps the settings and the data" bash -c "sudo test -f /etc/default/adguardhome && sudo test -f /var/lib/adguardhome/AdGuardHome.yaml"
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "$DEB" >/dev/null 2>&1
t "reinstall after remove starts the (still enabled) service with its settings" answers blocked.package.test 0.0.0.0
sudo apt-get purge -y adguardhome > "$T/purge.log" 2>&1
t "purge removes /etc/default/adguardhome and /etc/adguardhome" bash -c "! test -e /etc/default/adguardhome && ! sudo test -e /etc/adguardhome"
t "purge keeps the working directory and says so" bash -c "sudo test -f /var/lib/adguardhome/AdGuardHome.yaml && grep -q 'was kept' '$T/purge.log'"
t "purge keeps the adguardhome user" getent passwd adguardhome
t "no unit state left behind" bash -c "! systemctl list-unit-files adguardhome.service | grep -q masked"
t "purge leaves no renewal timer enabled" bash -c "! test -L /etc/systemd/system/timers.target.wants/adguardhome-tls-renew.timer"
t "purge removes the nginx site and its link" bash -c "! test -e /etc/nginx/sites-available/adguardhome && ! test -L /etc/nginx/sites-enabled/adguardhome"
t "nginx still valid after the purge" sudo nginx -t
wipe

printf '\n########## %s passed, %s failed\n' "$P" "$F"
for f in "${FAILS[@]}"; do echo "  FAILED: $f"; done
[ "$F" = 0 ]
