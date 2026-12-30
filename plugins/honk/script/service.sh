#!/bin/bash /etc/ikcommon
PLUGIN_NAME="honk"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=0; AUTOSTART=no; OPT=""; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "honk" "/proc/$pid/cmdline" 2>/dev/null
}
show() { Show __json_result__; }

# --- form <-> config.dae sync helpers ---
cfg_get() { # cfg_get <key> <file> : first uncommented "key: value"
    sed -n "s/^[[:space:]]*$1:[[:space:]]*//p" "$2" 2>/dev/null | head -1 | awk '{print $1}'
}
# set_key <file> <key> <value> <comment:0|1> : replace (un)commented key line,
# else insert at top of global { } block
set_key() {
    local f=$1 k=$2 v=$3 c=""
    [ "$4" = "1" ] && c="#"
    if grep -q "^[[:space:]]*#\{0,1\}[[:space:]]*$k:" "$f"; then
        sed -i "s|^\([[:space:]]*\)#\{0,1\}[[:space:]]*$k:.*|\1${c}$k: $v|" "$f"
    else
        awk -v line="    ${c}$k: $v" '{print} !done && /^global[[:space:]]*\{/ {print line; done=1}' "$f" > "$f.awk" && mv "$f.awk" "$f"
    fi
}
brace_ok() { # crude { } balance, comments stripped
    awk '{sub(/#.*/,""); n+=gsub(/\{/,"{"); n-=gsub(/\}/,"}")} END{exit (n==0)?0:1}' "$1"
}

