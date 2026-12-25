#!/bin/bash
# acceptance test of the proxy appliance, on a booted machine
set -euo pipefail

result=${TKL_TEST_RESULT:?}
work=$(mktemp -d /tmp/proxy-v19.XXXXXX)
fail() { echo "proxy: $*" >&2; exit 1; }
cred=/etc/dehydrated/lexicon_cloudflare.yml
[ ! -e /etc/turnkey-proxy/sites.json ] && [ ! -e $cred ] || fail "already in use: not tested"
cleanup() {
    for name in $(turnkey-proxy list | cut -d' ' -f1); do turnkey-proxy remove "$name" || true; done
    rm -f /etc/turnkey-proxy/sites.json $cred
    turnkey-proxy apply || true
    kill "$(cat "$work/pid")" 2>/dev/null || true
    rm -rf "$work"
}
trap cleanup EXIT

# as installed
systemctl --quiet is-active nginx.service || fail "nginx not running"
systemctl --quiet is-enabled nginx.service || fail "nginx not enabled"
! systemctl --quiet is-active ddclient.service || fail "ddclient running without sites"
[ -z "$(turnkey-proxy list)" ] || fail "sites in a new appliance"
turnkey-lexicon --lexicon-help | grep -q cloudflare || fail "lexicon"

# applications, and a stand-in for the Cloudflare API
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=other.example.net \
    -keyout "$work/k.pem" -out "$work/c.pem" 2>/dev/null
