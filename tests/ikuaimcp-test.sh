#!/bin/bash
# Local mock test for ikuaimcp: runs handler.sh behind socat on 127.0.0.1
# with fake plugin/config/log dirs, exercises MCP initialize/tools/list/
# tools/call + auth + write gating. Usage: bash tests/ikuaimcp-test.sh
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
PORT=${IKUAIMCP_TEST_PORT:-18088}
TOKEN="test-token-1234567890"
TMP=$(mktemp -d)
SOCAT_PID=""
cleanup() { [ -n "$SOCAT_PID" ] && kill "$SOCAT_PID" 2>/dev/null; rm -rf "$TMP"; }
trap cleanup EXIT

mkdir -p "$TMP/install/demo/html" "$TMP/install/demo/script" \
         "$TMP/config/ikuaimcp" "$TMP/config/demo" \
         "$TMP/log/ikuaimcp" "$TMP/log/demo"
cat > "$TMP/install/demo/html/metadata.json" <<'EOF'
{"name":"demo","alias":"演示插件","version":"9.9.9"}
EOF
cat > "$TMP/install/demo/script/service.sh" <<'EOF'
#!/bin/bash
echo "demo $1 ok name=${name:-}"
EOF
chmod +x "$TMP/install/demo/script/service.sh"
printf 'AUTOSTART=yes\n' > "$TMP/config/demo/config.sh"
mkdir -p "$TMP/ipk"
cat > "$TMP/install/demo/uninstall.sh" <<'EOF'
#!/bin/sh
echo "demo uninstall ok"
EOF
chmod +x "$TMP/install/demo/uninstall.sh"
printf 'dhcp-range=192.168.2.100,192.168.2.200,12h\ndhcp-host=aa:bb:cc:dd:ee:ff,192.168.2.50\n' > "$TMP/dnsmasq.conf"
sleep 30 & DEMO_PID=$!
echo $DEMO_PID > "$TMP/log/demo/demo.pid"
printf 'line1\nline2 "quoted" \\ backslash\nline3\n' > "$TMP/log/demo/demo.log"
printf '1893456000 aa:bb:cc:dd:ee:ff 192.168.2.50 myphone 01:aa\n1893456001 11:22:33:44:55:66 192.168.2.51 laptop *\n' > "$TMP/leases"
printf 'nameserver 223.5.5.5\nnameserver 119.29.29.29\nsearch lan\n' > "$TMP/resolv.conf"
printf '127.0.0.1 localhost\n192.168.2.3 nas\n# comment\n' > "$TMP/hosts"
printf 'IP address       HW type     Flags       HW address            Mask     Device\n192.168.2.50     0x1         0x2         aa:bb:cc:dd:ee:ff     *        lan1\n' > "$TMP/arp"
printf "PORT=%s\nAUTOSTART=no\nWRITE=no\nOPT='%s'\n" "$PORT" "$TOKEN" > "$TMP/config/ikuaimcp/config.sh"
chmod 600 "$TMP/config/ikuaimcp/config.sh"

export PLUGIN_DIR="$REPO/plugins/ikuaimcp" CONFIG_DIR="$TMP/config/ikuaimcp" \
       LOG_DIR="$TMP/log/ikuaimcp" LAN_IP=127.0.0.1 \
       EXT_PLUGIN_INSTALL_DIR="$TMP/install" EXT_PLUGIN_CONFIG_DIR="$TMP/config" \
       EXT_PLUGIN_LOG_DIR="$TMP/log" IKUAIMCP_LEASE_FILES="$TMP/leases" \
       IKUAIMCP_RESOLV_CONF="$TMP/resolv.conf" IKUAIMCP_HOSTS_FILE="$TMP/hosts" \
       IKUAIMCP_ARP_FILE="$TMP/arp" EXT_PLUGIN_IPK_DIR="$TMP/ipk" \
       IKUAIMCP_DHCP_CONF_FILES="$TMP/dnsmasq.conf"
