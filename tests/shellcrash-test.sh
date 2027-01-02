#!/bin/bash
set -e
export EXT_PLUGIN_INSTALL_DIR=/tmp/sc-test/install EXT_PLUGIN_CONFIG_DIR=/tmp/sc-test/config EXT_PLUGIN_LOG_DIR=/tmp/sc-test/log
mkdir -p $EXT_PLUGIN_INSTALL_DIR/shellcrash/bin $EXT_PLUGIN_CONFIG_DIR/shellcrash $EXT_PLUGIN_LOG_DIR/shellcrash
cp ~/workspace/ikuai4-plugins-rrall/plugins/clash/bin/mihomo $EXT_PLUGIN_INSTALL_DIR/shellcrash/bin/ 2>/dev/null || true
# stub ikcommon helpers
Show(){ :; }; json_append(){ :; }
set +e; source ~/workspace/ikuai4-plugins-rrall/plugins/shellcrash/script/service.sh
set -e; PLUGIN_DIR=$EXT_PLUGIN_INSTALL_DIR/shellcrash; CONFIG_DIR=$EXT_PLUGIN_CONFIG_DIR/shellcrash; LOG_DIR=$EXT_PLUGIN_LOG_DIR/shellcrash
CONFIG_FILE=$CONFIG_DIR/config.sh; YAML=$CONFIG_DIR/config.yaml; PID_FILE=$LOG_DIR/pid; LOG_FILE=$LOG_DIR/log
# set_config valid
port=17890 panel_port=19999 trans_port=17893 autostart=no trans=tproxy mode=rule ipv6=yes dns_mode=fake-ip use_sub=yes sub_port=25599 template=ACL4SSR_Online_Full.ini sub_url='http://127.0.0.1:25599/download/test?target=ClashMeta' sub_token='' secret='testsecret123' set_config
grep -q '^TRANS=tproxy' $CONFIG_FILE && grep -q "SUB_URL='http://127.0.0.1:25599" $CONFIG_FILE && echo set_config-ok
# invalid template rejected
if port=17890 panel_port=19999 trans_port=17893 autostart=no trans=off mode=rule ipv6=yes dns_mode=fake-ip use_sub=yes sub_port=25599 template=evil.ini sub_url='' sub_token='' secret='' set_config 2>/dev/null; then echo FAIL-template; exit 1; else echo template-reject-ok; fi
# local fake substore
python3 - <<'PY' &
import http.server
yaml=b"mixed-port: 7890\nmode: rule\nproxies:\n  - {name: node1, type: ss, server: 1.2.3.4, port: 8388, cipher: aes-128-gcm, password: pw}\nproxy-groups:\n  - {name: PROXY, type: select, proxies: [node1, DIRECT]}\nrules:\n  - MATCH,PROXY\n"
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        print('PATH',self.path,flush=True)
        self.send_response(200); self.send_header('Content-Length',str(len(yaml))); self.end_headers(); self.wfile.write(yaml)
    def log_message(self,*a): pass
http.server.HTTPServer(('127.0.0.1',25599),H).handle_request()
PY
sleep 1
fetch_config
grep -q '^mixed-port: 17890' $YAML && grep -q '^tproxy-port: 17893' $YAML && grep -q '^secret: testsecret123' $YAML && grep -q 'node1' $YAML && echo fetch-apply-ok
$PLUGIN_DIR/bin/mihomo -t -d $CONFIG_DIR -f $YAML >/dev/null && echo mihomo-check-ok
echo ALL-OK
