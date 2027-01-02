#!/bin/bash /etc/ikcommon
PLUGIN_NAME="lucky"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null

PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
CONFIG_FILE="$CONFIG_DIR/config.sh"
PID_FILE="$LOG_DIR/$PLUGIN_NAME.pid"
LOG_FILE="$LOG_DIR/$PLUGIN_NAME.log"
FW_PID_FILE="$LOG_DIR/fw-watchdog.pid"
# Lucky's own firewall auto-allow chain. On iKuai the v4 INPUT chain is
# rebuilt by the system ACL/cloud_DROP machinery, which drops Lucky's
# INPUT -> LUCKY jump, so Lucky reports "iptables INPUT jump verification
# failed" and retries forever. We pre-create the chain + jump before
# Lucky starts and a watchdog re-asserts the jump every few seconds;
# the ACCEPT rules inside the chain stay managed by Lucky itself.
# 1.1.5: the jump alone was not enough -- iKuai's iptables -S output
# prefixes every v4 rule with "[fastid: N] ", so Lucky's parser never
# matches "-A INPUT -j LUCKY" and verification still fails (v6 output
# has no prefix, which is why v6 worked). Lucky is therefore launched
# with a shim dir first in PATH: shim iptables/ip6tables (and -save)
# call the real tool by absolute path and strip the fastid prefix from
# stdout, preserving the exit code. Our own fw_* helpers keep using
# the real tools (service PATH is unchanged).
FW_CHAIN="LUCKY"
SHIM_DIR="$CONFIG_DIR/shim"
IPDB_DIR="$CONFIG_DIR/ipdb"

fw_shim_install() {
    mkdir -p "$SHIM_DIR" || return 1
    local t real
    for t in iptables ip6tables iptables-save ip6tables-save; do
        real=$(command -v "$t" 2>/dev/null)
        [ -n "$real" ] || continue
        # never point a shim at itself
        case "$real" in "$SHIM_DIR"/*) continue;; esac
        cat > "$SHIM_DIR/$t" <<EOF
#!/bin/sh
# Lucky iptables shim (rrall plugin): strip iKuai "[fastid: N] " prefix
# from stdout so Lucky's rule parser can match; exit code preserved.
out=\$(mktemp /tmp/.lucky-ipt.XXXXXX) || exec "$real" "\$@"
"$real" "\$@" >"\$out"
rc=\$?
sed 's/^\\[fastid:[^]]*\\][[:space:]]*//' "\$out"
rm -f "\$out"
exit \$rc
EOF
        chmod +x "$SHIM_DIR/$t"
    done
    [ -x "$SHIM_DIR/iptables" ]
}

