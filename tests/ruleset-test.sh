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
# ---- 在线自定义规则：acl4ssr 片段 / shellcrash 注入 / passwall 手动+订阅 ----
CUSTOM='# 我的规则
DOMAIN-SUFFIX,example.com,PROXY
DOMAIN,api.example.com,DIRECT
DOMAIN-KEYWORD,tracker,REJECT
IP-CIDR,203.0.113.0/24,DIRECT,no-resolve
IP-CIDR6,2001:db8::/32,PROXY'
b64(){ printf %s "$1" | base64 | tr -d '\n'; }

set +e; source $BASE/acl4ssr/script/service.sh; set -e
CONFIG_DIR=$EXT_PLUGIN_CONFIG_DIR/acl4ssr; LOG_DIR=$EXT_PLUGIN_LOG_DIR/acl4ssr
CONFIG_FILE=$CONFIG_DIR/config.sh; LOG_FILE=$LOG_DIR/log; CUSTOM_FILE=$CONFIG_DIR/custom-rules.txt
preset=meta mirror=jsdelivr ads=no autostart=no custom_rules_b64=$(b64 "$CUSTOM") set_config
grep -q 'DOMAIN-SUFFIX,example.com,PROXY' $CONFIG_DIR/mihomo-rules.yaml
grep -q '"domain_suffix":\[".example.com"\]' $CONFIG_DIR/singbox-rules.json
awk '/DOMAIN-SUFFIX,example.com/{c=NR} /RULE-SET,rrall-ai/{r=NR} END{exit !(c&&r&&c<r)}' $CONFIG_DIR/mihomo-rules.yaml
preset=meta mirror=jsdelivr ads=no autostart=no custom_rules_b64=$(b64 'DOMAIN-SUFFIX,bad domain,PROXY') set_config 2>/dev/null \
  && { echo FAIL-custom-invalid; exit 1; } || grep -q 'example.com' $CUSTOM_FILE
unset custom_rules_b64; echo acl4ssr-custom-ok

set +e; source $BASE/shellcrash/script/service.sh; set -e
PLUGIN_DIR=$EXT_PLUGIN_INSTALL_DIR/shellcrash; CONFIG_DIR=$EXT_PLUGIN_CONFIG_DIR/shellcrash; LOG_DIR=$EXT_PLUGIN_LOG_DIR/shellcrash
CONFIG_FILE=$CONFIG_DIR/config.sh; YAML=$CONFIG_DIR/config.yaml; PID_FILE=$LOG_DIR/pid; LOG_FILE=$LOG_DIR/log
CUSTOM_FILE=$CONFIG_DIR/custom-rules.txt
cat > $YAML <<'YAML'
mixed-port: 7890
mode: rule
proxy-groups:
  - {name: MYGROUP, type: select, proxies: [DIRECT]}
rules:
  - MATCH,MYGROUP
YAML
load_config; PORT=17890; PANEL_PORT=19999; TRANS=off; MODE=rule; IPV6=yes; SECRET=""; ADS=no
custom_rules_b64=$(b64 "$CUSTOM") save_custom_rules
RULESET=none; apply_form $YAML; apply_form $YAML
[ "$(grep -c 'DOMAIN-SUFFIX,example.com,MYGROUP' $YAML)" = 1 ] \
  && grep -q 'IP-CIDR,203.0.113.0/24,DIRECT,no-resolve' $YAML && echo shellcrash-custom-none-ok
RULESET=meta; apply_form $YAML
awk '/DOMAIN-SUFFIX,example.com/{c=NR} /RULE-SET,rrall-ai/{r=NR} END{exit !(c&&r&&c<r)}' $YAML
python3 -c "import yaml; yaml.safe_load(open('$YAML'))" 2>/dev/null && echo shellcrash-custom-yaml-ok || echo yaml-skip
custom_rules_b64=$(b64 '') save_custom_rules; apply_form $YAML
grep -q 'rrall-custom' $YAML && { echo FAIL-custom-clear; exit 1; } || grep -q 'RULE-SET,rrall-cn,' $YAML
unset custom_rules_b64; echo shellcrash-custom-ok

