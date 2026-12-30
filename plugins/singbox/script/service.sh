#!/bin/bash /etc/ikcommon
PLUGIN_NAME="singbox"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"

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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "sing-box" "/proc/$pid/cmdline" 2>/dev/null
}
show() { Show __json_result__; }

load_config() {
    PORT=7891; AUTOSTART=no; OPT=""
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf "PORT=%s\nAUTOSTART=%s\nOPT='%s'\n" "$PORT" "$AUTOSTART" "$OPT" > "$CONFIG_FILE"
    chmod 600 "$CONFIG_FILE"
}

__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART opt=$OPT
    local config_b64=$(base64 < "$CONFIG_DIR/config.json" 2>/dev/null | tr -d "\n")
    local log_b64=$(tail -n 30 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    local extra="混合端口 $PORT，面板 http://$ip:9091/ui（zashboard，Clash API）"
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ extra:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    return 0
}

set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$opt" in *[!A-Za-z0-9._-]*) echo "secret 只允许字母数字 . _ -"; return 1;; esac
    if [ -n "$opt" ] && [ "${#opt}" -lt 8 ]; then echo "secret 至少 8 位（或留空用配置里的 secret）"; return 1; fi
    mkdir -p "$CONFIG_DIR" "$LOG_DIR"
    ln -sfn "$PLUGIN_DIR/ui" "$CONFIG_DIR/ui"
    if [ -n "$config_b64" ]; then
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/.config.json.tmp" 2>/dev/null || { echo "配置解码失败"; return 1; }
        chmod 600 "$CONFIG_DIR/.config.json.tmp"
        if ! "$PLUGIN_DIR/bin/sing-box" check -D "$CONFIG_DIR" -c "$CONFIG_DIR/.config.json.tmp" >"$LOG_DIR/check.log" 2>&1; then
            echo "sing-box check 校验不通过，未保存（详情见日志目录 check.log）"
            rm -f "$CONFIG_DIR/.config.json.tmp"; return 1
        fi
        mv "$CONFIG_DIR/.config.json.tmp" "$CONFIG_DIR/config.json"
        chmod 600 "$CONFIG_DIR/config.json"
    fi
    PORT=$port; AUTOSTART=$autostart; OPT=$opt
    save_config
    return 0
}

# Runtime copy: bind LAN only (0.0.0.0 -> LAN IP), point external_ui at the
# bundled zashboard, inject OPT as clash_api secret when set. The user's
# config.json itself is never rewritten.
make_runtime() {
    local lan=$(lan_ip)
    [ -n "$lan" ] || { echo "未找到 LAN 地址"; return 1; }
    [ -f "$CONFIG_DIR/config.json" ] || { echo "config.json 不存在，请先保存配置"; return 1; }
    ln -sfn "$PLUGIN_DIR/ui" "$CONFIG_DIR/ui"
    sed -e "s/\"listen\"[[:space:]]*:[[:space:]]*\"0\.0\.0\.0\"/\"listen\": \"$lan\"/g" \
        -e "s/\"external_controller\"[[:space:]]*:[[:space:]]*\"0\.0\.0\.0:\([0-9][0-9]*\)\"/\"external_controller\": \"$lan:\1\"/g" \
        -e "s|\"external_ui\"[[:space:]]*:[[:space:]]*\"ui\"|\"external_ui\": \"$PLUGIN_DIR/ui\"|g" \
        "$CONFIG_DIR/config.json" > "$CONFIG_DIR/.runtime.json" || return 1
    if [ -n "$OPT" ]; then
        grep -q '"secret"' "$CONFIG_DIR/.runtime.json" || { echo "已填 secret，但 config.json 里没有 secret 字段，请在 clash_api 里加 \"secret\": \"\""; return 1; }
        sed -i "s/\"secret\"[[:space:]]*:[[:space:]]*\"[^\"]*\"/\"secret\": \"$OPT\"/g" "$CONFIG_DIR/.runtime.json" || return 1
    fi
    chmod 600 "$CONFIG_DIR/.runtime.json"
    "$PLUGIN_DIR/bin/sing-box" check -D "$CONFIG_DIR" -c "$CONFIG_DIR/.runtime.json" >"$LOG_DIR/check.log" 2>&1 || { echo "sing-box check 校验不通过，见日志目录 check.log"; return 1; }
    return 0
}

start() {
    load_config
    is_running && return 0
    [ -x "$PLUGIN_DIR/bin/sing-box" ] || { echo "二进制不存在"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    make_runtime || return 1
    "$PLUGIN_DIR/bin/sing-box" run -D "$CONFIG_DIR" -c "$CONFIG_DIR/.runtime.json" </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 2
    is_running || { echo "启动失败，见日志 $LOG_FILE"; return 1; }
    return 0
}
stop() {
    if is_running; then
        kill "$(cat "$PID_FILE")" 2>/dev/null
        sleep 1
        is_running && kill -9 "$(cat "$PID_FILE")" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    return 0
}
restart() { stop; start; }