load_config() {
    PORT=16601; AUTOSTART=no
    [ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"
}
save_config() {
    mkdir -p "$CONFIG_DIR"
    umask 077
    cat > "$CONFIG_FILE" <<EOF
PORT=$PORT
AUTOSTART=$AUTOSTART
EOF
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
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && grep -qa "lucky" "/proc/$pid/cmdline" 2>/dev/null
}

fw_ensure_one() { # $1=iptables|ip6tables
    command -v "$1" >/dev/null 2>&1 || return 0
    "$1" -S "$FW_CHAIN" >/dev/null 2>&1 || "$1" -N "$FW_CHAIN" 2>/dev/null
    "$1" -C INPUT -j "$FW_CHAIN" 2>/dev/null || "$1" -I INPUT 1 -j "$FW_CHAIN" 2>/dev/null
    return 0
}
fw_ensure() { fw_ensure_one iptables; fw_ensure_one ip6tables; }
fw_remove_one() { # $1=iptables|ip6tables: drop jump(s), keep chain+rules for Lucky
    command -v "$1" >/dev/null 2>&1 || return 0
    local n=0
    while "$1" -C INPUT -j "$FW_CHAIN" 2>/dev/null; do
        "$1" -D INPUT -j "$FW_CHAIN" 2>/dev/null || break
        n=$((n+1)); [ "$n" -gt 20 ] && break
    done
    return 0
}
fw_remove() { fw_remove_one iptables; fw_remove_one ip6tables; }
fw_jump_ok() { # both families hooked (missing tool counts as ok)
    local t
    for t in iptables ip6tables; do
        command -v "$t" >/dev/null 2>&1 || continue
        "$t" -C INPUT -j "$FW_CHAIN" 2>/dev/null || return 1
    done
    return 0
}
fw_watchdog_running() {
    [ -f "$FW_PID_FILE" ] || return 1
    local pid=$(cat "$FW_PID_FILE" 2>/dev/null)
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}
fw_watchdog_start() {
    fw_watchdog_running && return 0
    mkdir -p "$LOG_DIR"
    (
        while is_running; do
            fw_ensure
            sleep 5
        done
    ) </dev/null >>"$LOG_DIR/fw-watchdog.log" 2>&1 &
    echo $! > "$FW_PID_FILE"
}
fw_watchdog_stop() {
    if fw_watchdog_running; then
        kill "$(cat "$FW_PID_FILE")" 2>/dev/null
    fi
    rm -f "$FW_PID_FILE"
}

# --- IP database one-click download (1.1.6) ---
# ip2region_v4.xdb: IPv4 country|region|province|city|ISP (city level).
# zxipv6wry: IPv6 geolocation, official archive ip.7z contains ipv6wry.db.
# Files land in $IPDB_DIR; Lucky itself still needs the import step
# (Security Center -> IP Database) -- we do not edit lucky.conf.
ipdb_file_state() { # $1=file -> "yes:<bytes>" or "no"
    if [ -s "$1" ]; then echo "yes:$(wc -c < "$1" | tr -d ' ')"; else echo "no"; fi
}
ipdb_fetch() { # $1=dest $2=min_bytes, rest=urls; atomic, size checked
    local dest="$1" min="$2"; shift 2
    local url tmp="$dest.tmp.$$"
    for url in "$@"; do
        rm -f "$tmp"
        if command -v curl >/dev/null 2>&1; then
            curl -fsSL --connect-timeout 10 --max-time 180 -o "$tmp" "$url" 2>/dev/null
        elif command -v wget >/dev/null 2>&1; then
            wget -q -T 30 -O "$tmp" "$url" 2>/dev/null
        else
            echo "无 curl/wget，无法下载"; return 1
        fi
        if [ -s "$tmp" ] && [ "$(wc -c < "$tmp" | tr -d ' ')" -ge "$min" ]; then
            mv -f "$tmp" "$dest" && return 0
        fi
    done
    rm -f "$tmp"
    return 1
}
ipdb_download() {
    mkdir -p "$IPDB_DIR" || { echo "无法创建 $IPDB_DIR"; return 1; }
    local ok=0 fail=""
    if ipdb_fetch "$IPDB_DIR/ip2region_v4.xdb" 1000000 \
        "https://cdn.jsdelivr.net/gh/lionsoul2014/ip2region@master/data/ip2region_v4.xdb" \
        "https://raw.githubusercontent.com/lionsoul2014/ip2region/master/data/ip2region_v4.xdb" \
        "https://ip.adysec.com/ip2region/ip2region.xdb"; then
        ok=$((ok+1))
    else
        fail="$fail ip2region_v4.xdb"
    fi
    if ipdb_fetch "$IPDB_DIR/ip.7z" 100000 "https://ip.zxinc.org/ip.7z"; then
        ok=$((ok+1))
        # extract ipv6wry.db when a 7z tool exists on the router
        local z=""
        for z in 7z 7za 7zr; do command -v "$z" >/dev/null 2>&1 && break; z=""; done
        if [ -n "$z" ]; then
            (cd "$IPDB_DIR" && "$z" x -y ip.7z ipv6wry.db >/dev/null 2>&1)
        elif busybox 2>/dev/null | grep -qw unlzma; then
            : # busybox has no 7z container support; keep archive for PC extract
        fi
    else
        fail="$fail zxipv6wry(ip.7z)"
    fi
    [ "$ok" -gt 0 ] || { echo "IP库下载失败:$fail"; return 1; }
    [ -z "$fail" ] || echo "部分失败:$fail"
    return 0
}

show() { Show __json_result__; }
__show_data() {
    load_config
    local running=no ip=$(lan_ip) fw_jump=no
    is_running && running=yes
    fw_jump_ok && fw_jump=yes
    local port=$PORT autostart=$AUTOSTART
    local ipdb_v4=$(ipdb_file_state "$IPDB_DIR/ip2region_v4.xdb")
    local ipdb_v6=$(ipdb_file_state "$IPDB_DIR/ipv6wry.db")
    local ipdb_7z=$(ipdb_file_state "$IPDB_DIR/ip.7z")
    local lucky_version=$(cat "$PLUGIN_DIR/.downloaded/lucky-version.txt" 2>/dev/null)
    [ -n "$lucky_version" ] || lucky_version="未知（旧版安装）"
    json_append __json_result__ running:str
    json_append __json_result__ port:int
    json_append __json_result__ autostart:str
    json_append __json_result__ ip:str
    json_append __json_result__ fw_jump:str
    json_append __json_result__ ipdb_v4:str
    json_append __json_result__ ipdb_v6:str
    json_append __json_result__ ipdb_7z:str
    json_append __json_result__ lucky_version:str
    return 0
}

set_config() {
    # params: port autostart
    load_config
    case "$port" in ''|*[!0-9]*) echo "端口不合法"; return 1;; esac
    [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "端口不合法"; return 1; }
    case "$autostart" in yes|no) ;; *) echo "自启参数不合法"; return 1;; esac
    PORT=$port; AUTOSTART=$autostart
    save_config
    return 0
}