socat "TCP-LISTEN:$PORT,bind=127.0.0.1,reuseaddr,fork" \
      "EXEC:$REPO/plugins/ikuaimcp/script/handler.sh" >"$TMP/socat.log" 2>&1 &
SOCAT_PID=$!
sleep 1
kill -0 "$SOCAT_PID" 2>/dev/null || { echo "FAIL socat did not start"; cat "$TMP/socat.log"; exit 1; }

BASE="http://127.0.0.1:$PORT"
fail=0
check() { # name python-expr-on-d   (JSON on stdin)
    if python3 -c "import sys,json; d=json.load(sys.stdin); assert ($2), d" 2>/tmp/ikuaimcp-check.err; then
        echo "ok   $1"
    else
        echo "FAIL $1"; cat /tmp/ikuaimcp-check.err; fail=1; touch "$TMP/failed"
    fi
}
rpc() { curl -s -X POST "$BASE/mcp" -H "Authorization: Bearer $TOKEN" \
             -H 'Content-Type: application/json' -d "$1"; }
call() { rpc "{\"jsonrpc\":\"2.0\",\"id\":$2,\"method\":\"tools/call\",\"params\":{\"name\":\"$1\",\"arguments\":$3}}"; }

echo "-- auth"
code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/status")
[ "$code" = 401 ] && echo "ok   no token -> 401" || { echo "FAIL no token -> $code"; fail=1; }
code=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer wrong-token-000" "$BASE/status")
[ "$code" = 401 ] && echo "ok   bad token -> 401" || { echo "FAIL bad token -> $code"; fail=1; }

echo "-- GET /status"
curl -s -H "Authorization: Bearer $TOKEN" "$BASE/status" | \
  check "status ok+system" "d['ok'] and d['service']=='ikuaimcp' and d['version']=='1.4.8' and d['write_ops']==False and d['system']['mem_total_kb']>0 and 'cpu_used_pct' in d['system']"
curl -s "$BASE/status?token=$TOKEN" | check "status via ?token=" "d['ok']"

echo "-- MCP initialize / ping / tools/list"
rpc '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"mock","version":"0"}}}' | \
  check "initialize" "d['id']==1 and d['result']['protocolVersion']=='2025-03-26' and d['result']['serverInfo']['name']=='ikuaimcp'"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/mcp" -H "Authorization: Bearer $TOKEN" \
        -d '{"jsonrpc":"2.0","method":"notifications/initialized"}')
[ "$code" = 202 ] && echo "ok   notification -> 202" || { echo "FAIL notification -> $code"; fail=1; }
rpc '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | \
  check "tools/list 28 tools" "len(d['result']['tools'])==28 and {t['name'] for t in d['result']['tools']} >= {'system_status','online_devices','log_tail','wan_status','plugin_list','plugin_health','route_table','dhcp_leases','arp_table','iface_traffic','dns_status','firewall_rules','plugin_start','plugin_restart','plugin_call','firmware_upgrade'}"

