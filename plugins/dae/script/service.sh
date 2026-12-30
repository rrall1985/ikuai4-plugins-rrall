#!/bin/bash /etc/ikcommon
PLUGIN_NAME="dae"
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "dae" "/proc/$pid/cmdline" 2>/dev/null
}
show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART opt=$OPT
    local config_b64=$(base64 < "$CONFIG_DIR/config.dae" 2>/dev/null | tr -d "\n")
    local log_b64=$(tail -n 50 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    return 0
}
asset_dir() {
    if [ -f "$CONFIG_DIR/geoip.dat" ] || [ -f "$CONFIG_DIR/geosite.dat" ]; then
        echo "$CONFIG_DIR"
    else
        echo "$PLUGIN_DIR/bin"
    fi
}
set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$opt" in *"'"*|*";"*|*"\$"*|*'`'*) echo "参数含非法字符"; return 1;; esac
    if [ -n "$config_b64" ]; then
        mkdir -p "$CONFIG_DIR"; umask 077
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/.config.dae.tmp" 2>/dev/null || { echo "配置解码失败"; return 1; }
        mv "$CONFIG_DIR/.config.dae.tmp" "$CONFIG_DIR/config.dae"
        chmod 600 "$CONFIG_DIR/config.dae"
    fi
    PORT=$port; AUTOSTART=$autostart; OPT=$opt
    save_config
    # validate on save for visibility, but never block saving (kernel may differ)
    if [ -x "$PLUGIN_DIR/bin/dae" ]; then
        chmod 600 "$CONFIG_DIR/config.dae" 2>/dev/null
        mkdir -p "$LOG_DIR"
        echo "[dae] $(date '+%Y-%m-%d %H:%M:%S') 保存配置，校验结果如下：" >>"$LOG_FILE"
        DAE_LOCATION_ASSET="$(asset_dir)" "$PLUGIN_DIR/bin/dae" validate -c "$CONFIG_DIR/config.dae" >>"$LOG_FILE" 2>&1
        echo "[dae] validate exit=$?" >>"$LOG_FILE"
    fi
    return 0
}
kernel_warn() {
    local kver=$(uname -r) kmaj kmin rest
    kmaj=${kver%%.*}; rest=${kver#*.}; kmin=${rest%%.*}
    case "$kmaj$kmin" in *[!0-9]*) return 0;; esac
    if [ "$kmaj" -lt 5 ] || { [ "$kmaj" -eq 5 ] && [ "$kmin" -lt 17 ]; }; then
        echo "[dae] ⚠ 内核 $kver 低于官方最低 5.17（爱快 5.10.194 已知不满足），大概率启动失败" >>"$LOG_FILE"
    fi
}
start() {
    load_config
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/dae" ] || { echo "二进制不存在"; return 1; }
    [ -s "$CONFIG_DIR/config.dae" ] || { echo "配置为空，请先保存配置"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    chmod 600 "$CONFIG_DIR/config.dae" 2>/dev/null
    kernel_warn
    export DAE_LOCATION_ASSET="$(asset_dir)"
    echo "[dae] $(date '+%Y-%m-%d %H:%M:%S') 启动，内核 $(uname -r)，geo目录 $DAE_LOCATION_ASSET" >>"$LOG_FILE"
    "$PLUGIN_DIR/bin/dae" validate -c "$CONFIG_DIR/config.dae" >>"$LOG_FILE" 2>&1 || {
        echo "配置校验不通过，未启动，见日志"; return 1; }
    # daemon fully detached from the Action/call pipe; $OPT = extra args
    "$PLUGIN_DIR/bin/dae" run -c "$CONFIG_DIR/config.dae" --disable-pidfile --disable-sudo $OPT </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 2
    is_running || { rm -f "$PID_FILE"; echo "启动失败（内核不兼容/接口名错误等），见日志；若断网立即停止并重启路由器恢复"; return 1; }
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
