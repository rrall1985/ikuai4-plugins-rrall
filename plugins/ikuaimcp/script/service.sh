#!/bin/bash /etc/ikcommon
PLUGIN_NAME="ikuaimcp"
[ -f /etc/mnt/plugins/configs/config.sh ] && . /etc/mnt/plugins/configs/config.sh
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
# Real socat pid by listen port. setsid may fork, so $! after setsid is
# NOT reliably the socat pid; never trust it for kill/liveness.
socat_pid() {
    local p=${1:-$PORT} pid=""
    if command -v pgrep >/dev/null 2>&1; then
        pid=$(pgrep -f "TCP-LISTEN:$p," 2>/dev/null | head -n 1)
        [ -n "$pid" ] || pid=$(pgrep -f "socat.*TCP-LISTEN:$p" 2>/dev/null | head -n 1)
    fi
    if [ -z "$pid" ]; then
        pid=$(ps w 2>/dev/null | grep "[s]ocat.*TCP-LISTEN:$p" | awk '{print $1}' | head -n 1)
    fi
    case "$pid" in ''|*[!0-9]*) return 1;; esac
    printf %s "$pid"
}
# Listening check via ss/netstat. Do NOT use /dev/tcp: that is a bash
# feature, absent in ash, and made start() kill a healthy socat.
port_listening() {
    local p=${1:-$PORT}
    if command -v ss >/dev/null 2>&1; then
        ss -ltn 2>/dev/null | grep -Eq "[:.]$p[[:space:]]" && return 0
        return 1
    fi
    if command -v netstat >/dev/null 2>&1; then
        netstat -ltn 2>/dev/null | grep -Eq "[:.]$p[[:space:]]" && return 0
        return 1
    fi
    # No ss/netstat: fall back to socat process presence.
    socat_pid "$p" >/dev/null
}
is_running() {
    local pid=""
    pid=$(socat_pid 2>/dev/null)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        mkdir -p "$LOG_DIR" 2>/dev/null
        printf %s "$pid" > "$PID_FILE" 2>/dev/null
        return 0
    fi
    [ -f "$PID_FILE" ] || return 1
    pid=$(cat "$PID_FILE" 2>/dev/null)
    case "$pid" in ''|*[!0-9]*) return 1;; esac
    kill -0 "$pid" 2>/dev/null || return 1
    # Pidfile pid must actually be our socat/handler, not a recycled pid
    # or the short-lived setsid parent.
    if [ -r "/proc/$pid/cmdline" ]; then
        tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q "ikuaimcp\|TCP-LISTEN:$PORT" || return 1
    fi
    return 0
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
    [ -f "$PLUGIN_DIR/script/handler.sh" ] || { echo "handler.sh 不存在: $PLUGIN_DIR/script/handler.sh"; return 1; }
    chmod +x "$PLUGIN_DIR/script/handler.sh" 2>/dev/null
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    if port_listening "$PORT"; then
        local pid=$(socat_pid "$PORT" 2>/dev/null)
        if [ -n "$pid" ]; then
            printf %s "$pid" > "$PID_FILE"; return 0
        fi
        echo "bind 失败：端口 $PORT 已被其他进程占用（非 ikuaimcp socat），请换端口或先停占用进程" | tee -a "$LOG_FILE"
        return 1
    fi
    export PLUGIN_DIR CONFIG_DIR LOG_DIR PORT OPT WRITE LAN_IP EXT_PLUGIN_LOG_DIR EXT_PLUGIN_CONFIG_DIR EXT_PLUGIN_INSTALL_DIR
    printf '%s start socat bind=%s:%s handler=%s\n' "$(date '+%F %T' 2>/dev/null)" "$LAN_IP" "$PORT" "$PLUGIN_DIR/script/handler.sh" >> "$LOG_FILE"
    # setsid + 关闭继承 fd，避免 daemon 占住 Action/call 管道导致页面一直转圈。
    # 注意 setsid 可能 fork，$! 不是 socat pid，下面用 pgrep 按端口找真 pid。
    if command -v setsid >/dev/null 2>&1; then
        setsid "$SOCAT" "TCP-LISTEN:$PORT,bind=$LAN_IP,reuseaddr,fork" "EXEC:$PLUGIN_DIR/script/handler.sh" </dev/null >>"$LOG_FILE" 2>&1 3>&- 4>&- 5>&- &
    else
        "$SOCAT" "TCP-LISTEN:$PORT,bind=$LAN_IP,reuseaddr,fork" "EXEC:$PLUGIN_DIR/script/handler.sh" </dev/null >>"$LOG_FILE" 2>&1 3>&- 4>&- 5>&- &
    fi
    local i=0 pid=""
    while [ $i -lt 5 ]; do
        if port_listening "$PORT"; then
            pid=$(socat_pid "$PORT" 2>/dev/null)
            [ -n "$pid" ] && printf %s "$pid" > "$PID_FILE"
            printf '%s listening %s:%s pid=%s\n' "$(date '+%F %T' 2>/dev/null)" "$LAN_IP" "$PORT" "${pid:-unknown}" >> "$LOG_FILE"
            return 0
        fi
        sleep 1; i=$((i+1))
    done
    # Failure: only kill our own socat (found by port), never $!/pidfile guess.
    pid=$(socat_pid "$PORT" 2>/dev/null)
    [ -n "$pid" ] && kill "$pid" 2>/dev/null
    rm -f "$PID_FILE"
    echo "bind/启动失败：$LAN_IP:$PORT 5秒内未监听（端口被占用、LAN 地址不对或 socat 报错），日志尾部："
    tail -n 10 "$LOG_FILE" 2>/dev/null
    return 1
}
stop() {
    load_config
    # Kill every socat listener on our port, not just the first: a stale
    # duplicate listener would otherwise keep serving the old handler.
    local pids="" pid=""
    if command -v pgrep >/dev/null 2>&1; then
        pids=$(pgrep -f "TCP-LISTEN:$PORT," 2>/dev/null)
    fi
    [ -n "$pids" ] || pids=$(cat "$PID_FILE" 2>/dev/null)
    for pid in $pids; do
        case "$pid" in ''|*[!0-9]*) continue;; esac
        kill -0 "$pid" 2>/dev/null || continue
        command -v pkill >/dev/null 2>&1 && pkill -P "$pid" 2>/dev/null
        kill "$pid" 2>/dev/null
    done
    sleep 1
    for pid in $pids; do
        case "$pid" in ''|*[!0-9]*) continue;; esac
        kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null
    done
    rm -f "$PID_FILE"
    return 0
}
restart() {
    # Serialize restarts (auto-restart after update vs manual page restart)
    # so stop/start pairs cannot interleave. An auto-restart that finds a
    # restart already completed seconds ago (e.g. market + MCP both fired)
    # skips instead of bouncing the listener twice; manual restart always runs.
    load_config
    local lock=/tmp/ikuaimcp-restart.lock stamp="$LOG_DIR/.last-restart"
    local i=0 now=0 last=0 rc=0
    while ! mkdir "$lock" 2>/dev/null; do
        i=$((i+1))
        if [ $i -gt 20 ]; then rm -rf "$lock"; mkdir "$lock" 2>/dev/null; break; fi
        sleep 1
    done
    now=$(date +%s 2>/dev/null); case "$now" in ''|*[!0-9]*) now=0;; esac
    last=$(cat "$stamp" 2>/dev/null); case "$last" in ''|*[!0-9]*) last=0;; esac
    if [ "${IKUAIMCP_AUTO_RESTART:-}" = "1" ] && [ "$now" -gt 0 ] \
       && [ $((now-last)) -lt 15 ] && is_running; then
        printf '%s auto-restart skipped: restarted %ss ago\n' \
            "$(date '+%F %T' 2>/dev/null)" "$((now-last))" >> "$LOG_FILE" 2>/dev/null
        rmdir "$lock" 2>/dev/null
        return 0
    fi
    stop; start; rc=$?
    [ "$now" -gt 0 ] && printf %s "$(date +%s 2>/dev/null)" > "$stamp" 2>/dev/null
    rmdir "$lock" 2>/dev/null
    return $rc
}
