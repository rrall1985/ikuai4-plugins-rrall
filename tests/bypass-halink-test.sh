#!/bin/bash
# Local mock tests for bypass_sync + halink. No router / HA needed:
# a python mock serves rule lists + a stateful iKuai Action API, and a
# python mock MQTT broker captures Discovery/state publishes.
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "ok - $1"; }
bad()  { FAIL=$((FAIL+1)); echo "FAIL - $1"; }
check(){ if eval "$2"; then ok "$1"; else bad "$1"; fi; }
cleanup() { kill $MOCK_PID $MQTT_PID 2>/dev/null; rm -rf "$TMP"; }
trap cleanup EXIT

# ---------- mock iKuai + rule lists ----------
cat > "$TMP/mock.py" <<'PY'
import base64, hashlib, json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
state = {"custom_isp": [
            {"id": 1, "name": "old-cn", "ipgroup": "1.1.1.0/24", "comment": "rrall_bypass_cn_1"},
            {"id": 2, "name": "manual", "ipgroup": "2.2.2.0/24", "comment": "user-made"}],
         "stream_domain": [
            {"id": 5, "interface": "wan1", "src_addr": "", "domain": "old.example.com",
             "comment": "rrall_bypass_direct_1"}]}
next_id = [100]
calls = open(sys.argv[2], "a", buffering=1)
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send_json(self, obj):
        b = json.dumps(obj).encode()
        self.send_response(200); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        calls.write("GET " + self.path + "\n")
        if self.path == "/cn.txt":
            lines = ["# comment"] + [f"10.{i}.0.0/24" for i in range(120)] + \
                    ["10.0.0.0/24", "999.1.1.0/24", "not-an-ip", "1.2.3.4/33", ""]
            b = ("\n".join(lines) + "\n").encode()
        elif self.path == "/domains.txt":
            b = b"Example.COM\n||ads.example.net^\n0.0.0.0 tracker.example.org\nbad_domain\nexample.com\n"
        else:
            self.send_response(404); self.end_headers(); return
        self.send_response(200); self.send_header("Content-Length", str(len(b)))
        self.end_headers(); self.wfile.write(b)
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        body = json.loads(self.rfile.read(n) or b"{}")
        calls.write("POST " + self.path + " " + json.dumps(body)[:120] + "\n")
        if self.path == "/Action/login":
            good = (body.get("username") == "admin" and
                    body.get("passwd") == hashlib.md5(b"secret123").hexdigest() and
                    body.get("pass") == base64.b64encode(b"salt_11secret123").decode())
            self.send_json({"Result": 10000 if good else 10001, "ErrMsg": "ok" if good else "bad"})
            return
        fn, act, param = body.get("func_name"), body.get("action"), body.get("param", {})
        if act == "show":
            data = state.get(fn, [])
            self.send_json({"Result": 30000, "ErrMsg": "ok",
                            "Data": {"total": len(data), "data": data}})
        elif act == "del":
            state[fn] = [r for r in state[fn] if str(r["id"]) != str(param.get("id"))]
            self.send_json({"Result": 30000, "ErrMsg": "ok"})
        elif act == "add":
            next_id[0] += 1
            rec = dict(param); rec["id"] = next_id[0]
            state[fn].append(rec)
            self.send_json({"Result": 30000, "ErrMsg": "ok"})
        elif act == "dump":
            self.send_json({"Result": 30000, "Data": state})
        else:
            self.send_json({"Result": 30001, "ErrMsg": "unknown"})
HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY
: > "$TMP/calls.log"
python3 "$TMP/mock.py" 18099 "$TMP/calls.log" & MOCK_PID=$!
sleep 1

export CONFIG_DIR="$TMP/bypass-config" LOG_DIR="$TMP/bypass-log" PLUGIN_DIR="$REPO/plugins/bypass_sync"
mkdir -p "$CONFIG_DIR" "$LOG_DIR"
cat > "$CONFIG_DIR/list.txt" <<EOF
MODE=dryrun
BASE_URL=http://127.0.0.1:18099
USERNAME=admin
PASSWORD=
INSECURE_TLS=no
CHUNK=50
SRC_ADDR=
SOURCE=isp|cn|国内IP|http://127.0.0.1:18099/cn.txt
SOURCE=domain|direct|wan1|http://127.0.0.1:18099/domains.txt
EOF
bash "$PLUGIN_DIR/script/daemon.sh" once > "$TMP/dryrun.log" 2>&1; RC=$?
check "dryrun rc=0" "[ $RC -eq 0 ]"
check "dryrun cn 120 entries" "[ \$(wc -l < $CONFIG_DIR/out/cn.txt) -eq 120 ]"
check "dryrun cn 3 payload chunks" "[ \$(wc -l < $CONFIG_DIR/out/cn.payload.jsonl) -eq 3 ]"
check "dryrun domain 3 entries deduped" "[ \$(wc -l < $CONFIG_DIR/out/direct.txt) -eq 3 ]"
check "dryrun made no API writes" "! grep -q 'POST /Action' $TMP/calls.log"
check "payload is valid json with marker" \
  "python3 -c \"import json,sys; [json.loads(l) for l in open('$CONFIG_DIR/out/cn.payload.jsonl')]; assert 'rrall_bypass_cn_1' in open('$CONFIG_DIR/out/cn.payload.jsonl').read()\""

