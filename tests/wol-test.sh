#!/bin/bash
# Local mock test for wol: handler webhook + WeCom notify + Bemfa MQTT
# daemon against local mocks (UDP magic-packet capture on 127.0.0.1:9,
# HTTP webhook sink, minimal MQTT broker). Needs root for UDP/9 bind.
# Usage: bash tests/wol-test.sh
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
PORT=${WOL_TEST_PORT:-18091}
WECOM_PORT=18097
MQTT_PORT=19501
TOKEN="test-token-123"
TMP=$(mktemp -d)
PIDS=""
cleanup() { for p in $PIDS; do kill $p 2>/dev/null; done; rm -rf "$TMP"; }
trap cleanup EXIT
fail=0
ok()   { echo "ok   $1"; }
bad()  { echo "FAIL $1"; fail=1; }
wait_for() { # file pattern seconds
    local i=0
    while [ $i -lt $(($3 * 5)) ]; do
        grep -q "$2" "$1" 2>/dev/null && return 0
        sleep 0.2; i=$((i+1))
    done
    return 1
}
udp_count() { wc -l < "$TMP/udp.log" 2>/dev/null | tr -d ' '; }

mkdir -p "$TMP/config/wol" "$TMP/log/wol" "$TMP/install"
ln -s "$REPO/plugins/wol" "$TMP/install/wol"
cat > "$TMP/config/wol/list.txt" <<'EOF'
# name mac bcast
NAS AA:BB:CC:DD:EE:FF 127.0.0.1
PC 11:22:33:44:55:66 127.0.0.1
EOF
write_config() { # wecom_enabled
    cat > "$TMP/config/wol/config.sh" <<EOF
PORT=$PORT
AUTOSTART=no
OPT='$TOKEN'
WECOM_ENABLED=$1
WECOM_WEBHOOK='http://127.0.0.1:$WECOM_PORT/send?key=testkey'
WECOM_NOTIFY=yes
BEMFA_ENABLED=yes
BEMFA_UID='testuid123456'
BEMFA_TOPIC='wol001'
BEMFA_DEVICE='NAS'
BEMFA_HOST='127.0.0.1'
BEMFA_PORT=$MQTT_PORT
EOF
    chmod 600 "$TMP/config/wol/config.sh"
}
write_config yes
: > "$TMP/udp.log"; : > "$TMP/wecom.log"; : > "$TMP/mqtt.log"

cat > "$TMP/mock.py" <<'PYEOF'
import socket, threading, sys, json
from http.server import BaseHTTPRequestHandler, HTTPServer
tmp, wecom_port, mqtt_port = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
def log(name, line):
    with open(f"{tmp}/{name}", "a") as f: f.write(line + "\n")
def udp():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", 9))
    while True:
        data, _ = s.recvfrom(2048)
        log("udp.log", data.hex())
