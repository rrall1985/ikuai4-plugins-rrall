#!/bin/bash /etc/ikcommon
PLUGIN_NAME="fakesip"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=0; AUTOSTART=no; OPT="wan1"; MODE=out; IPVER=4; TTL=0; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf "PORT=%s\nAUTOSTART=%s\nOPT='%s'\nMODE=%s\nIPVER=%s\nTTL=%s\n" \
        "$PORT" "$AUTOSTART" "$OPT" "$MODE" "$IPVER" "$TTL" > "$CONFIG_FILE.tmp"
    chmod 600 "$CONFIG_FILE.tmp" && mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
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
show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART opt=$OPT mode=${MODE:-out} ipver=${IPVER:-4} ttl=${TTL:-0}
    local config_b64=$(base64 2>/dev/null < "$CONFIG_DIR/list.txt" | tr -d "\n")
    local log_b64=$(tail -n 30 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ mode:str
    json_append __json_result__ ipver:str
    json_append __json_result__ ttl:int
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    return 0
}
set_config() {
    load_config
    mode=${mode:-out}; ipver=${ipver:-4}; ttl=${ttl:-0}
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$opt" in ''|*[!A-Za-z0-9_.-]*) echo "工作网卡不合法"; return 1;; esac
    [ "${#opt}" -le 15 ] || { echo "接口名过长（≤15）"; return 1; }
    case "$mode" in out|in|both) ;; *) echo "处理方向不合法"; return 1;; esac
    case "$ipver" in 4|6|46) ;; *) echo "IP 版本不合法"; return 1;; esac
    case "$ttl" in ''|*[!0-9]*) echo "TTL 不合法"; return 1;; esac
    [ "$ttl" -le 255 ] || { echo "TTL 须为 0-255"; return 1; }
    PORT=0; AUTOSTART=$autostart; OPT=$opt; MODE=$mode; IPVER=$ipver; TTL=$ttl
    save_config
    return 0
}
start() {
    load_config
    is_running && return 0
    [ -n "$OPT" ] || { echo "请先填写参数并保存"; return 1; }
    local LAN_IP=$(lan_ip)
    [ -n "$LAN_IP" ] || { echo "未找到 LAN 地址"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR PORT OPT LAN_IP
    # -z: iptables instead of nft (iKuai has no nftables)
    local args="-z"
    if [ "$OPT" = "all" ]; then args="$args -a"; else args="$args -i $OPT"; fi
    case "$MODE" in in) args="$args -0";; both) args="$args -0 -1";; *) args="$args -1";; esac
    case "$IPVER" in 6) args="$args -6";; 46) args="$args -4 -6";; *) args="$args -4";; esac
    [ "${TTL:-0}" -gt 0 ] 2>/dev/null && args="$args -t $TTL"
    ( "$PLUGIN_DIR/bin/fakesip" $args ) </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 1
    is_running || { echo "启动失败，见日志 $LOG_FILE"; return 1; }
    return 0
}
stop() {
    :
    if is_running; then
        kill "$(cat "$PID_FILE")" 2>/dev/null
        sleep 1
        is_running && kill -9 "$(cat "$PID_FILE")" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    return 0
}
restart() { stop; start; }