# apply: replaces own marker rules, keeps the manual one
sed -i 's/^MODE=.*/MODE=apply/; s/^PASSWORD=.*/PASSWORD=secret123/' "$CONFIG_DIR/list.txt"
bash "$PLUGIN_DIR/script/daemon.sh" once > "$TMP/apply.log" 2>&1; RC=$?
check "apply rc=0" "[ $RC -eq 0 ]"; [ $RC -eq 0 ] || cat "$TMP/apply.log"
check "apply backup written" "ls $CONFIG_DIR/backup/show-*.json >/dev/null 2>&1"
DUMP=$(curl -s -X POST -H 'Content-Type: application/json' \
  -d '{"func_name":"x","action":"dump","param":{}}' http://127.0.0.1:18099/Action/call)
echo "$DUMP" > "$TMP/dump.json"
check "apply marker chunks=3 isp + manual kept + domain replaced" \
  "python3 - <<'PYEOF'
import json
d = json.load(open('$TMP/dump.json'))['Data']
isp = d['custom_isp']; dom = d['stream_domain']
assert sum(1 for r in isp if r['comment'].startswith('rrall_bypass_cn_')) == 3, isp
assert any(r['comment'] == 'user-made' for r in isp), isp
assert not any(r['name'] == 'old-cn' for r in isp), isp
assert len(dom) == 1 and dom[0]['comment'] == 'rrall_bypass_direct_1' and 'tracker.example.org' in dom[0]['domain'], dom
PYEOF"

# fail-closed: a 404 source aborts, previews unchanged, no deletes
BEFORE=$(md5sum "$CONFIG_DIR/out/cn.txt" | awk '{print $1}')
DELS_BEFORE=$(grep -c '"action": "del"' "$TMP/calls.log" || true)
sed -i 's|/domains.txt|/missing.txt|' "$CONFIG_DIR/list.txt"
bash "$PLUGIN_DIR/script/daemon.sh" once > "$TMP/fail.log" 2>&1; RC=$?
check "failed source rc!=0" "[ $RC -ne 0 ]"
check "failed source keeps old preview" \
  "[ \$(md5sum $CONFIG_DIR/out/cn.txt | awk '{print \$1}') = $BEFORE ]"
check "failed source deletes nothing" \
  "[ \$(grep -c '\"action\": \"del\"' $TMP/calls.log || true) -eq $DELS_BEFORE ]"

# config validation via service.sh functions
export EXT_PLUGIN_INSTALL_DIR="$TMP/inst" EXT_PLUGIN_CONFIG_DIR="$TMP/cfg" EXT_PLUGIN_LOG_DIR="$TMP/log"
mkdir -p "$EXT_PLUGIN_INSTALL_DIR" "$EXT_PLUGIN_CONFIG_DIR" "$EXT_PLUGIN_LOG_DIR"
printf 'MODE=apply\nPASSWORD=\nSOURCE=isp|cn|X|https://example.com/a.txt\n' > "$TMP/bad1.txt"
printf 'MODE=dryrun\nSOURCE=isp|cn|X|https://example.com/a.txt\nSOURCE=domain|cn|wan1|https://example.com/b.txt\n' > "$TMP/bad2.txt"
check "validate: apply without password rejected" \
  "! bash -c '. $REPO/plugins/bypass_sync/script/service.sh; validate_config_file $TMP/bad1.txt' >/dev/null 2>&1"
check "validate: duplicate tag rejected" \
  "! bash -c '. $REPO/plugins/bypass_sync/script/service.sh; validate_config_file $TMP/bad2.txt' >/dev/null 2>&1"

# ---------- halink ----------
export CONFIG_DIR="$TMP/ha-config" LOG_DIR="$TMP/ha-log" PLUGIN_DIR="$REPO/plugins/halink" LAN_IP=192.168.2.11
mkdir -p "$CONFIG_DIR" "$LOG_DIR"
printf "PORT=18089\nAUTOSTART=no\nOPT='testtoken123'\n" > "$CONFIG_DIR/config.sh"
cat > "$CONFIG_DIR/list.txt" <<'EOF'
MQTT_ENABLED=yes
MQTT_HOST=127.0.0.1
MQTT_PORT=18883
MQTT_USER=hauser
MQTT_PASS=hapass123
MQTT_TOPIC_PREFIX=ikuai
DISCOVERY_PREFIX=homeassistant
DEVICE_NAME=rrall-iKuai
DEVICE_ID=rrall_ikuai
INTERVAL=30
IFACE=lo
EOF
STATE=$(bash -c '. "$PLUGIN_DIR/script/lib.sh"; collect_state')
echo "$STATE" > "$CONFIG_DIR/state.json"
check "halink state json keys" \
  "python3 -c \"import json; d=json.load(open('$CONFIG_DIR/state.json')); assert all(k in d for k in ('cpu_used_pct','mem_used_pct','online_devices','wan_rx_bytes','iface_state'))\""
bash -c '. "$PLUGIN_DIR/script/lib.sh"; discovery_payloads' > "$TMP/disc.tsv"
check "halink discovery 11 payloads valid json" \
  "python3 - <<'PYEOF'
import json
rows = [l.rstrip('\n').split('\t') for l in open('$TMP/disc.tsv')]
assert len(rows) == 11, rows
for topic, payload in rows:
    assert topic.startswith('homeassistant/') and topic.endswith('/config'), topic
    d = json.loads(payload)
    assert d['unique_id'].startswith('rrall_ikuai_') and d['state_topic'] == 'ikuai/state', d
PYEOF"

# handler auth
RESP=$(printf 'GET /state?token=testtoken123 HTTP/1.1\r\nHost: x\r\n\r\n' | bash "$PLUGIN_DIR/script/handler.sh")
check "handler /state with token 200" "printf %s \"\$RESP\" | grep -q '200 OK'"
RESP=$(printf 'GET /state?token=wrong HTTP/1.1\r\nHost: x\r\n\r\n' | bash "$PLUGIN_DIR/script/handler.sh")
check "handler /state bad token 403" "printf %s \"\$RESP\" | grep -q '403'"
RESP=$(printf 'GET /health HTTP/1.1\r\nHost: x\r\n\r\n' | bash "$PLUGIN_DIR/script/handler.sh")
check "handler /health 200" "printf %s \"\$RESP\" | grep -q '200 OK'"

# mock MQTT broker
cat > "$TMP/broker.py" <<'PY'
import socket, sys, json
srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("127.0.0.1", 18883)); srv.listen(1)
conn, _ = srv.accept()
buf = b""
def read(n):
    global buf
    while len(buf) < n:
        chunk = conn.recv(65536)
        if not chunk: raise EOFError
        buf += chunk
    out, buf = buf[:n], buf[n:]
    return out