__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART opt=$OPT
    local mode=direct iface="" dial_mode=domain log_level=info backend=tun tun_name=honk0 _v
    if [ -f "$CONFIG_DIR/config.dae" ]; then
        _v=$(cfg_get fallback "$CONFIG_DIR/config.dae"); case "$_v" in direct|proxy) mode=$_v;; esac
        iface=$(cfg_get lan_interface "$CONFIG_DIR/config.dae")
        _v=$(cfg_get dial_mode "$CONFIG_DIR/config.dae"); case "$_v" in domain|domain+|ip) dial_mode=$_v;; esac
        _v=$(cfg_get log_level "$CONFIG_DIR/config.dae"); case "$_v" in trace|debug|info|warn|error) log_level=$_v;; esac
        _v=$(cfg_get tproxy_port "$CONFIG_DIR/config.dae"); case "$_v" in ''|*[!0-9]*) ;; *) port=$_v;; esac
        _v=$(cfg_get name "$CONFIG_DIR/config.dae"); [ -n "$_v" ] && tun_name=$_v
    fi
    local config_b64=$(base64 < "$CONFIG_DIR/config.dae" 2>/dev/null | tr -d "\n")
    local log_b64=$(tail -n 50 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ mode:str
    json_append __json_result__ iface:str
    json_append __json_result__ dial_mode:str
    json_append __json_result__ log_level:str
    json_append __json_result__ backend:str
    json_append __json_result__ tun_name:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    return 0
}
set_config() {
    load_config
    mode=${mode:-direct}; dial_mode=${dial_mode:-domain}; log_level=${log_level:-info}
    backend=${backend:-tun}; tun_name=${tun_name:-honk0}
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$backend" in
        tun) ;;
        tc) echo "TC 后端需内核 6.12+，爱快 5.10 不可用，未保存（请用 TUN）"; return 1;;
        *) echo "后端模式不合法"; return 1;;
    esac
    case "$mode" in direct|proxy) ;; *) echo "fallback 模式不合法"; return 1;; esac
    case "$dial_mode" in domain|domain+|ip) ;; *) echo "dial_mode 不合法"; return 1;; esac
    case "$log_level" in trace|debug|info|warn|error) ;; *) echo "日志级别不合法"; return 1;; esac
    case "$tun_name" in ''|*[!A-Za-z0-9_.-]*) echo "TUN 接口名不合法"; return 1;; esac
    [ "${#tun_name}" -le 15 ] || { echo "TUN 接口名过长（≤15）"; return 1; }
    case "$opt" in *"'"*|*";"*|*"\$"*|*'`'*|*"|"*|*"&"*) echo "参数含非法字符"; return 1;; esac
    [ -n "$config_b64" ] || { echo "配置文本为空，未保存"; return 1; }
    mkdir -p "$CONFIG_DIR" "$LOG_DIR"; umask 077
    local tmp="$CONFIG_DIR/.config.tmp.dae"
    printf %s "$config_b64" | base64 -d > "$tmp" 2>/dev/null || { echo "配置解码失败，未保存"; rm -f "$tmp"; return 1; }
    [ -s "$tmp" ] || { echo "配置文本为空，未保存"; rm -f "$tmp"; return 1; }
    # structural validation (honk has no validate command): failure = no落盘
    grep -q '^[[:space:]]*fallback:' "$tmp" || { echo "配置缺少 routing fallback，未保存"; rm -f "$tmp"; return 1; }
    grep -q '^datapath' "$tmp" && grep -q '^[[:space:]]*tun[[:space:]]*{' "$tmp" || \
        { echo "配置缺少 datapath.tun（删掉即 TC，爱快必失败），未保存"; rm -f "$tmp"; return 1; }
    brace_ok "$tmp" || { echo "配置括号不配平，未保存"; rm -f "$tmp"; return 1; }
    # form fields win over text
    sed -i "s|^\([[:space:]]*fallback:\)[[:space:]]*[^[:space:]]*|\1 $mode|" "$tmp"
    set_key "$tmp" dial_mode "$dial_mode" 0
    set_key "$tmp" log_level "$log_level" 0
    awk -v n="$tun_name" 'BEGIN{d=0} !d && /^[[:space:]]*name:/ {sub(/name:[[:space:]]*[^[:space:]]+/, "name: " n); d=1} {print}' "$tmp" > "$tmp.awk" && mv "$tmp.awk" "$tmp"
    chmod 600 "$tmp"
    mv "$tmp" "$CONFIG_DIR/config.dae"; chmod 600 "$CONFIG_DIR/config.dae"
    PORT=$port; AUTOSTART=$autostart; OPT=$opt
    save_config
    return 0
}
asset_dir() {
    if [ -f "$CONFIG_DIR/geoip.dat" ] || [ -f "$CONFIG_DIR/geosite.dat" ]; then
        echo "$CONFIG_DIR"
    else
        echo "$PLUGIN_DIR/bin"
    fi
}
start() {
    load_config
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/honk-core" ] || { echo "二进制不存在"; return 1; }
    [ -s "$CONFIG_DIR/config.dae" ] || { echo "配置为空，请先保存配置"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR/data"
    chmod 600 "$CONFIG_DIR/config.dae" 2>/dev/null
    export DAE_LOCATION_ASSET="$(asset_dir)"
    echo "[honk] $(date '+%Y-%m-%d %H:%M:%S') 启动，内核 $(uname -r)（TC需6.12+，默认示例用TUN），geo目录 $DAE_LOCATION_ASSET" >>"$LOG_FILE"
    [ -e /dev/net/tun ] || echo "[honk] ⚠ 无 /dev/net/tun，TUN 后端无法启动" >>"$LOG_FILE"
    local rpf=$(cat /proc/sys/net/ipv4/conf/all/rp_filter 2>/dev/null)
    [ "$rpf" = "1" ] && echo "[honk] ⚠ rp_filter=1，honk TUN 会拒绝启动（需改为 0 或 2，本插件不自动改）" >>"$LOG_FILE"
    # daemon fully detached from the Action/call pipe; $OPT = extra args
    "$PLUGIN_DIR/bin/honk-core" -c "$CONFIG_DIR/config.dae" --data-dir "$CONFIG_DIR/data" $OPT </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 2
    is_running || { rm -f "$PID_FILE"; echo "启动失败（内核/TUN/rp_filter/配置错误等），见日志；若断网立即停止并重启路由器恢复"; return 1; }
    return 0
}
stop() {
    if is_running; then
        kill "$(cat "$PID_FILE")" 2>/dev/null
        sleep 2
        is_running && kill -9 "$(cat "$PID_FILE")" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    return 0
}
restart() { stop; start; }