echo "-- read-only tools/call"
call system_status 3 '{}' | check "system_status" "not d['result']['isError'] and d['result']['structuredContent']['uptime_s']>0"
call online_devices 4 '{}' | check "online_devices dhcp lease" "d['result']['structuredContent']['dhcp_leases'][0]['hostname']=='myphone'"
call log_tail 5 '{"plugin":"demo","lines":2}' | check "log_tail plugin" "'line3' in d['result']['structuredContent']['text']"
call wan_status 6 '{}' | check "wan_status" "'interfaces' in d['result']['structuredContent']"
call plugin_list 7 '{}' | check "plugin_list demo running" "any(p['name']=='demo' and p['running'] and p['version']=='9.9.9' for p in d['result']['structuredContent']['plugins'])"
call plugin_health 46 '{}' | check "plugin_health demo" "d['result']['structuredContent']['summary']['installed']>=1 and any(p['name']=='demo' and p['running'] and p['rss_kb']>=0 and 'restart_count' in p and isinstance(p['anomalies'],list) and isinstance(p['ports'],list) for p in d['result']['structuredContent']['plugins'])"
call plugin_health 47 '{"plugin":"demo"}' | check "plugin_health filter+stable restart" "len(d['result']['structuredContent']['plugins'])==1 and d['result']['structuredContent']['plugins'][0]['restart_count']==0"
call plugin_health 48 '{"plugin":"bad;name"}' | check "plugin_health bad name" "d['result']['isError']"
call route_table 8 '{}' | check "route_table" "'ipv4' in d['result']['structuredContent']"
call dhcp_leases 20 '{"limit":1}' | check "dhcp_leases limit+total" "d['result']['structuredContent']['total']==2 and d['result']['structuredContent']['count']==1 and d['result']['structuredContent']['leases'][0]['hostname']=='myphone'"
call arp_table 21 '{"device":"lan1"}' | check "arp_table filter" "d['result']['structuredContent']['arp'][0]['mac']=='aa:bb:cc:dd:ee:ff' and d['result']['structuredContent']['arp'][0]['device']=='lan1'"
call arp_table 22 '{"device":"bad;dev"}' | check "arp_table bad device" "d['result']['isError']"
call iface_traffic 23 '{}' | check "iface_traffic counters" "len(d['result']['structuredContent']['interfaces'])>0 and 'rx_bytes' in d['result']['structuredContent']['interfaces'][0]"
call iface_traffic 24 '{"device":"lo","sample_seconds":1}' | check "iface_traffic lo rate" "d['result']['structuredContent']['sample_seconds']==1 and d['result']['structuredContent']['interfaces'][0]['name']=='lo' and 'rx_bytes_per_sec' in d['result']['structuredContent']['interfaces'][0]"
call iface_traffic 25 '{"device":"no_such_iface0"}' | check "iface_traffic bad device" "d['result']['isError']"
call dns_status 26 '{}' | check "dns_status mock resolv" "d['result']['structuredContent']['nameservers']==['223.5.5.5','119.29.29.29'] and d['result']['structuredContent']['hosts_entries']==2 and 'port53_listeners' in d['result']['structuredContent']"
call firewall_rules 27 '{"table":"filter","family":"v4","limit":5}' | check "firewall_rules structure" "d['result']['structuredContent']['tables'][0]['family']=='v4' and isinstance(d['result']['structuredContent']['tables'][0]['available'],bool) and isinstance(d['result']['structuredContent']['tables'][0]['rules'],list)"
call firewall_rules 28 '{"table":"bogus"}' | check "firewall_rules bad table" "d['result']['isError']"
call dhcp_status 40 '{}' | check "dhcp_status pools+leases" "d['result']['structuredContent']['dhcp_config_total']==2 and d['result']['structuredContent']['lease_total']==2 and any('dhcp-range' in x for x in d['result']['structuredContent']['dhcp_config_lines'])"
call stream_rules 41 '{"limit":5}' | check "stream_rules structure" "'ip_rules_v4' in d['result']['structuredContent'] and 'mangle_mark_rules' in d['result']['structuredContent']"
call qos_status 42 '{}' | check "qos_status structure" "isinstance(d['result']['structuredContent']['available'],bool) and isinstance(d['result']['structuredContent']['qdiscs'],list)"
call conntrack_status 43 '{}' | check "conntrack_status structure" "'count' in d['result']['structuredContent'] and isinstance(d['result']['structuredContent']['protocols_sampled'],list)"
call listening_ports 44 '{"protocol":"tcp","limit":5}' | check "listening_ports tcp" "d['result']['structuredContent']['protocol']=='tcp' and isinstance(d['result']['structuredContent']['listeners'],list)"
call listening_ports 45 '{"protocol":"bogus"}' | check "listening_ports bad protocol" "d['result']['isError']"
call no_such_tool 9 '{}' | check "unknown tool isError" "d['result']['isError']"
rpc '{"jsonrpc":"2.0","id":10,"method":"bogus/method"}' | check "unknown method -32601" "d['error']['code']==-32601"

