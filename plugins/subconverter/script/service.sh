#!/bin/bash /etc/ikcommon
PLUGIN_NAME="subconverter"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
load_config() { PORT=25500; AUTOSTART=no; OPT=""; [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"; }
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
show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip)
    is_running && running=yes
    local port=$PORT autostart=$AUTOSTART opt=$OPT
    local config_b64=$(base64 < "$CONFIG_DIR/pref.toml" 2>/dev/null | tr -d "\n")
    local log_b64=$(tail -n 30 "$LOG_FILE" 2>/dev/null | base64 | tr -d "\n")
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ opt:str
    json_append __json_result__ ip:str
    json_append __json_result__ config_b64:str
    json_append __json_result__ log_b64:str
    return 0
}

validate_pref() { # $1=file; 校验失败 echo 原因并 return 1（不落盘）
    local k target n
    [ -s "$1" ] || { echo "pref.toml 不能为空"; return 1; }
    # start 时靠 sed 覆盖这四项，缺行会导致端口/令牌静默不生效，保存时先拦
    for k in listen port api_mode api_access_token; do
        grep -q "^$k[[:space:]]*=" "$1" \
            || { echo "pref.toml 缺少 $k 行，请恢复默认配置"; return 1; }
    done
    n=$(grep -c '^#[[:space:]]*rrall_default_target[[:space:]]*=' "$1" 2>/dev/null)
    [ "${n:-0}" -le 1 ] || { echo "rrall_default_target 只能有一行"; return 1; }
    target=$(sed -n 's/^#[[:space:]]*rrall_default_target[[:space:]]*=[[:space:]]*\([A-Za-z0-9_-]*\).*/\1/p' "$1" | head -n 1)
    if [ -n "$target" ]; then
        case "$target" in clash|clashr|surge|quan|quanx|mellow|surfboard|loon|singbox|ss|ssd|sssub|ssr|v2ray|trojan) ;;
            *) echo "默认目标格式不合法: $target"; return 1;; esac
    fi
    return 0
}
set_config() {
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    case "$opt" in *[!A-Za-z0-9_-]*) echo "令牌只能含字母数字下划线连字符"; return 1;; esac
    if [ -n "${config_b64+x}" ]; then
        mkdir -p "$CONFIG_DIR"; umask 077
        printf %s "$config_b64" | base64 -d > "$CONFIG_DIR/.pref.toml.tmp" 2>/dev/null || { rm -f "$CONFIG_DIR/.pref.toml.tmp"; echo "配置解码失败"; return 1; }
        chmod 600 "$CONFIG_DIR/.pref.toml.tmp"
        local verr
        verr=$(validate_pref "$CONFIG_DIR/.pref.toml.tmp") || { rm -f "$CONFIG_DIR/.pref.toml.tmp"; echo "${verr:-配置校验失败}"; return 1; }
        mv -f "$CONFIG_DIR/.pref.toml.tmp" "$CONFIG_DIR/pref.toml"
    fi
    PORT=$port; AUTOSTART=$autostart; OPT=$opt
    save_config
    return 0
}
start() {
    load_config
    is_running && return 0
    local LAN_IP=$(lan_ip)
    [ -n "$LAN_IP" ] || { echo "未找到 LAN 地址"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    export PLUGIN_DIR CONFIG_DIR LOG_DIR PORT OPT LAN_IP
    RUN="$CONFIG_DIR/run"
    mkdir -p "$RUN"
    [ -f "$CONFIG_DIR/pref.toml" ] || cp -f "$PLUGIN_DIR/bin/pref.example.toml" "$CONFIG_DIR/pref.toml"
    grep -q '^listen' "$CONFIG_DIR/pref.toml" && grep -q '^port' "$CONFIG_DIR/pref.toml" || { echo "pref.toml 缺少 listen/port 行，请恢复默认配置"; return 1; }
    for d in base config rules snippets profiles; do
        rm -rf "$RUN/$d"; ln -s "$PLUGIN_DIR/bin/$d" "$RUN/$d"
    done
    ln -sf "$PLUGIN_DIR/bin/generate.ini" "$RUN/generate.ini"
    ln -sf "$PLUGIN_DIR/bin/gistconf.ini" "$RUN/gistconf.ini"
    cp -f "$PLUGIN_DIR/bin/subconverter" "$RUN/subconverter" && chmod +x "$RUN/subconverter"
    if [ -n "$OPT" ]; then APIMODE=true; else APIMODE=false; fi
    sed -e "s/^listen *=.*/listen = \"$LAN_IP\"/" \
        -e "s/^port *=.*/port = $PORT/" \
        -e "s/^api_mode *=.*/api_mode = $APIMODE/" \
        -e "s/^api_access_token *=.*/api_access_token = \"$OPT\"/" \
        "$CONFIG_DIR/pref.toml" > "$RUN/pref.toml"
    ( cd "$RUN" && exec ./subconverter ) </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 1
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