class H(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        log("wecom.log", body.decode("utf-8", "replace"))
        out = b'{"errcode":0,"errmsg":"ok"}'
        self.send_response(200); self.send_header("Content-Length", str(len(out)))
        self.end_headers(); self.wfile.write(out)
    def log_message(self, *a): pass
def read_pkt(c):
    hdr = c.recv(1)
    if not hdr: raise EOFError
    rl, mult = 0, 1
    while True:
        b = c.recv(1)[0]
        rl += (b & 127) * mult; mult *= 128
        if not (b & 128): break
    body = b""
    while len(body) < rl: body += c.recv(rl - len(body))
    return hdr[0], body
def publish(c, topic, payload, retain=False):
    t, p = topic.encode(), payload.encode()
    body = len(t).to_bytes(2, "big") + t + p
    c.sendall(bytes([0x31 if retain else 0x30, len(body)]) + body)
def mqtt():
    srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", mqtt_port)); srv.listen(1)
    c, _ = srv.accept()
    hdr, body = read_pkt(c)  # CONNECT
    cid_len = int.from_bytes(body[10:12], "big")
    log("mqtt.log", "connect clientid=" + body[12:12+cid_len].decode())
    c.sendall(b"\x20\x02\x00\x00")  # CONNACK ok
    hdr, body = read_pkt(c)  # SUBSCRIBE
    tlen = int.from_bytes(body[2:4], "big")
    log("mqtt.log", "subscribe topic=" + body[4:4+tlen].decode())
    c.sendall(b"\x90\x03\x00\x01\x00")  # SUBACK
    publish(c, "wol001", "on")
    hdr, body = read_pkt(c)  # expect publish wol001/up off
    tlen = int.from_bytes(body[0:2], "big")
    log("mqtt.log", "publish topic=" + body[2:2+tlen].decode() +
        " payload=" + body[2+tlen:].decode())
    publish(c, "wol001", "唤醒 PC")
    hdr, body = read_pkt(c)
    tlen = int.from_bytes(body[0:2], "big")
    log("mqtt.log", "publish topic=" + body[2:2+tlen].decode() +
        " payload=" + body[2+tlen:].decode())
    publish(c, "wol001", "on", retain=True)
    log("mqtt.log", "retained sent")
    while True:  # answer pings until killed
        hdr, body = read_pkt(c)
        if hdr == 0xC0: c.sendall(b"\xD0\x00")
threading.Thread(target=udp, daemon=True).start()
threading.Thread(target=mqtt, daemon=True).start()
HTTPServer(("127.0.0.1", wecom_port), H).serve_forever()
PYEOF
python3 "$TMP/mock.py" "$TMP" $WECOM_PORT $MQTT_PORT >"$TMP/mock.log" 2>&1 &
PIDS="$PIDS $!"
sleep 1

export PLUGIN_DIR="$REPO/plugins/wol" CONFIG_DIR="$TMP/config/wol" LOG_DIR="$TMP/log/wol"
socat "TCP-LISTEN:$PORT,bind=127.0.0.1,reuseaddr,fork" \
      "EXEC:$REPO/plugins/wol/script/handler.sh" >"$TMP/socat.log" 2>&1 &
PIDS="$PIDS $!"
sleep 1
BASE="http://127.0.0.1:$PORT"

echo "-- webhook entry (WeCom relay)"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/webhook" -d '{"content":"唤醒 NAS"}')
[ "$code" = 403 ] && ok "webhook no token -> 403" || bad "webhook no token -> $code"
resp=$(curl -s -X POST "$BASE/webhook?token=$TOKEN" -H 'Content-Type: application/json' \
       -d '{"content":"唤醒 NAS"}')
echo "$resp" | grep -q '"ok":true' && ok "webhook 唤醒 NAS ok" || bad "webhook NAS resp=$resp"
wait_for "$TMP/udp.log" '^ffffffffffffaabbccddeeff' 3 \
  && ok "magic packet NAS (102B)" || bad "magic packet NAS missing: $(cat "$TMP/udp.log")"
[ "$(head -n1 "$TMP/udp.log" | wc -c)" -eq 205 ] \
  && ok "magic packet length 102" || bad "magic packet length wrong"
wait_for "$TMP/wecom.log" 'NAS' 3 && ok "wecom notify pushed" || bad "wecom notify missing"
resp=$(curl -s -X POST "$BASE/webhook" -H "Authorization: Bearer $TOKEN" -d '{"device":"PC"}')
echo "$resp" | grep -q '"ok":true' && ok "webhook device=PC (Bearer)" || bad "webhook PC resp=$resp"
wait_for "$TMP/udp.log" '112233445566' 3 && ok "magic packet PC" || bad "magic packet PC missing"
n0=$(udp_count)
resp=$(curl -s -X POST "$BASE/webhook?token=$TOKEN" -d 'off')
sleep 0.5
[ "$(udp_count)" = "$n0" ] && echo "$resp" | grep -q '"ok":true' \
  && ok "webhook off ignored, no packet" || bad "webhook off resp=$resp udp $n0->$(udp_count)"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/webhook?token=$TOKEN" \
       -d '{"content":"唤醒 NOPE"}')
[ "$code" = 400 ] && ok "webhook unknown device -> 400" || bad "webhook unknown -> $code"
write_config no
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/webhook?token=$TOKEN" \
       -d '{"content":"唤醒 NAS"}')
[ "$code" = 403 ] && ok "webhook disabled -> 403 (default-off gate)" || bad "webhook disabled -> $code"
write_config yes

echo "-- panel still works"
curl -s "$BASE/?token=$TOKEN" | grep -q '网络唤醒面板' && ok "panel renders" || bad "panel broken"

echo "-- Bemfa MQTT daemon"
n0=$(udp_count)
bash "$REPO/plugins/wol/script/bemfa.sh" >"$TMP/bemfa.out" 2>&1 &
BEMFA_PID=$!; PIDS="$PIDS $BEMFA_PID"
wait_for "$TMP/mqtt.log" 'connect clientid=testuid123456' 5 \
  && ok "mqtt CONNECT clientid=UID" || bad "mqtt connect: $(cat "$TMP/mqtt.log")"
wait_for "$TMP/mqtt.log" 'subscribe topic=wol001' 5 \
  && ok "mqtt SUBSCRIBE wol001" || bad "mqtt subscribe missing"
wait_for "$TMP/mqtt.log" 'publish topic=wol001/up payload=off' 5 \
  && ok "mqtt on -> wake + publish off to /up" || bad "mqtt /up off missing: $(cat "$TMP/mqtt.log")"
sleep 1
[ "$(udp_count)" -ge $((n0+2)) ] \
  && ok "mqtt on + 唤醒 PC sent 2 packets" || bad "mqtt packets $n0->$(udp_count)"
wait_for "$TMP/mqtt.log" 'retained sent' 5
n1=$(udp_count); sleep 1
[ "$(udp_count)" = "$n1" ] && ok "retained on ignored" || bad "retained on re-woke"
kill $BEMFA_PID 2>/dev/null
for i in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -f 'wol/script/mqtt_session\.sh' >/dev/null || break
    sleep 0.5
done
pgrep -f 'wol/script/mqtt_session\.sh' >/dev/null \
  && bad "mqtt session survived daemon stop" || ok "daemon stop kills session"

echo "-- set_config validation (service.sh)"
(
    export EXT_PLUGIN_INSTALL_DIR="$TMP/install" EXT_PLUGIN_CONFIG_DIR="$TMP/config" \
           EXT_PLUGIN_LOG_DIR="$TMP/log"
    . "$REPO/plugins/wol/script/service.sh"
    config_b64=""
    port=$PORT autostart=no opt="$TOKEN" wecom_enabled=yes wecom_webhook="http://x/send?key=1" \
      wecom_notify=yes bemfa_enabled=no bemfa_uid="" bemfa_topic="" bemfa_device="" \
      bemfa_host=bemfa.com bemfa_port=9501 set_config 2>/dev/null \
      && { echo "FAIL http wecom webhook accepted"; exit 1; }
    port=$PORT autostart=no opt="$TOKEN" wecom_enabled=no wecom_webhook="" \
      wecom_notify=yes bemfa_enabled=yes bemfa_uid="short" bemfa_topic="wol001" \
      bemfa_device="" bemfa_host=bemfa.com bemfa_port=9501 set_config 2>/dev/null \
      && { echo "FAIL bemfa short uid accepted"; exit 1; }
    port=$PORT autostart=no opt="$TOKEN" wecom_enabled=yes \
      wecom_webhook="https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=abc123" \
      wecom_notify=yes bemfa_enabled=yes bemfa_uid="testuid123456" bemfa_topic="wol001" \
      bemfa_device="NAS" bemfa_host=bemfa.com bemfa_port=9501 set_config \
      || { echo "FAIL valid set_config rejected"; exit 1; }
    [ "$(stat -c %a "$CONFIG_FILE")" = 600 ] || { echo "FAIL config not 600"; exit 1; }
    grep -q '^BEMFA_ENABLED=yes$' "$CONFIG_FILE" || { echo "FAIL bemfa not persisted"; exit 1; }
    # older cached page: new fields unset -> preserved, not wiped
    unset wecom_enabled wecom_webhook wecom_notify bemfa_enabled bemfa_uid \
          bemfa_topic bemfa_device bemfa_host bemfa_port
    port=$PORT autostart=yes opt="$TOKEN" set_config \
      || { echo "FAIL old-page set_config rejected"; exit 1; }
    grep -q '^BEMFA_TOPIC=.wol001.$' "$CONFIG_FILE" || { echo "FAIL bemfa topic wiped by old page"; exit 1; }
    grep -q '^WECOM_ENABLED=yes$' "$CONFIG_FILE" || { echo "FAIL wecom wiped by old page"; exit 1; }
    echo "ok   set_config validation + 600 + old-page preserve"
) || fail=1

[ $fail -eq 0 ] && echo "ALL PASS" || echo "SOME FAILED"
exit $fail