echo "-- write gating (WRITE=no)"
call plugin_restart 11 '{"name":"demo","confirm":true}' | \
  check "write disabled" "d['result']['isError'] and 'disabled' in d['result']['structuredContent']['error']"

echo "-- write gating (WRITE=yes, confirm required)"
printf "PORT=%s\nAUTOSTART=no\nWRITE=yes\nOPT='%s'\n" "$PORT" "$TOKEN" > "$TMP/config/ikuaimcp/config.sh"
call plugin_restart 12 '{"name":"demo"}' | \
  check "missing confirm rejected" "d['result']['isError'] and 'confirm=true' in d['result']['structuredContent']['error']"
call plugin_restart 13 '{"name":"demo","confirm":true}' | \
  check "plugin_restart demo ok" "not d['result']['isError'] and 'demo restart ok' in d['result']['structuredContent']['output']"
call plugin_restart 14 '{"name":"ikuaimcp","confirm":true}' | \
  check "self restart refused" "d['result']['isError']"
call plugin_start 50 '{"name":"demo","confirm":true}' | \
  check "plugin_start demo ok" "not d['result']['isError'] and 'demo start ok' in d['result']['structuredContent']['output']"
call plugin_call 51 '{"name":"demo","action":"add_peer","param":{"name":"peer1"},"confirm":true}' | \
  check "plugin_call env param" "not d['result']['isError'] and 'demo add_peer ok name=peer1' in d['result']['structuredContent']['output']"
call plugin_call 52 '{"name":"ikuaimcp","action":"show","param":{},"confirm":true}' | \
  check "plugin_call self refused" "d['result']['isError']"
call plugin_call 53 '{"name":"demo","action":"start","param":{},"confirm":true}' | \
  check "plugin_call lifecycle refused" "d['result']['isError']"
call plugin_call 54 '{"name":"demo","action":"show","param":{"x":"a;rm"},"confirm":true}' | \
  check "plugin_call bad param value" "d['result']['isError']"
call clear_arp_cache 15 '{"device":"no_such_iface0","confirm":true}' | \
  check "clear_arp_cache bad device" "d['result']['isError']"
call plugin_uninstall 46 '{"name":"demo","confirm":true,"dry_run":true}' | \
  check "plugin_uninstall dry_run" "not d['result']['isError'] and d['result']['structuredContent']['dry_run'] and d['result']['structuredContent']['version']=='9.9.9'"
call plugin_uninstall 47 '{"name":"ikuaimcp","confirm":true}' | \
  check "plugin_uninstall self refused" "d['result']['isError']"
call plugin_uninstall 48 '{"name":"demo","confirm":true,"keep_config":true}' | \
  check "plugin_uninstall demo ok" "not d['result']['isError'] and d['result']['structuredContent']['ok'] and 'demo uninstall ok' in d['result']['structuredContent']['output']"
[ ! -d "$TMP/install/demo" ] && echo "ok   demo install dir removed" || { echo "FAIL demo install dir remains"; fail=1; }
[ -f "$TMP/config/demo/config.sh" ] && echo "ok   demo config kept" || { echo "FAIL demo config not kept"; fail=1; }
call plugin_uninstall 49 '{"name":"demo","confirm":true}' | \
  check "plugin_uninstall not installed" "d['result']['isError']"
grep -q 'EXEC plugin_restart name=demo' "$TMP/log/ikuaimcp/audit.log" \
  && echo "ok   audit log written" || { echo "FAIL audit log"; fail=1; }


