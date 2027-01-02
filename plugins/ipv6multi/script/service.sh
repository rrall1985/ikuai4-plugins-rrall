#!/bin/bash /etc/ikcommon
PLUGIN_NAME="ipv6multi"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=0; AUTOSTART=no; OPT="lan1"; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf "PORT=%s\nAUTOSTART=%s\nOPT='%s'\n" "$PORT" "$AUTOSTART" "$OPT" > "$CONFIG_FILE"
    chmod 600 "$CONFIG_FILE"
}
lan_ip() {
    local ip=""
    for dev in lan1 br-lan eth0; do
        ip=$(ip -4 addr show dev "$dev" 2>/dev/null | awk '/inet /{sub(/\/.*/,"",$2); print $2; exit}')
        [ -n "$ip" ] && { echo "$ip"; return; }
    done
    ip -4 addr show scope global 2>/dev/null | awk '/inet /{sub(/\/.*/,"",$2); print $2; exit}'
}
is_running() {
    [ -f "$PID_FILE" ] || return 1
    local pid=$(cat "$PID_FILE" 2>/dev/null)
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

iface_exists() {
    if command -v timeout >/dev/null 2>&1; then timeout 3 ip link show dev "$1" >/dev/null 2>&1
    else ip link show dev "$1" >/dev/null 2>&1; fi
}
valid_iface_name() {
    case "$1" in ''|*[!A-Za-z0-9._-]*) return 1;; esac
    [ "${#1}" -le 15 ]
}
# FW6_ALLOW item: port/tcp|udp, port 1-65535 no leading zero
valid_fw6_allow_token() {
    local port=${1%%/*} proto=${1#*/}
    case "$1" in */*) ;; *) return 1;; esac
    case "$proto" in tcp|TCP|udp|UDP) ;; *) return 1;; esac
    case "$port" in ''|*[!0-9]*|0*) return 1;; esac
    [ "${#port}" -le 5 ] && [ "$port" -ge 1 ] && [ "$port" -le 65535 ]
}
# validate list.txt content; echo error and return 1 on bad input (no落盘)
validate_list() {
    local f="$1" line key val mode="" ra="" pd="" lan="" wans="" primary="" fw6="" fw6_allow="" seen=" "
    while IFS= read -r line || [ -n "$line" ]; do
        line=$(printf %s "$line" | tr -d '\r')
        case "$line" in ''|'#'*) continue;; esac
        case "$line" in *=*) ;; *) echo "配置行格式错误（缺少=）: $line"; return 1;; esac
        key=${line%%=*}; val=${line#*=}
        case "$key" in
            LAN_IFACE|WAN_IFACES|MODE|PRIMARY|RA|PD|FW6|FW6_ALLOW)
                case "$seen" in *" $key "*) echo "配置项重复: $key"; return 1;; esac
                seen="$seen$key "
                ;;
            DEVICE) ;;
            *) echo "未知配置项: $key"; return 1;;
        esac
        case "$key" in
            LAN_IFACE) lan=$val;;
            WAN_IFACES) wans=$val;;
            MODE) mode=$val;;
            PRIMARY) primary=$val;;
            RA) ra=$val;;
            PD) pd=$val;;
            FW6) fw6=$val;;
            FW6_ALLOW) fw6_allow=$val;;
            DEVICE)
                local mac wiface extra
                set -- $val; mac=$1; wiface=$2; extra=$3
                [ -n "$mac" ] && [ -n "$wiface" ] && [ -z "$extra" ] || { echo "DEVICE 格式应为: DEVICE=MAC WAN接口名"; return 1; }
                echo "$mac" | grep -qiE '^([0-9a-f]{2}:){5}[0-9a-f]{2}$' || { echo "MAC 地址格式错误: $mac"; return 1; }
                valid_iface_name "$wiface" || { echo "DEVICE 接口名不合法: $wiface"; return 1; }
                # WAN iface may be temporarily absent (disabled dial line);
                # keep it in config, it is picked up again when it returns.
                # Rejecting here made every save (e.g. toggling autostart)
                # fail while a disabled line was still listed.
                ;;
        esac
    done < "$f"
    case "${mode:-balance}" in balance|primary|device) ;; *) echo "模式不合法（balance/primary/device）: $mode"; return 1;; esac
    case "${ra:-on}" in on|off) ;; *) echo "RA 应为 on/off: $ra"; return 1;; esac
    case "${pd:-on}" in on|off) ;; *) echo "PD 应为 on/off: $pd"; return 1;; esac
    # FW6 missing/empty = on (old config upgrades with firewall on)
    case "${fw6:-on}" in on|off) ;; *) echo "FW6（IPv6防火墙）应为 on/off: $fw6"; return 1;; esac
    if [ -n "$fw6_allow" ]; then
        local tok n=0 oldifs=$IFS stripped=$(printf %s "$fw6_allow" | tr -d ' \t\r')
        case "$stripped" in ,*|*,|*,,*) echo "FW6_ALLOW 格式错误: 有空项（逗号分隔 端口/tcp|udp，如 51820/udp,28081/tcp）"; return 1;; esac
        set -f; IFS=,
        for tok in $fw6_allow; do
            IFS=$oldifs
            tok=$(printf %s "$tok" | tr -d ' \t\r')
            n=$((n+1))
            if [ "$n" -gt 32 ]; then set +f; echo "FW6_ALLOW 放行项过多（最多32项）"; return 1; fi
            valid_fw6_allow_token "$tok" || { set +f; echo "FW6_ALLOW 格式错误: ${tok:-(空项)}（应为 端口/tcp 或 端口/udp，逗号分隔，如 51820/udp,28081/tcp；端口1-65535）"; return 1; }
            IFS=,
        done
        IFS=$oldifs; set +f
    fi
    [ -n "$lan" ] || lan=lan1
    valid_iface_name "$lan" || { echo "LAN 接口名不合法: $lan"; return 1; }
    iface_exists "$lan" || { echo "LAN 接口不存在: $lan（请从下拉选择）"; return 1; }
    if [ -n "$wans" ]; then
        local w oldifs=$IFS
        IFS=,
        for w in $wans; do
            IFS=$oldifs
            valid_iface_name "$w" || { echo "WAN 接口名不合法: $w"; return 1; }
            # absent WAN (disabled dial line, e.g. adsl2_wan4) is allowed:
            # collect/start_pd skip missing ifaces and rejoin when it returns
            IFS=,
        done
        IFS=$oldifs
    fi
    if [ -n "$primary" ]; then
        valid_iface_name "$primary" || { echo "主线接口名不合法: $primary"; return 1; }
        if [ -n "$wans" ]; then
            case ",$wans," in *",$primary,"*) ;; *) echo "主线 $primary 不在已选 WAN 列表中"; return 1;; esac
        fi
    fi
    if [ "$mode" = "primary" ] && [ -z "$primary" ] && [ -z "$wans" ]; then
        echo "主备模式请至少选择 WAN 接口或指定主线"; return 1
    fi
    return 0
}
# list interfaces for form dropdowns: name|kind|global-v6-addr-or--
list_ifaces() {
    local dev kind addr
    ip -o link show 2>/dev/null | awk -F': ' '{print $2}' | cut -d@ -f1 | while read -r dev; do
        [ -n "$dev" ] && [ "$dev" != "lo" ] || continue
        case "$dev" in
            pppoe*|wan*|adsl*) kind=wan;;
            lan*|br-*|eth*) kind=lan;;
            *) kind=other;;
        esac
        addr=$(ip -6 addr show dev "$dev" scope global 2>/dev/null | awk '/inet6 /{sub(/\/.*/,"",$2); print $2; exit}')
        echo "$dev|$kind|${addr:--}"
    done
}

