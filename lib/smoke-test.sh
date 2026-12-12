#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Smoke test of the staged adguardhome package, before it is built:
#   smoke-test.sh <staging-root> <expected version, e.g. 1.0.2>
# The program is a static executable that reports the expected version. Started as the
# package's unit starts it (--no-check-update, a working directory of its own) in a network
# namespace with only loopback, it serves the setup wizard; the wizard's API completes the
# setup (web UI and DNS on 127.0.0.1, an administrator); a blocking rule added through the
# authenticated API then answers a DNS query with 0.0.0.0, the settings file has been
# written, and the program stops cleanly on SIGTERM.
set -euo pipefail
ST=$1; WANT=$2
fail() { echo "SMOKE FAIL: $*" >&2; exit 1; }
B=$ST/usr/bin/adguardhome
[ -x "$B" ] || fail "no executable usr/bin/adguardhome"
file -b "$B" | grep -q 'statically linked' || fail "adguardhome is not a static executable: $(file -b "$B")"
"$B" --version 2>&1 | grep -qx "AdGuard Home, version v$WANT" || fail "--version does not report v$WANT: $("$B" --version 2>&1)"
echo "version: $("$B" --version 2>&1)"

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -m 0700 "$T/w"
cat > "$T/check.py" <<'EOS'
import base64, json, socket, struct, sys, time, urllib.request
WANT, WORK = sys.argv[1], sys.argv[2]
AUTH = "Basic " + base64.b64encode(b"admin:smoke-test-password").decode()
PORT = 3000   # the wizard's; the configured web UI moves to 3001 (the wizard refuses its own port)
def call(path, body=None, auth=False, timeout=5):
    req = urllib.request.Request(f"http://127.0.0.1:{PORT}" + path, method="POST" if body is not None else "GET",
                                 data=None if body is None else json.dumps(body).encode())
    req.add_header("Content-Type", "application/json")
    if auth:
        req.add_header("Authorization", AUTH)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        data = r.read()
        return json.loads(data) if data.strip().startswith((b"{", b"[")) else data
def wait(path, auth=False):
    for _ in range(60):
        try:
            return call(path, auth=auth)
        except Exception as e:
            err = e; time.sleep(0.5)
    sys.exit(f"{path} did not answer: {err}")
def query(name, port=5353):
    q = struct.pack(">HHHHHH", 0x1234, 0x0100, 1, 0, 0, 0)
    q += b"".join(bytes([len(p)]) + p.encode() for p in name.split(".")) + b"\0" + struct.pack(">HH", 1, 1)
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(5)
    s.sendto(q, ("127.0.0.1", port)); r = s.recv(512)
    an = struct.unpack(">H", r[6:8])[0]
    if not an:
        return None
    return socket.inet_ntoa(r[-4:])
wait("/control/install/get_addresses")
print("setup wizard: answers")
call("/control/install/configure", {"web": {"ip": "127.0.0.1", "port": 3001},
     "dns": {"ip": "127.0.0.1", "port": 5353}, "username": "admin", "password": "smoke-test-password"})
PORT = 3001
st = wait("/control/status", auth=True)
if st.get("version") != "v" + WANT:
    sys.exit(f"status reports version {st.get('version')}, not v{WANT}")
print("configured: web 127.0.0.1:3001, DNS 127.0.0.1:5353, status OK")
call("/control/filtering/set_rules", {"rules": ["||blocked.smoke.test^"]}, auth=True)
for _ in range(20):
    try:
        a = query("blocked.smoke.test")
        break
    except OSError:
        time.sleep(0.5)
else:
    sys.exit("no DNS answer on 127.0.0.1:5353")
if a != "0.0.0.0":
    sys.exit(f"blocked.smoke.test answered {a}, not 0.0.0.0")
print("DNS: blocked.smoke.test -> 0.0.0.0")
EOS
cat > "$T/run.sh" <<'EOS'
set -eu
ip link set lo up 2>/dev/null || true
B=$1 T=$2 WANT=$3
"$B" --no-check-update -w "$T/w" >"$T/log" 2>&1 & pid=$!
trap 'kill $pid 2>/dev/null || true' EXIT
python3 -I "$T/check.py" "$WANT" "$T/w"
[ -s "$T/w/AdGuardHome.yaml" ] || { echo "no AdGuardHome.yaml written"; exit 1; }
grep -q 'blocked.smoke.test' "$T/w/AdGuardHome.yaml" || { echo "the rule was not saved"; exit 1; }
kill -TERM $pid
for _ in $(seq 30); do kill -0 $pid 2>/dev/null || { wait $pid && rc=0 || rc=$?; trap - EXIT; echo "stopped (exit $rc)"; exit 0; }; sleep 1; done
echo "adguardhome did not stop on SIGTERM"; exit 1
EOS
rc=0
out=$(cd "$T" && HOME=$T timeout 180 unshare -rn bash "$T/run.sh" "$B" "$T" "$WANT" 2>&1) || rc=$?
if [ "$rc" != 0 ]; then
  echo "output:" >&2; sed 's/^/  | /' <<<"$out" >&2; tail -n 20 "$T/log" 2>/dev/null | sed 's/^/  log| /' >&2
  fail "run failed (exit $rc)"
fi
sed 's/^/  /' <<<"$out"
echo "smoke test OK: static program, setup wizard, configured through the API, blocking rule answered over DNS, settings saved, clean stop"