echo "-- firmware_upgrade (mock mirror + mock upgrade/reboot)"
mkdir -p "$TMP/fw/firmware"
python3 -c "import sys; sys.stdout.buffer.write(b'F'*12000000)" > "$TMP/fw/firmware/iKuai8_x64_4.0.318_Build202611301430-shell-plugins-fix99-cloudtoggle.bin"
md5sum "$TMP/fw/firmware/iKuai8_x64_4.0.318_Build202611301430-shell-plugins-fix99-cloudtoggle.bin" | awk '{print $1}' > "$TMP/fw/firmware/iKuai8_x64_4.0.318_Build202611301430-shell-plugins-fix99-cloudtoggle.bin.md5"
echo '{"fix":99}' > "$TMP/fw/version.json"
cat > "$TMP/mock-upgrade.sh" <<'EOS'
#!/bin/sh
echo "mock autoupgrade $1 $(wc -c < "$1")"
rm -f "$1"
EOS
cat > "$TMP/mock-reboot.sh" <<EOS
#!/bin/sh
touch "$TMP/rebooted"
EOS
chmod +x "$TMP/mock-upgrade.sh" "$TMP/mock-reboot.sh"
FWPORT=$((PORT+1))
(cd "$TMP/fw" && python3 -m http.server $FWPORT >/dev/null 2>&1) &
FW_PID=$!
sleep 1
export IKUAIMCP_FW_MIRROR="http://127.0.0.1:$FWPORT" IKUAIMCP_UPGRADE_CMD="$TMP/mock-upgrade.sh" IKUAIMCP_REBOOT_CMD="$TMP/mock-reboot.sh" IKUAIMCP_FW_TMPDIR="$TMP"
# handler inherits env via socat EXEC only if exported before socat start; restart socat
kill "$SOCAT_PID" 2>/dev/null; sleep 1
socat "TCP-LISTEN:$PORT,bind=127.0.0.1,reuseaddr,fork" "EXEC:$REPO/plugins/ikuaimcp/script/handler.sh" >>"$TMP/socat.log" 2>&1 &
SOCAT_PID=$!
sleep 1
call firmware_upgrade 30 '{"variant":"cloudtoggle","dry_run":true}' | \
  check "firmware_upgrade missing confirm" "d['result']['isError'] and 'confirm=true' in d['result']['structuredContent']['error']"
call firmware_upgrade 31 '{"variant":"bogus","confirm":true}' | \
  check "firmware_upgrade bad variant" "d['result']['isError']"
call firmware_upgrade 32 '{"variant":"cloudtoggle","md5":"00000000000000000000000000000000","confirm":true,"dry_run":true}' | \
  check "firmware_upgrade md5 mismatch" "d['result']['isError'] and 'md5 mismatch' in d['result']['structuredContent']['error']"
call firmware_upgrade 33 '{"variant":"cloudtoggle","confirm":true,"dry_run":true}' | \
  check "firmware_upgrade dry_run ok (fix from version.json)" "not d['result']['isError'] and d['result']['structuredContent']['verified'] and d['result']['structuredContent']['fix']==99 and d['result']['structuredContent']['size']==12000000"
call firmware_upgrade 34 '{"variant":"cloudtoggle","fix":99,"confirm":true}' | \
  check "firmware_upgrade full mock ok" "not d['result']['isError'] and d['result']['structuredContent']['reboot_scheduled'] and 'mock autoupgrade' in d['result']['structuredContent']['output']"
[ -f "$TMP/rebooted" ] && echo "ok   mock reboot invoked" || { echo "FAIL mock reboot not invoked"; fail=1; }
grep -q 'OK firmware_upgrade applied' "$TMP/log/ikuaimcp/audit.log" \
  && echo "ok   firmware audit log" || { echo "FAIL firmware audit log"; fail=1; }
kill $FW_PID 2>/dev/null

