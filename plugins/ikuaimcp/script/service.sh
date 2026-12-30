#!/bin/bash /etc/ikcommon
PLUGIN_NAME="ikuaimcp"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=18088; AUTOSTART=no; WRITE=no; OPT=""; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf "PORT=%s\nAUTOSTART=%s\nWRITE=%s\nOPT='%s'\n" "$PORT" "$AUTOSTART" "$WRITE" "$OPT" > "$CONFIG_FILE.tmp.$$" && chmod 600 "$CONFIG_FILE.tmp.$$" && mv -f "$CONFIG_FILE.tmp.$$" "$CONFIG_FILE"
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
    local port=$PORT autostart=$AUTOSTART opt=$OPT write_ops=$WRITE
    local log_b64=$(tail -n 30 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ write_ops:str
    json_append __json_result__ ip:str
    json_append __json_result__ log_b64:str
    return 0
}
set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法，未保存"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口须为 1024-65535，未保存"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法，未保存"; return 1;; esac
    case "$write_ops" in yes|no) ;; *) echo "写操作开关不合法，未保存"; return 1;; esac
    [ -n "$opt" ] || { echo "访问令牌 Token 必填，未保存"; return 1; }
    case "$opt" in *[!A-Za-z0-9._-]*) echo "令牌只允许字母数字 . _ -，未保存"; return 1;; esac
    [ "${#opt}" -ge 12 ] || { echo "令牌至少 12 位，未保存"; return 1; }
    if [ "$write_ops" = "yes" ] && [ "${#opt}" -lt 16 ]; then
        echo "开启写操作时令牌至少 16 位，未保存"; return 1
    fi
    PORT=$port; AUTOSTART=$autostart; WRITE=$write_ops; OPT=$opt
    save_config
    return 0
}
start() {
    load_config
    is_running && return 0
    [ -n "$OPT" ] || { echo "请先填写访问令牌 Token 并保存"; return 1; }
    [ "${#OPT}" -ge 12 ] || { echo "令牌至少 12 位"; return 1; }
    local LAN_IP=$(lan_ip)
    [ -n "$LAN_IP" ] || { echo "未找到 LAN 地址"; return 1; }
    local SOCAT=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
    [ -x "$SOCAT" ] || { echo "未找到 socat"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR PORT OPT WRITE LAN_IP EXT_PLUGIN_LOG_DIR EXT_PLUGIN_CONFIG_DIR EXT_PLUGIN_INSTALL_DIR
    # setsid + 关闭继承 fd，避免 daemon 占住 Action/call 管道导致页面一直转圈
    if command -v setsid >/dev/null 2>&1; then
        setsid "$SOCAT" "TCP-LISTEN:$PORT,bind=$LAN_IP,reuseaddr,fork" "EXEC:$PLUGIN_DIR/script/handler.sh" </dev/null >>"$LOG_FILE" 2>&1 3>&- 4>&- 5>&- &
    else
        nohup "$SOCAT" "TCP-LISTEN:$PORT,bind=$LAN_IP,reuseaddr,fork" "EXEC:$PLUGIN_DIR/script/handler.sh" </dev/null >>"$LOG_FILE" 2>&1 3>&- 4>&- 5>&- &
    fi
    echo $! > "$PID_FILE"
    i=0
    while [ $i -lt 5 ]; do
        is_running || break
        (exec 3<>"/dev/tcp/$LAN_IP/$PORT") 2>/dev/null && { exec 3>&- 3<&-; return 0; }
        sleep 1; i=$((i+1))
    done
    is_running && kill "$(cat "$PID_FILE")" 2>/dev/null
    rm -f "$PID_FILE"
    echo "启动失败（端口 $PORT 未监听，可能被占用），见日志 $LOG_FILE"
    return 1
    return 0
}
stop() {
    if is_running; then
        local pid=$(cat "$PID_FILE")
        command -v pkill >/dev/null 2>&1 && pkill -P "$pid" 2>/dev/null
        kill "$pid" 2>/dev/null
        sleep 1
        is_running && kill -9 "$pid" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    return 0
}
restart() { stop; start; }
