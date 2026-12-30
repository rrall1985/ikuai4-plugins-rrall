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
    PORT=7891; PANEL_PORT=9091; AUTOSTART=no; OPT=""; UI=zashboard
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"; umask 077
    printf "PORT=%s\nPANEL_PORT=%s\nAUTOSTART=%s\nOPT='%s'\nUI=%s\n" "$PORT" "$PANEL_PORT" "$AUTOSTART" "$OPT" "$UI" > "$CONFIG_FILE.tmp"
    chmod 600 "$CONFIG_FILE.tmp" && mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
}

__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT panel_port=${PANEL_PORT:-9091} mode=rule log_level=info autostart=$AUTOSTART opt=$OPT ui=${UI:-zashboard}
    if [ -f "$CONFIG_DIR/config.json" ]; then
        local v
        v=$(sed -n 's/.*"listen_port"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$CONFIG_DIR/config.json" | head -1)
        [ -n "$v" ] && port=$v
        v=$(sed -n 's/.*"external_controller"[[:space:]]*:[[:space:]]*"[^"]*:\([0-9][0-9]*\)".*/\1/p' "$CONFIG_DIR/config.json" | head -1)
        [ -n "$v" ] && panel_port=$v
        v=$(sed -n 's/.*"default_mode"[[:space:]]*:[[:space:]]*"\([a-z]*\)".*/\1/p' "$CONFIG_DIR/config.json" | head -1)
        case "$v" in rule|global|direct) mode=$v;; esac
        v=$(sed -n 's/.*"level"[[:space:]]*:[[:space:]]*"\([a-z]*\)".*/\1/p' "$CONFIG_DIR/config.json" | head -1)
        case "$v" in trace|debug|info|warn|error|fatal|panic) log_level=$v;; esac
    fi
    local config_b64=$(base64 < "$CONFIG_DIR/config.json" 2>/dev/null | tr -d "\n")
    local log_b64=$(tail -n 30 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    local extra="混合端口 $port，面板 http://$ip:$panel_port/ui（$ui，Clash API）"
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ panel_port:int
    json_append __json_result__ mode:str
    json_append __json_result__ log_level:str
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ extra:str
    json_append __json_result__ ui:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    return 0
}

set_config() {
    load_config
    panel_port=${panel_port:-${PANEL_PORT:-9091}}; mode=${mode:-rule}; log_level=${log_level:-info}
    case "$port" in ''|*[!0-9]*) echo "混合端口不合法"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "混合端口不合法（1024-65535）"; return 1; }
    case "$panel_port" in ''|*[!0-9]*) echo "面板端口不合法"; return 1;; esac
    [ "$panel_port" -ge 1024 ] && [ "$panel_port" -le 65535 ] || { echo "面板端口不合法（1024-65535）"; return 1; }
    [ "$port" != "$panel_port" ] || { echo "混合端口与面板端口不能相同"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "${ui:-$UI}" in zashboard|metacubexd|yacd) ;; *) echo "面板 UI 不合法"; return 1;; esac
    case "$mode" in rule|global|direct) ;; *) echo "默认模式不合法"; return 1;; esac
    case "$log_level" in trace|debug|info|warn|error|fatal|panic) ;; *) echo "日志级别不合法"; return 1;; esac
    case "$opt" in *[!A-Za-z0-9._-]*) echo "secret 只允许字母数字 . _ -"; return 1;; esac
    if [ -n "$opt" ] && [ "${#opt}" -lt 8 ]; then echo "secret 至少 8 位（或留空用配置里的 secret）"; return 1; fi
    [ -n "$config_b64" ] || { echo "配置文本为空，未保存"; return 1; }
    mkdir -p "$CONFIG_DIR" "$LOG_DIR"; umask 077
    local tmp="$CONFIG_DIR/.config.json.tmp"
    printf %s "$config_b64" | base64 -d > "$tmp" 2>/dev/null || { echo "配置解码失败，未保存"; rm -f "$tmp"; return 1; }
    [ -s "$tmp" ] || { echo "配置文本为空，未保存"; rm -f "$tmp"; return 1; }
    # form fields win over text (first listen_port / external_controller /
    # default_mode / log level); missing keys are left to sing-box check
    awk -v p="$port" 'BEGIN{d=0} !d && /"listen_port"[[:space:]]*:/ {sub(/"listen_port"[[:space:]]*:[[:space:]]*[0-9]+/, "\"listen_port\": " p); d=1} {print}' "$tmp" > "$tmp.awk" && mv "$tmp.awk" "$tmp"
    sed -i "s|\(\"external_controller\"[[:space:]]*:[[:space:]]*\"[^\"]*:\)[0-9][0-9]*\(\"\)|\1$panel_port\2|" "$tmp"
    sed -i "s|\(\"default_mode\"[[:space:]]*:[[:space:]]*\"\)[^\"]*\(\"\)|\1$mode\2|" "$tmp"
    awk -v l="$log_level" 'BEGIN{d=0} !d && /"level"[[:space:]]*:/ {sub(/"level"[[:space:]]*:[[:space:]]*"[^"]*"/, "\"level\": \"" l "\""); d=1} {print}' "$tmp" > "$tmp.awk" && mv "$tmp.awk" "$tmp"
    chmod 600 "$tmp"
    if [ -x "$PLUGIN_DIR/bin/sing-box" ]; then
        if ! "$PLUGIN_DIR/bin/sing-box" check -D "$CONFIG_DIR" -c "$tmp" >"$LOG_DIR/check.log" 2>&1; then
            echo "sing-box check 校验不通过，未保存（详情见日志目录 check.log）"
            rm -f "$tmp"; return 1
        fi
    fi
    mv "$tmp" "$CONFIG_DIR/config.json"; chmod 600 "$CONFIG_DIR/config.json"
    PORT=$port; PANEL_PORT=$panel_port; AUTOSTART=$autostart; OPT=$opt; UI=${ui:-$UI}
    save_config
    ln -sfn "$PLUGIN_DIR/ui-$UI" "$CONFIG_DIR/ui"
    return 0
}

# Runtime copy: bind LAN only (0.0.0.0 -> LAN IP), point external_ui at the
# selected panel UI, inject OPT as clash_api secret when set. The user's
# config.json itself is never rewritten.
make_runtime() {
    local lan=$(lan_ip)
    [ -n "$lan" ] || { echo "未找到 LAN 地址"; return 1; }
    [ -f "$CONFIG_DIR/config.json" ] || { echo "config.json 不存在，请先保存配置"; return 1; }
    case "$UI" in zashboard|metacubexd|yacd) ;; *) UI=zashboard ;; esac
    ln -sfn "$PLUGIN_DIR/ui-$UI" "$CONFIG_DIR/ui"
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