echo "-- set_config validation (service.sh)"
(
    . "$REPO/plugins/ikuaimcp/script/service.sh"
    port=18088 autostart=no write_ops=no opt="short" set_config 2>/dev/null \
        && { echo "FAIL short token accepted"; exit 1; }
    port=18088 autostart=no write_ops=yes opt="twelvechars1" set_config 2>/dev/null \
        && { echo "FAIL write_ops with 12-char token accepted"; exit 1; }
    port=80 autostart=no write_ops=no opt="long-enough-token-1" set_config 2>/dev/null \
        && { echo "FAIL privileged port accepted"; exit 1; }
    port=18088 autostart=no write_ops=yes opt="long-enough-token-1" set_config \
        || { echo "FAIL valid set_config rejected"; exit 1; }
    [ "$(stat -c %a "$CONFIG_FILE")" = 600 ] || { echo "FAIL config not 600"; exit 1; }
    grep -q '^WRITE=yes$' "$CONFIG_FILE" || { echo "FAIL WRITE not persisted"; exit 1; }
    echo "ok   set_config validation + 600 persistence"
) || fail=1

echo "-- install.sh upgrade auto-restart scheduling"
mkdir -p "$TMP/install/ikuaimcp" "$TMP/sysroot"
cp -r "$REPO/plugins/ikuaimcp/install.sh" "$REPO/plugins/ikuaimcp/uninstall.sh" \
      "$REPO/plugins/ikuaimcp/html" "$REPO/plugins/ikuaimcp/script" "$TMP/install/ikuaimcp/"
cat > "$TMP/stub-restart.sh" <<EOS
#!/bin/sh
echo "\$1" >> "$TMP/auto-restarted"
EOS
chmod +x "$TMP/stub-restart.sh"
sleep 30 & OLD_LISTENER_PID=$!
echo $OLD_LISTENER_PID > "$TMP/log/ikuaimcp/ikuaimcp.pid"
IKUAIMCP_SYSROOT="$TMP/sysroot" IKUAIMCP_RESTART_SCRIPT="$TMP/stub-restart.sh" \
    sh "$TMP/install/ikuaimcp/install.sh" upgrade
sleep 4
grep -q '^restart$' "$TMP/auto-restarted" 2>/dev/null \
    && echo "ok   upgrade schedules auto-restart when running" \
    || { echo "FAIL upgrade did not schedule auto-restart"; fail=1; }
grep -q 'auto-restart scheduled after upgrade' "$TMP/log/ikuaimcp/ikuaimcp.log" \
    && echo "ok   auto-restart logged" || { echo "FAIL auto-restart not logged"; fail=1; }
rm -f "$TMP/auto-restarted"
IKUAIMCP_SYSROOT="$TMP/sysroot" IKUAIMCP_RESTART_SCRIPT="$TMP/stub-restart.sh" \
    sh "$TMP/install/ikuaimcp/install.sh" boot
sleep 3
[ ! -f "$TMP/auto-restarted" ] \
    && echo "ok   boot does not schedule auto-restart" \
    || { echo "FAIL boot scheduled auto-restart"; fail=1; }
kill $OLD_LISTENER_PID 2>/dev/null
kill "$SOCAT_PID" 2>/dev/null; sleep 1; SOCAT_PID=""
rm -f "$TMP/log/ikuaimcp/ikuaimcp.pid" "$TMP/auto-restarted"
IKUAIMCP_SYSROOT="$TMP/sysroot" IKUAIMCP_RESTART_SCRIPT="$TMP/stub-restart.sh" \
    sh "$TMP/install/ikuaimcp/install.sh" upgrade
sleep 3
[ ! -f "$TMP/auto-restarted" ] \
    && echo "ok   upgrade while stopped does not restart" \
    || { echo "FAIL upgrade while stopped restarted"; fail=1; }

kill $DEMO_PID 2>/dev/null
[ -f "$TMP/failed" ] && fail=1
[ $fail -eq 0 ] && echo "ALL PASS" || echo "SOME FAILED"
exit $fail