show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART opt=$OPT
    local config_b64=$(base64 2>/dev/null < "$CONFIG_DIR/list.txt" | tr -d "\n")
    local log_b64=$({ export PLUGIN_DIR CONFIG_DIR LOG_DIR
        if command -v timeout >/dev/null 2>&1; then timeout 10 /bin/bash "$PLUGIN_DIR/script/apply.sh" status 2>/dev/null || echo "（状态查询超时10秒，已跳过；守护/ip6tables 可能繁忙，稍后刷新）"
        else /bin/bash "$PLUGIN_DIR/script/apply.sh" status 2>/dev/null; fi
        echo "--- 日志 ---"; tail -n 30 "$LOG_FILE" 2>/dev/null; } | base64 | tr -d "\n")
    local ifaces_b64=$(list_ifaces | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    json_append __json_result__ ifaces_b64:str
    return 0
}
set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$opt" in *"'"*|*";"*|*"\$"*|*'`'*) echo "参数含非法字符"; return 1;; esac
    case "$opt" in ''|*[!A-Za-z0-9._-]*) echo "LAN 接口名不合法"; return 1;; esac
    [ "${#opt}" -le 15 ] || { echo "LAN 接口名过长"; return 1; }
    if [ -n "${config_b64+x}" ]; then
        mkdir -p "$CONFIG_DIR"; umask 077
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/.list.txt.tmp" 2>/dev/null || { rm -f "$CONFIG_DIR/.list.txt.tmp"; echo "配置解码失败"; return 1; }
        chmod 600 "$CONFIG_DIR/.list.txt.tmp"
        local verr
        verr=$(validate_list "$CONFIG_DIR/.list.txt.tmp") || { rm -f "$CONFIG_DIR/.list.txt.tmp"; echo "${verr:-配置校验失败}"; return 1; }
        mv -f "$CONFIG_DIR/.list.txt.tmp" "$CONFIG_DIR/list.txt"
    fi
    PORT=$port; AUTOSTART=$autostart; OPT=$opt
    save_config
    return 0
}
apply_now() {
    load_config
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR OPT
    /bin/bash "$PLUGIN_DIR/script/apply.sh" apply >>"$LOG_FILE" 2>&1
    return $?
}
clear_rules() {
    load_config
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR OPT
    /bin/bash "$PLUGIN_DIR/script/apply.sh" clear >>"$LOG_FILE" 2>&1
    return $?
}
start() {
    load_config
    is_running && return 0
    grep -qvE '^[[:space:]]*(#|$)' "$CONFIG_DIR/list.txt" 2>/dev/null || { echo "请先填写设备列表并保存"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR PORT OPT
    # setsid + close inherited fds: a daemon holding the /Action/call pipe
    # makes the web page spin forever (same fix as ikuaimcp/wol).
    if command -v setsid >/dev/null 2>&1; then
        setsid /bin/bash "$PLUGIN_DIR/script/apply.sh" daemon </dev/null >>"$LOG_FILE" 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- &
    else
        /bin/bash "$PLUGIN_DIR/script/apply.sh" daemon </dev/null >>"$LOG_FILE" 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- &
    fi
    echo $! > "$PID_FILE"
    sleep 1
    if ! is_running; then
        # setsid may fork: $! is then not the daemon; look it up by name
        local pid=$(pgrep -f "ipv6multi/script/apply\.sh daemon" 2>/dev/null | head -n 1)
        case "$pid" in ''|*[!0-9]*) echo "启动失败，见日志 $LOG_FILE"; return 1;; esac
        echo "$pid" > "$PID_FILE"
    fi
    return 0
}
stop() {
    if is_running; then
        local pid=$(cat "$PID_FILE")
        kill "$pid" 2>/dev/null
        sleep 1
        is_running && kill -9 "$pid" 2>/dev/null
    fi
    # orphan daemon from older versions (pidfile dead but loop still running
    # and reapplying every 20s): kill by exact script+arg pattern only
    if command -v pkill >/dev/null 2>&1; then
        pkill -f "ipv6multi/script/apply\.sh daemon" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    load_config
    export PLUGIN_DIR CONFIG_DIR LOG_DIR OPT
    /bin/bash "$PLUGIN_DIR/script/apply.sh" clear >>"$LOG_FILE" 2>&1
    return 0
}
restart() { stop; start; }