def packet():
    first = read(1)[0]; mult = 1; rl = 0
    while True:
        b = read(1)[0]; rl += (b & 127) * mult; mult *= 128
        if not b & 128: break
    return first, read(rl)
def field(body, off):
    ln = int.from_bytes(body[off:off+2], "big")
    return body[off+2:off+2+ln].decode(), off + 2 + ln
first, body = packet()
assert first == 0x10, hex(first)
proto, off = field(body, 0); level = body[off]; flags = body[off+1]; off += 4
cid, off = field(body, off)
will_topic, off = field(body, off)
will_msg, off = field(body, off)
user, off = field(body, off)
pw, off = field(body, off)
conn.sendall(bytes([0x20, 0x02, 0x00, 0x00]))
pubs = []
while True:
    try: first, body = packet()
    except EOFError: break
    if first == 0xE0: break
    assert first == 0x31, hex(first)  # PUBLISH retained QoS0
    topic, off = field(body, 0)
    pubs.append((topic, body[off:].decode()))
json.dump({"proto": proto, "level": level, "flags": flags, "cid": cid,
           "will": [will_topic, will_msg], "user": user, "pw": pw, "pubs": pubs},
          open(sys.argv[1], "w"))
PY
python3 "$TMP/broker.py" "$TMP/mqtt.json" & MQTT_PID=$!
sleep 1
socat -T 15 "TCP:127.0.0.1:18883,connect-timeout=5" \
  "EXEC:$PLUGIN_DIR/script/mqtt_pub.sh" </dev/null > "$TMP/mqtt.log" 2>&1
wait $MQTT_PID 2>/dev/null
check "mqtt connect flags/user/will + 13 retained publishes" \
  "python3 - <<'PYEOF'
import json
d = json.load(open('$TMP/mqtt.json'))
assert d['proto'] == 'MQTT' and d['level'] == 4, d
assert d['user'] == 'hauser' and d['pw'] == 'hapass123', d
assert d['will'] == ['ikuai/availability', 'offline'], d
assert d['flags'] & 0x80 and d['flags'] & 0x40 and d['flags'] & 0x20, d['flags']
topics = [t for t, _ in d['pubs']]
assert len(topics) == 13, topics
assert 'ikuai/availability' in topics and 'ikuai/state' in topics
assert sum(1 for t in topics if t.startswith('homeassistant/')) == 11
state = json.loads(dict(d['pubs'])['ikuai/state'])
assert 'cpu_used_pct' in state
PYEOF"

echo "----"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