set +e; source $BASE/passwall/script/service.sh; set -e
PLUGIN_DIR=$EXT_PLUGIN_INSTALL_DIR/passwall; CONFIG_DIR=$EXT_PLUGIN_CONFIG_DIR/passwall; LOG_DIR=$EXT_PLUGIN_LOG_DIR/passwall
CONFIG_FILE=$CONFIG_DIR/config.sh; JSON=$CONFIG_DIR/config.json; PID_FILE=$LOG_DIR/pid; LOG_FILE=$LOG_DIR/log
CUSTOM_FILE=$CONFIG_DIR/custom-rules.txt
load_config
SERVER=example.com; UUID=11111111-2222-3333-4444-555555555555; NODE_TYPE=vless; RULESET=meta; ADS=no; SOURCE=manual
custom_rules_b64=$(b64 "$CUSTOM") save_custom_rules
gen_manual
python3 - <<PY
import json
d=json.load(open('$JSON')); rules=d['route']['rules']
assert rules[1]=={'domain':['example.com'],'outbound':'proxy'}, rules[1]
assert {'domain_suffix':['.example.com'],'outbound':'proxy'} in rules
assert {'domain_keyword':['tracker'],'action':'reject'} in rules
assert {'ip_cidr':['203.0.113.0/24'],'outbound':'direct'} in rules
assert {'ip_cidr':['2001:db8::/32'],'outbound':'proxy'} in rules
print('passwall-custom-manual-ok')
PY
# 订阅模式：注入 route.rules（不是 dns.rules），改规则重生成不重复，清空恢复原样
cat > $CONFIG_DIR/subsrc.json <<'JSON'
{
  "dns": {"servers": [{"type": "udp", "tag": "dns-direct", "server": "223.5.5.5"}],
          "rules": [{"server": "dns-direct"}]},
  "inbounds": [{"type": "mixed", "tag": "mixed-in", "listen": "0.0.0.0", "listen_port": 7890}],
  "outbounds": [{"type": "selector", "tag": "proxy", "outbounds": ["direct"]},
                {"type": "direct", "tag": "direct"}],
  "route": {"rules": [
      {"ip_is_private": true, "outbound": "direct"}
    ], "final": "proxy"},
  "experimental": {"clash_api": {"external_controller": "0.0.0.0:9090", "default_mode": "rule"}}
}
JSON
SOURCE=subscription; TRANS=off; MODE=rule; PORT=7894; PANEL_PORT=9094
SUB_URL="file://$CONFIG_DIR/subsrc.json"; save_config; fetch_config
python3 - <<PY
import json
d=json.load(open('$JSON'))
assert d['dns']['rules']==[{'server':'dns-direct'}], d['dns']['rules']
assert d['route']['rules'][0]=={'domain':['example.com'],'outbound':'proxy'}, d['route']['rules']
print('passwall-custom-sub-ok')
PY
custom_rules_b64=$(b64 'DOMAIN,only.example,DIRECT') save_custom_rules
apply_custom_subscription
grep -q 'only.example' $JSON && ! grep -q 'example.com' $JSON || { echo FAIL-custom-sub-replace; exit 1; }
custom_rules_b64=$(b64 '') save_custom_rules
apply_custom_subscription
grep -q 'only.example' $JSON && { echo FAIL-custom-sub-clear; exit 1; } || grep -q 'ip_is_private' $JSON
custom_rules_b64=$(b64 'IP-CIDR,999.1.1.0/24,DIRECT') save_custom_rules 2>/dev/null \
  && { echo FAIL-custom-ip; exit 1; } || echo passwall-custom-invalid-ok
unset custom_rules_b64
echo ALL-OK
