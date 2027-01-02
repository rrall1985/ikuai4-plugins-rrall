#!/bin/bash
# PassWall 表单版本地测试：表单校验/手动节点生成/订阅拉取注入，不碰生产。
set -e
ROOT=~/workspace/ikuai4-plugins-rrall
export EXT_PLUGIN_INSTALL_DIR=/tmp/pw-test/install EXT_PLUGIN_CONFIG_DIR=/tmp/pw-test/config EXT_PLUGIN_LOG_DIR=/tmp/pw-test/log
rm -rf /tmp/pw-test
mkdir -p $EXT_PLUGIN_INSTALL_DIR/passwall/bin $EXT_PLUGIN_CONFIG_DIR/passwall $EXT_PLUGIN_LOG_DIR/passwall
Show(){ :; }; json_append(){ :; }
set +e; source $ROOT/plugins/passwall/script/service.sh; set -e
PLUGIN_DIR=$EXT_PLUGIN_INSTALL_DIR/passwall; CONFIG_DIR=$EXT_PLUGIN_CONFIG_DIR/passwall; LOG_DIR=$EXT_PLUGIN_LOG_DIR/passwall
CONFIG_FILE=$CONFIG_DIR/config.sh; JSON=$CONFIG_DIR/config.json; PID_FILE=$LOG_DIR/pid; LOG_FILE=$LOG_DIR/log

base() {
  port=7894 panel_port=9094 trans_port=7895 autostart=no trans=tproxy mode=rule \
  china_direct=yes source=manual sub_url='' secret='testsecret123' acl="${TEST_ACL:-192.168.2.10,192.168.2.0/24}" \
  node_type=$1 server=example.com node_port=443 uuid='11111111-2222-3333-4444-555555555555' \
  password='pw123456' method=aes-128-gcm sni='' tls=yes transport=ws ws_path=/ws ws_host=example.com \
  insecure=no congestion=bbr set_config
}
for t in shadowsocks vmess vless trojan hysteria2 tuic; do
  base $t
  python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d['outbounds'][1]['type']==sys.argv[2], d['outbounds'][1]; assert any(i['type']=='tproxy' for i in d['inbounds'])" $JSON $t
  echo "manual-$t-ok"
done
# invalid ACL rejected
if TEST_ACL='999.1.1.1' base vless 2>/dev/null; then echo FAIL-acl; exit 1; else echo acl-reject-ok; fi
# subscription fetch + trans inject
python3 - <<'PY' &
import http.server, json
cfg={"log":{"level":"info"},"inbounds":[{"type":"mixed","tag":"mixed-in","listen":"0.0.0.0","listen_port":7890}],
"outbounds":[{"type":"selector","tag":"proxy","outbounds":["direct"]},{"type":"direct","tag":"direct"}],
"experimental":{"clash_api":{"external_controller":"0.0.0.0:9090","external_ui":"ui","secret":"","default_mode":"rule"}}}
body=json.dumps(cfg).encode()
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self,*a): pass
http.server.HTTPServer(('127.0.0.1',25601),H).handle_request()
PY
sleep 1
port=7894 panel_port=9094 trans_port=7895 autostart=no trans=tproxy mode=global \
china_direct=yes source=subscription sub_url='http://127.0.0.1:25601/download/x?target=sing-box' secret='' acl='' \
node_type=vless server='' node_port=443 uuid='' password='' method=aes-128-gcm sni='' tls=yes \
transport=tcp ws_path=/ ws_host='' insecure=no congestion=bbr set_config
fetch_config
python3 - <<'PY'
import json
d=json.load(open('/tmp/pw-test/config/passwall/config.json'))
assert d['inbounds'][0]['type']=='tproxy' and d['inbounds'][0]['listen_port']==7895, d['inbounds']
assert d['experimental']['clash_api']['external_controller'].endswith(':9094')
assert d['experimental']['clash_api']['default_mode']=='global'
print('subscription-fetch-ok')
PY
echo ALL-OK