cat >"$work/servers.py" <<'PY'
import json, os, ssl, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
work = sys.argv[1]
records = [{"type": "CNAME", "name": "alias.example.com"}]
class App(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def reply(self, body, code=200):
        body = body.encode(); self.send_response(code)
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        if self.headers.get("Upgrade") == "websocket":
            self.send_response(101); self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade"); self.end_headers(); self.close_connection = True; return
        self.reply(json.dumps({"port": self.server.server_port, "path": self.path, **{k.lower(): v for k, v in self.headers.items()}}))
    def do_POST(self):
        n = int(self.headers["Content-Length"]); self.rfile.read(n); self.reply(f"got {n}")
    def log_message(self, *a): pass
class Api(App):
    def do_GET(self):
        if self.path == "/ip": return self.reply("203.0.113.7")
        if self.headers.get("Authorization") != "Bearer " + "t" * 40:
            return self.reply('{"errors": [{"message": "Invalid token"}]}', 403)
        if self.path.startswith("/zones?"): r = [{"name": "example.com", "id": "z1"}]
        else: r = [x for x in records if x["name"] == self.path.split("name=")[1]]
        self.reply(json.dumps({"result": r}))
    def do_POST(self):
        rec = json.loads(self.rfile.read(int(self.headers["Content-Length"]))); records.append(rec)
        json.dump(rec, open(work + "/record.json", "w")); self.reply(json.dumps({"result": rec}))
def serve(port, handler, tls=False):
    s = ThreadingHTTPServer(("127.0.0.1", port), handler)
    if tls:
        c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(work + "/c.pem", work + "/k.pem")
        s.socket = c.wrap_socket(s.socket, server_side=True)
    threading.Thread(target=s.serve_forever).start()
serve(18080, App); serve(18443, App, True); serve(18081, Api)
open(work + "/pid", "w").write(str(os.getpid()))
PY
python3 "$work/servers.py" "$work" & disown
for _ in {1..20}; do [ ! -s "$work/pid" ] || break; sleep .5; done
export TURNKEY_PROXY_API=http://127.0.0.1:18081 TURNKEY_PROXY_IP=http://127.0.0.1:18081/ip

web() { curl -ksS -m 20 --connect-to ::127.0.0.1: "$@"; }
code() { web -o /dev/null -w '%{http_code}' "$@" 2>/dev/null || true; }
refused() { ! turnkey-proxy "$@" >"$work/out" 2>&1 || fail "accepted: $*"; grep -q '^Error: ' "$work/out" || { cat "$work/out"; fail "unclear error: $*"; }; }

# a site
turnkey-proxy add App.example.com 127.0.0.1:18080
[ "$(code https://app.example.com/)" = 200 ] || fail "site not published"
[ "$(web -o /dev/null -w '%{http_code} %{redirect_url}' 'http://app.example.com/a?b=c')" = '301 https://app.example.com/a?b=c' ] || fail "HTTP is not redirected"
web -H 'X-Forwarded-For: 6.6.6.6' -H 'X-Real-IP: 6.6.6.6' 'https://app.example.com/a%20b?c=d%2Fe' >"$work/h.json"
python3 - "$work/h.json" <<'PY' || fail "headers for the application"
import json, sys
h = json.load(open(sys.argv[1]))
assert h["path"] == "/a%20b?c=d%2Fe" and h["host"] == "app.example.com", h
assert h["x-forwarded-for"] == h["x-real-ip"] == "127.0.0.1" and h["x-forwarded-proto"] == "https", h
PY
[ "$(code --http1.1 -m 3 -H 'Connection: Upgrade' -H 'Upgrade: websocket' https://app.example.com/ws)" = 101 ] || fail "WebSocket"
[ "$(code https://unknown.example.com/)" = 000 ] || fail "unknown name answered on HTTPS"
[ "$(code http://unknown.example.com/)" = 000 ] || fail "unknown name answered on HTTP"

# largest upload
turnkey-proxy set app.example.com --upload 1
head -c 2000000 /dev/zero >"$work/big"
[ "$(code --data-binary "@$work/big" https://app.example.com/)" = 413 ] || fail "upload limit"
turnkey-proxy set app.example.com --upload 3
[ "$(code --data-binary "@$work/big" https://app.example.com/)" = 200 ] || fail "upload"

# https application with a certificate that is not valid
turnkey-proxy add tls.example.com https://127.0.0.1:18443
[ "$(code https://tls.example.com/)" = 502 ] || fail "certificate of the application not checked"
turnkey-proxy set tls.example.com --no-verify
[ "$(code https://tls.example.com/)" = 200 ] || fail "check of the certificate not turned off"

# wrong values, and a target that nginx refuses: the sites keep working
refused add app.example.com http://127.0.0.1:1
refused add 'a.example.com;' http://127.0.0.1
refused add ../../x http://127.0.0.1
refused add b.example.com 'http://127.0.0.1/;return 200'
refused add b.example.com 'http://127.0.0.1:80;'
refused add b.example.com ftp://127.0.0.1
refused add b.example.com http://user@127.0.0.1
refused add b.example.com http://no-such-machine.invalid
refused add b.example.com ''
refused remove b.example.com
[ "$(code https://app.example.com/)" = 200 ] || fail "site lost after an error"
[ "$(turnkey-proxy list | wc -l)" = 2 ] || fail "wrong sites were saved"

# disable, enable
turnkey-proxy disable app.example.com
[ "$(code https://app.example.com/)" = 000 ] || fail "disabled site answers"
turnkey-proxy enable app.example.com
[ "$(code https://app.example.com/)" = 200 ] || fail "enabled site does not answer"

# token and dynamic DNS
refused set app.example.com --dns
token=$(printf 't%.0s' {1..40})
! turnkey-proxy token <<<"$(printf 'x%.0s' {1..40})" >"$work/out" 2>&1 || fail "wrong token accepted"
grep -q 'Invalid token' "$work/out" || fail "error of the wrong token"
[ "$(turnkey-proxy token <<<"$token")" = 'Domains: example.com' ] || fail "token"
[ "$(stat -c '%U %a' $cred)" = 'root 600' ] || fail "rights of the token"
turnkey-proxy set app.example.com --dns
grep -q 203.0.113.7 "$work/record.json" || fail "DNS record not created"
[ "$(stat -c '%U %a' /etc/ddclient.conf)" = 'root 600' ] || fail "rights of ddclient.conf"
systemctl --quiet is-active ddclient.service || fail "ddclient not running"
systemctl --quiet is-enabled ddclient.service || fail "ddclient not enabled"
ddclient -daemon=0 -noexec -noquiet -verbose -force -use=ip -ip=203.0.113.8 -cache="$work/cache" >"$work/dd" 2>&1 || true
grep -q 'app.example.com' "$work/dd" && ! grep -qiE 'invalid|unknown|unrecognized' "$work/dd" || { sed "s/$token/***/g" "$work/dd" | tail -20; fail "ddclient settings"; }
refused add other.example.org http://127.0.0.1:18080 --dns
refused add alias.example.com http://127.0.0.1:18080 --dns
turnkey-proxy set app.example.com --no-dns
! systemctl --quiet is-active ddclient.service || fail "ddclient still running"
[ ! -e /etc/ddclient.conf ] || fail "copy of the token left"

# menus of Confconsole, with a stand-in for the screens
cat >"$work/menu.py" <<'PY'
import sys
sys.path.insert(0, "/usr/lib/confconsole")
import plugin
class Console:
    def __init__(self): self.answers = []; self.seen = []
    def answer(self, kind, *text):
        self.seen.append((kind, text)); assert self.answers, (kind, text)
        k, value = self.answers.pop(0); assert k == kind, (k, kind, text); return value
    def menu(self, title, text, choices, **k):
        value = self.answer("menu", title, choices)
        assert value[1] == "" or value[1] in [c[0] for c in choices], (value, choices); return value
    def form(self, title, text, fields, **k): return self.answer("form", title, fields)
    def yesno(self, text, **k): return self.answer("yesno", text)
    def msgbox(self, title, text, **k): self.seen.append(("msgbox", (title, text)))
    def scrollbox(self, title, text): self.seen.append(("scrollbox", (title, text)))
con = Console(); root = "/usr/lib/confconsole/plugins.d"
pm = plugin.PluginManager(root, {"console": con, "eventManager": plugin.EventManager()})
pm.updateGlobals({"console": con})
d = pm.path_map[root + "/Reverse_proxy"]
assert len(d.selectable()) == 4
back = ("menu", ("cancel", ""))
def go(name, *answers):
    con.answers = list(answers); con.seen = []; r = pm.path_map[f"{root}/Reverse_proxy/{name}.py"].run()
    assert not con.answers, con.answers; return r
def seen(text): assert text in str(con.seen), (text, con.seen)
import turnkey_proxy as proxy
con.answers = [("menu", ("ok", "Sites"))]; assert d.run() == f"{root}/Reverse_proxy/sites.py"
# add: a wrong name, then a certificate that is not valid, accepted
go("sites", ("menu", ("ok", "Add")), ("form", ("ok", ["x", "http://127.0.0.1", "64"])),
   ("form", ("ok", ["menu.example.com", "https://127.0.0.1:18443", "10"])), ("yesno", "cancel"),
   ("form", ("ok", ["menu.example.com", "https://127.0.0.1:18443", "10"])), ("yesno", "ok"), ("yesno", "cancel"), back)
seen("Enter a full name"); seen("HTTP 200")
s = proxy.load()["menu.example.com"]; assert not s["verify"] and s["upload"] == 10 and s["dns"] is None, s
M = ("menu", ("ok", "menu.example.com"))
go("sites", M, ("menu", ("ok", "Edit")), ("form", ("ok", ["http://127.0.0.1:18080", "20"])), ("menu", ("ok", "Disable")), ("menu", ("ok", "Check")), back, back)
seen("disabled"); s = proxy.load()["menu.example.com"]; assert s["target"].endswith(":18080") and not s["enabled"], s
go("sites", M, ("menu", ("ok", "Enable")), ("menu", ("ok", "Dynamic DNS")), back, back)
assert proxy.load()["menu.example.com"]["dns"] == "example.com"
go("status"); seen("HTTP 200"); seen("menu.example.com")
assert go("certificate", ("yesno", "ok")) == f"{root}/Lets_Encrypt/get_certificate.py"; seen("self-signed")
assert f"{root}/Lets_Encrypt/get_certificate.py" in pm.path_map
go("sites", M, ("menu", ("ok", "Remove")), ("yesno", "ok"), back)
assert "menu.example.com" not in proxy.load()
# token
cfg = pm.path_map[root + "/Lets_Encrypt/dns_config.py"].module
cfg.edit_config = lambda c, p, text: ['auth_token: "%s"' % ("t" * 40)]
go("cloudflare"); seen("example.com")
print("menus ok")
PY
python3 "$work/menu.py" || fail "menus of Confconsole"

# restart
systemctl restart nginx.service
[ "$(code https://app.example.com/)" = 200 ] || fail "site lost at restart"
turnkey-proxy remove app.example.com
[ "$(code https://app.example.com/)" = 000 ] || fail "removed site answers"

cat >"$result" <<EOF
package_source=Debian
installed_version=$(nginx -v 2>&1 | cut -d/ -f2)
runtime_checks=redirections, headers, WebSocket, unknown names, upload limit, certificates of the applications, refused values, disable and enable, token, dynamic DNS with a stand-in for Cloudflare, menus of Confconsole
EOF