start() {
    load_config
    if is_running; then
        # already up (e.g. after plugin upgrade without restart): make
        # sure the firewall jump + watchdog are in place too
        fw_ensure
        fw_watchdog_start
        return 0
    fi
    [ -x "$PLUGIN_DIR/bin/lucky" ] || { echo "二进制不存在"; return 1; }
    mkdir -p "$LOG_DIR" "$CONFIG_DIR"
    # pre-create LUCKY chain + INPUT jump so Lucky's firewall
    # auto-allow verification passes on first sync
    fw_ensure
    # iptables shim first in PATH (fastid prefix filter, see above);
    # if shim install fails, Lucky still starts with the plain PATH
    local launch_path="$PATH"
    fw_shim_install && launch_path="$SHIM_DIR:$PATH"
    # daemon fully detached from the Action/call pipe
    PATH="$launch_path" "$PLUGIN_DIR/bin/lucky" -cd "$CONFIG_DIR" -port "$PORT" </dev/null >>"$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 1
    is_running || { echo "启动失败，见日志 $LOG_FILE"; return 1; }
    fw_ensure
    fw_watchdog_start
    return 0
}

stop() {
    fw_watchdog_stop
    if is_running; then
        kill "$(cat "$PID_FILE")" 2>/dev/null
        sleep 1
        is_running && kill -9 "$(cat "$PID_FILE")" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    # service down: withdraw the INPUT jump so stale ACCEPT rules in
    # the LUCKY chain no longer expose ports (chain kept for Lucky)
    fw_remove
    return 0
}

restart() { stop; start; }

# --- update to latest wanji (beta included), on demand from plugin page ---
update_latest() {
    local check_out latest_dir cur_dir was_running=no
    check_out=$(bash "$PLUGIN_DIR/script/fetch-latest.sh" "$PLUGIN_DIR" "$LOG_DIR" --check 2>/dev/null)         || { echo "探测官方最新版失败（网络或官方源异常），未做任何改动"; return 1; }
    latest_dir=$(printf '%s\n' "$check_out" | sed -n 's/^LATEST_DIR=//p')
    cur_dir=$(awk '{print $2}' "$PLUGIN_DIR/.downloaded/lucky-version.txt" 2>/dev/null)
    if [ -n "$latest_dir" ] && [ "$latest_dir" = "$cur_dir" ] && [ -x "$PLUGIN_DIR/bin/lucky" ]; then
        echo "已是官方最新版 $latest_dir，无需更新"
        return 0
    fi
    is_running && was_running=yes
    [ -f "$PLUGIN_DIR/bin/lucky" ] && cp -f "$PLUGIN_DIR/bin/lucky" "$PLUGIN_DIR/bin/lucky.bak"
    if ! bash "$PLUGIN_DIR/script/fetch-latest.sh" "$PLUGIN_DIR" "$LOG_DIR"; then
        echo "下载最新版失败，未做任何改动"
        return 1
    fi
    if [ "$was_running" = "yes" ]; then
        restart
        if ! is_running; then
            # rollback to previous binary and try to bring service back
            [ -f "$PLUGIN_DIR/bin/lucky.bak" ] && cp -f "$PLUGIN_DIR/bin/lucky.bak" "$PLUGIN_DIR/bin/lucky"
            start
            echo "新版启动失败，已回滚旧版二进制"
            return 1
        fi
    fi
    echo "已更新到官方最新版 $latest_dir（wanji 非 Docker 版）"
    return 0
}
