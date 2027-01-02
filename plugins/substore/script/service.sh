#!/bin/bash /etc/ikcommon
PLUGIN_NAME="substore"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=3001; AUTOSTART=no; BACKEND_PATH=""; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
save_config() { mkdir -p "$CONFIG_DIR"; umask 077; printf "PORT=%s\nAUTOSTART=%s\nBACKEND_PATH='%s'\n" "$PORT" "$AUTOSTART" "$BACKEND_PATH" > "$CONFIG_FILE"; chmod 600 "$CONFIG_FILE"; }
lan_ip() { for dev in lan1 br-lan eth0; do ip=$(ip -4 addr show dev "$dev" 2>/dev/null | awk '/inet /{sub(/\/.*/,"",$2); print $2; exit}'); [ -n "$ip" ] && { echo "$ip"; return; }; done; ip -4 addr show scope global 2>/dev/null | awk '/inet /{sub(/\/.*/,"",$2); print $2; exit}'; }
is_running() { [ -f "$PID_FILE" ] || return 1; pid=$(cat "$PID_FILE" 2>/dev/null); [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; }
show() { Show __json_result__; }
__show_data() {
    load_config; running=no; is_running && running=yes; ip=$(lan_ip)
    node_ready=no; [ -x "$PLUGIN_DIR/bin/node" ] && [ -x "$PLUGIN_DIR/bin/ld-musl-x86_64.so.1" ] && [ -f "$PLUGIN_DIR/bin/lib/libstdc++.so.6" ] && [ -f "$PLUGIN_DIR/bin/sub-store.bundle.js" ] && node_ready=yes
    port=$PORT; autostart=$AUTOSTART; backend_path=$BACKEND_PATH
    log_b64=$(tail -n 30 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ node_ready:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ backend_path:str
    json_append __json_result__ ip:str
    json_append __json_result__ log_b64:str
    return 0
}
set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$backend_path" in *[!A-Za-z0-9_-]*) echo "后端路径只能含字母数字下划线连字符"; return 1;; esac
    [ "${#backend_path}" -ge 12 ] || { echo "后端路径至少 12 位"; return 1; }
    PORT=$port; AUTOSTART=$autostart; BACKEND_PATH=$backend_path; save_config; return 0
}
fetch_components() {
    mkdir -p "$LOG_DIR"
    echo "$(date '+%F %T') 开始下载/修复组件（镜像优先）" >>"$LOG_FILE"
    LOG_DIR="$LOG_DIR" bash "$PLUGIN_DIR/script/fetch-binary.sh" "$PLUGIN_DIR" "$PLUGIN_DIR/script/download-manifest.sh" >>"$LOG_FILE" 2>&1 || { echo "组件下载失败，见日志（检查网络/飞牛镜像后重试）"; return 1; }
    [ -x "$PLUGIN_DIR/bin/node" ] || { echo "Node 仍缺失，见日志"; return 1; }
    [ -x "$PLUGIN_DIR/bin/ld-musl-x86_64.so.1" ] || { echo "musl loader 缺失，请升级插件到 1.0.2+（ipk 内置）"; return 1; }
    echo "$(date '+%F %T') 组件就绪" >>"$LOG_FILE"
    return 0
}
start() {
    load_config; is_running && return 0
    if [ ! -x "$PLUGIN_DIR/bin/node" ] || [ ! -f "$PLUGIN_DIR/bin/sub-store.bundle.js" ]; then
        fetch_components || return 1
    fi
    [ -f "$PLUGIN_DIR/bin/sub-store.bundle.js" ] || { echo "后端不存在"; return 1; }
    # iKuai is uClibc: no /lib/ld-musl-x86_64.so.1, musl Node execs ENOENT.
    # Start Node through the bundled Alpine musl loader + libs (1.0.2+).
    [ -x "$PLUGIN_DIR/bin/ld-musl-x86_64.so.1" ] || { echo "musl loader 缺失，请升级插件到 1.0.2+"; return 1; }
    [ -n "$BACKEND_PATH" ] || { echo "后端路径未设置"; return 1; }
    LAN_IP=$(lan_ip); [ -n "$LAN_IP" ] || { echo "未找到 LAN 地址"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR/data"
    SUB_STORE_BACKEND_MERGE=true \
    SUB_STORE_BACKEND_API_PORT=$PORT SUB_STORE_BACKEND_API_HOST=$LAN_IP \
    SUB_STORE_FRONTEND_PATH="$PLUGIN_DIR/frontend" \
    SUB_STORE_FRONTEND_BACKEND_PATH="/$BACKEND_PATH" \
    SUB_STORE_DATA_BASE_PATH="$CONFIG_DIR/data" \
    SUB_STORE_CORS_ALLOWED_ORIGINS="http://$LAN_IP:$PORT" \
    "$PLUGIN_DIR/bin/ld-musl-x86_64.so.1" --library-path "$PLUGIN_DIR/bin/lib" "$PLUGIN_DIR/bin/node" "$PLUGIN_DIR/bin/sub-store.bundle.js" </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    n=0; while [ $n -lt 4 ]; do sleep 1; is_running || break; n=$((n+1)); done
    is_running || { echo "启动失败，见日志 $LOG_FILE"; tail -n 5 "$LOG_FILE" 2>/dev/null; return 1; }
    return 0
}
stop() { if is_running; then kill "$(cat "$PID_FILE")" 2>/dev/null; sleep 1; is_running && kill -9 "$(cat "$PID_FILE")" 2>/dev/null; fi; rm -f "$PID_FILE"; return 0; }
restart() { stop; start; }
