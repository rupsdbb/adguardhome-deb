# SPDX-License-Identifier: GPL-3.0-or-later
# Small client for the tests: AdGuard Home's HTTP API and a plain DNS query.
#   adg.py wizard PORT                                     wait until the setup wizard answers
#   adg.py configure PORT WEB_IP WEB_PORT DNS_IP DNS_PORT   finish the setup (user admin)
#   adg.py get PORT PATH | post PORT PATH JSON             authenticated API call; prints the reply
#   adg.py rules PORT RULE...                              set the custom filtering rules
#   adg.py query IP PORT NAME                              A record of NAME, or NONE
import base64, json, socket, struct, sys, time, urllib.request

PASSWORD = "package-test-password"
AUTH = "Basic " + base64.b64encode(f"admin:{PASSWORD}".encode()).decode()

def call(port, path, body=None, auth=True):
    req = urllib.request.Request(f"http://127.0.0.1:{port}" + path, method="POST" if body is not None else "GET",
                                 data=None if body is None else json.dumps(body).encode())
    req.add_header("Content-Type", "application/json")
    if auth:
        req.add_header("Authorization", AUTH)
    with urllib.request.urlopen(req, timeout=10) as r:
        return r.read().decode()

def query(ip, port, name):
    q = struct.pack(">HHHHHH", 0x4242, 0x0100, 1, 0, 0, 0)
    q += b"".join(bytes([len(p)]) + p.encode() for p in name.split(".")) + b"\0" + struct.pack(">HH", 1, 1)
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(5)
    s.sendto(q, (ip, int(port))); r = s.recv(512)
    return socket.inet_ntoa(r[-4:]) if struct.unpack(">H", r[6:8])[0] else "NONE"

cmd, a = sys.argv[1], sys.argv[2:]
if cmd == "wizard":
    for _ in range(60):
        try:
            call(a[0], "/control/install/get_addresses", auth=False); sys.exit(0)
        except Exception:
            time.sleep(0.5)
    sys.exit("the setup wizard did not answer")
elif cmd == "configure":
    call(a[0], "/control/install/configure", {"web": {"ip": a[1], "port": int(a[2])},
         "dns": {"ip": a[3], "port": int(a[4])}, "username": "admin", "password": PASSWORD}, auth=False)
elif cmd == "get":
    print(call(a[0], a[1]))
elif cmd == "post":
    print(call(a[0], a[1], json.loads(a[2])))
elif cmd == "rules":
    call(a[0], "/control/filtering/set_rules", {"rules": a[1:]})
elif cmd == "query":
    print(query(*a))
else:
    sys.exit(f"unknown command {cmd}")
