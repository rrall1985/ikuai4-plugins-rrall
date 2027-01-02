#!/bin/bash
# 规则预设集成测试：acl4ssr 片段生成 / shellcrash 注入幂等 / passwall srs 注入
set -e
export EXT_PLUGIN_INSTALL_DIR=/tmp/rs-test/install EXT_PLUGIN_CONFIG_DIR=/tmp/rs-test/config EXT_PLUGIN_LOG_DIR=/tmp/rs-test/log
rm -rf /tmp/rs-test; mkdir -p $EXT_PLUGIN_INSTALL_DIR $EXT_PLUGIN_CONFIG_DIR $EXT_PLUGIN_LOG_DIR
Show(){ :; }; json_append(){ :; }
BASE=~/workspace/ikuai4-plugins-rrall/plugins

# acl4ssr: 四预设生成片段
for d in acl4ssr shellcrash passwall; do mkdir -p $EXT_PLUGIN_CONFIG_DIR/$d $EXT_PLUGIN_LOG_DIR/$d $EXT_PLUGIN_INSTALL_DIR/$d/bin; done
set +e; source $BASE/acl4ssr/script/service.sh; set -e
CONFIG_DIR=$EXT_PLUGIN_CONFIG_DIR/acl4ssr; LOG_DIR=$EXT_PLUGIN_LOG_DIR/acl4ssr
CONFIG_FILE=$CONFIG_DIR/config.sh; LOG_FILE=$LOG_DIR/log
for preset in meta dustin acl4ssr loyalsoldier; do
  preset=$preset mirror=jsdelivr ads=yes autostart=no set_config
  grep -q 'rrall-ads' $CONFIG_DIR/mihomo-rules.yaml
  grep -q 'rule_set' $CONFIG_DIR/singbox-rules.json
done
preset=evil mirror=jsdelivr ads=no autostart=no set_config 2>/dev/null && { echo FAIL-preset; exit 1; } || echo acl4ssr-ok

# shellcrash: 注入 + 幂等 + none 清除
set +e; source $BASE/shellcrash/script/service.sh; set -e
PLUGIN_DIR=$EXT_PLUGIN_INSTALL_DIR/shellcrash; CONFIG_DIR=$EXT_PLUGIN_CONFIG_DIR/shellcrash; LOG_DIR=$EXT_PLUGIN_LOG_DIR/shellcrash
CONFIG_FILE=$CONFIG_DIR/config.sh; YAML=$CONFIG_DIR/config.yaml; PID_FILE=$LOG_DIR/pid; LOG_FILE=$LOG_DIR/log
cat > $YAML <<'YAML'
mixed-port: 7890
mode: rule
proxies:
  - {name: node1, type: ss, server: 1.2.3.4, port: 8388, cipher: aes-128-gcm, password: pw}
proxy-groups:
  - {name: MYGROUP, type: select, proxies: [node1, DIRECT]}
rules:
  - MATCH,MYGROUP
YAML
load_config; RULESET=meta; ADS=yes; PORT=17890; PANEL_PORT=19999; TRANS=off; MODE=rule; IPV6=yes; SECRET=""
apply_form $YAML; apply_form $YAML
[ "$(grep -c 'RULE-SET,rrall-cn,' $YAML)" = 1 ] && grep -q 'RULE-SET,rrall-ai,MYGROUP' $YAML \
  && grep -q 'category-ai-%21cn.mrs' $YAML && grep -q 'RULE-SET,rrall-ads,REJECT' $YAML && echo shellcrash-inject-ok
python3 -c "import yaml,sys; yaml.safe_load(open('$YAML'))" 2>/dev/null && echo yaml-ok || echo yaml-skip
if [ -x $BASE/clash/bin/mihomo ]; then cp $BASE/clash/bin/mihomo $PLUGIN_DIR/bin/; $PLUGIN_DIR/bin/mihomo -t -d $CONFIG_DIR -f $YAML >/dev/null && echo mihomo-check-ok; fi
RULESET=none; apply_form $YAML
grep -q 'rrall-' $YAML && { echo FAIL-none; exit 1; } || echo shellcrash-none-ok
for rs in dustin acl4ssr loyalsoldier; do RULESET=$rs; ADS=no; apply_form $YAML; grep -q 'RULE-SET,rrall-' $YAML || { echo FAIL-$rs; exit 1; }; done
echo shellcrash-presets-ok

# passwall: 手动模式 srs 注入 + JSON 合法
set +e; source $BASE/passwall/script/service.sh; set -e
PLUGIN_DIR=$EXT_PLUGIN_INSTALL_DIR/passwall; CONFIG_DIR=$EXT_PLUGIN_CONFIG_DIR/passwall; LOG_DIR=$EXT_PLUGIN_LOG_DIR/passwall
CONFIG_FILE=$CONFIG_DIR/config.sh; JSON=$CONFIG_DIR/config.json; PID_FILE=$LOG_DIR/pid; LOG_FILE=$LOG_DIR/log
load_config
SERVER=example.com; UUID=11111111-2222-3333-4444-555555555555; NODE_TYPE=vless; RULESET=meta; ADS=yes
gen_manual
python3 - <<PY
import json
d=json.load(open('$JSON'))
rs={x['tag'] for x in d['route']['rule_set']}
assert {'rrall-cn','rrall-ai','rrall-ads'} <= rs, rs
assert any(r.get('action')=='reject' for r in d['route']['rules'])
print('passwall-json-ok')
PY
RULESET=sagernet; gen_manual; grep -q 'sing-geosite@rule-set' $JSON && echo passwall-sagernet-ok
RULESET=none; gen_manual; grep -q 'rule_set' $JSON && { echo FAIL-pw-none; exit 1; } || echo passwall-none-ok
echo ALL-OK
