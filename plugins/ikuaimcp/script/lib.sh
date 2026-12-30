#!/bin/sh
# ikuaimcp shared helpers + tool implementations (self-implemented).
# Tool catalogue idea borrowed from gxxHuang/ikuai-mcp-server (MIT);
# no upstream code is copied. Runs with POSIX sh (ash) + socat only,
# no Python runtime needed on the router.
# Config comes from $CONFIG_DIR/config.sh (PORT/AUTOSTART/WRITE/OPT),
# sourced by handler.sh before this file. OPT is the access token.

IKUAIMCP_VERSION="1.0.3"

# ---------- JSON helpers ----------
jesc() { # stdin/arg text -> JSON-escaped string content (no quotes)
    printf %s "$1" | awk 'BEGIN{ORS=""} {
        if (NR>1) printf "\\n"
        n=length($0)
        for (i=1;i<=n;i++) { c=substr($0,i,1)
            if (c=="\"") printf "\\\""
            else if (c=="\\") printf "\\\\"
            else if (c=="\t") printf "\\t"
            else if (c=="\r") printf "\\r"
            else if (c<" ") printf " "
            else printf "%s", c }
    }'
}
jstr() { printf '"%s"' "$(jesc "$1")"; }
jnum() { case "$1" in ''|*[!0-9.-]*) printf 0;; *) printf %s "$1";; esac; }
jbool() { [ "$1" = "yes" ] && printf true || printf false; }
lines_json() { # stdin lines -> JSON array of strings (capped)
    head -n "${1:-200}" | awk 'BEGIN{ORS="";printf "["} {
        if (NR>1) printf ","
        printf "\""; n=length($0)
        for (i=1;i<=n;i++) { c=substr($0,i,1)
            if (c=="\"") printf "\\\""
            else if (c=="\\") printf "\\\\"
            else if (c=="\t") printf "\\t"
            else if (c=="\r") printf "\\r"
            else if (c<" ") printf " "
            else printf "%s", c }
        printf "\""
    } END{printf "]"}'
}

# First-occurrence extractors for flat JSON-RPC bodies (arguments are flat
# by design in our tool schemas). jget_str BODY KEY / jget_raw BODY KEY.
jget_str() {
    printf %s "$1" | awk -v k="\"$2\"" '{s=s $0} END{
        i=index(s,k); if (!i) exit
        s=substr(s,i+length(k))
        if (!match(s,/^[ \t]*:[ \t]*"/)) exit
        s=substr(s,RLENGTH+1); out=""
        for (j=1;j<=length(s);j++) { c=substr(s,j,1)
            if (c=="\\") { j++; e=substr(s,j,1)
                if (e=="n") out=out "\n"; else if (e=="t") out=out "\t"
                else if (e=="r") out=out "\r"; else out=out e }
            else if (c=="\"") break
            else out=out c }
        printf "%s", out }'
}
jget_raw() { # number/true/false/null token after "KEY":
    printf %s "$1" | awk -v k="\"$2\"" '{s=s $0} END{
        i=index(s,k); if (!i) exit
        s=substr(s,i+length(k))
        if (!match(s,/^[ \t]*:[ \t]*/)) exit
        s=substr(s,RLENGTH+1)
        if (match(s,/^(-?[0-9]+(\.[0-9]+)?|true|false|null)/))
            printf "%s", substr(s,1,RLENGTH) }'
}
jget_id() { # JSON-RPC id: string, number or null; prints raw JSON token
    local v
    v=$(printf %s "$1" | awk '{s=s $0} END{
        i=index(s,"\"id\""); if (!i) { print "null"; exit }
        s=substr(s,i+4)
        if (!match(s,/^[ \t]*:[ \t]*/)) { print "null"; exit }
        s=substr(s,RLENGTH+1)
        if (substr(s,1,1)=="\"") {
            for (j=2;j<=length(s);j++) { c=substr(s,j,1)
                if (c=="\\") j++; else if (c=="\"") break }
            print substr(s,1,j)
        } else if (match(s,/^(-?[0-9]+|null)/)) print substr(s,1,RLENGTH)
        else print "null" }')
    printf %s "${v:-null}"
}
after_key() { # BODY KEY -> substring starting at "KEY" (scopes nested name)
    printf %s "$1" | awk -v k="\"$2\"" '{s=s $0} END{
        i=index(s,k); if (i) printf "%s", substr(s,i) }'
}

audit_log() { # write-op attempts, never logs the token
    [ -n "$LOG_DIR" ] || return 0
    mkdir -p "$LOG_DIR" 2>/dev/null
    printf '%s %s\n' "$(date '+%F %T' 2>/dev/null)" "$*" >> "$LOG_DIR/audit.log" 2>/dev/null
}

# ---------- read-only tools ----------
tool_system_status() {
    local up load1 load5 load15 cores cpu_pct host kern
    up=$(cut -d. -f1 /proc/uptime 2>/dev/null)
    set -- $(cat /proc/loadavg 2>/dev/null); load1=$1; load5=$2; load15=$3
    cores=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null)
    cpu_pct=$(awk '/^cpu /{u=$2+$3+$4+$7+$8; t=u+$5+$6; print u, t; exit}' /proc/stat 2>/dev/null)
    sleep 1
    cpu_pct=$(awk -v a="$cpu_pct" '/^cpu /{u=$2+$3+$4+$7+$8; t=u+$5+$6;
        split(a,x," "); du=u-x[1]; dt=t-x[2];
        if (dt>0) printf "%.1f", du*100/dt; else printf "0"; exit}' /proc/stat 2>/dev/null)
    host=$(hostname 2>/dev/null); kern=$(uname -r 2>/dev/null)
    local mt ma mf
    mt=$(awk '/^MemTotal:/{print $2}' /proc/meminfo 2>/dev/null)
    ma=$(awk '/^MemAvailable:/{print $2}' /proc/meminfo 2>/dev/null)
    mf=$(awk '/^MemFree:/{print $2}' /proc/meminfo 2>/dev/null)
    local used_pct=0
    [ -n "$mt" ] && [ "$mt" -gt 0 ] 2>/dev/null && \
        used_pct=$(awk -v t="$mt" -v a="${ma:-0}" 'BEGIN{printf "%.1f",(t-a)*100/t}')
    printf '{"hostname":%s,"kernel":%s,"uptime_s":%s,"cpu_cores":%s,"cpu_used_pct":%s,"load":[%s,%s,%s],"mem_total_kb":%s,"mem_available_kb":%s,"mem_free_kb":%s,"mem_used_pct":%s,"lan_ip":%s,"port":%s,"write_ops":%s,"time":%s}' \
        "$(jstr "$host")" "$(jstr "$kern")" "$(jnum "$up")" "$(jnum "$cores")" \
        "$(jnum "$cpu_pct")" "$(jnum "$load1")" "$(jnum "$load5")" "$(jnum "$load15")" \
        "$(jnum "$mt")" "$(jnum "$ma")" "$(jnum "$mf")" "$(jnum "$used_pct")" \
        "$(jstr "${LAN_IP:-}")" "$(jnum "${PORT:-18088}")" "$(jbool "${WRITE:-no}")" \
        "$(jnum "$(date +%s 2>/dev/null)")"
}

tool_online_devices() {
    local arp neigh leases="" f
    arp=$(awk 'NR>1 && $4!="00:00:00:00:00:00" {
        printf "%s{\"ip\":\"%s\",\"mac\":\"%s\",\"device\":\"%s\",\"flags\":\"%s\"}",
            (n++?",":""), $1, $4, $6, $3 }' /proc/net/arp 2>/dev/null)
    neigh=$(ip neigh show 2>/dev/null | lines_json 200)
    [ -n "$neigh" ] || neigh="[]"
    local files=${IKUAIMCP_LEASE_FILES:-"/var/lib/misc/dnsmasq.leases:/tmp/dhcp.leases:/var/lib/dhcp/dnsmasq.leases:/etc/dnsmasq.leases:/tmp/dnsmasq.leases"}
    local oldifs=$IFS; IFS=:
    for f in $files; do
        [ -f "$f" ] || continue
        leases="$leases$(awk '$2 ~ /^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/ {
            host=$4; gsub(/["\\]/,"",host)
            printf "%s{\"mac\":\"%s\",\"ip\":\"%s\",\"hostname\":\"%s\",\"expiry\":\"%s\"}",
                (n++?",":""), $2, $3, host, $1 }' "$f" 2>/dev/null)"
        [ -n "$leases" ] && break
    done
    IFS=$oldifs
    printf '{"arp":[%s],"neighbours":%s,"dhcp_leases":[%s]}' "$arp" "$neigh" "$leases"
}

tool_log_tail() { # ARGS_JSON
    local lines plugin src text
    lines=$(jget_raw "$1" lines); plugin=$(jget_str "$1" plugin)
    case "$lines" in ''|*[!0-9]*) lines=100;; esac
    [ "$lines" -ge 1 ] || lines=1; [ "$lines" -le 500 ] || lines=500
    if [ -n "$plugin" ]; then
        case "$plugin" in *[!A-Za-z0-9_-]*) printf '{"error":"invalid plugin name"}'; return 1;; esac
        src="plugin:$plugin"
        text=$(cat "$EXT_PLUGIN_LOG_DIR/$plugin"/*.log 2>/dev/null | tail -n "$lines" | tail -c 65536)
        [ -n "$text" ] || text="(no log files for plugin $plugin)"
    elif [ -f /var/log/messages ]; then
        src="/var/log/messages"
        text=$(tail -n "$lines" /var/log/messages 2>/dev/null | tail -c 65536)
    else
        src="dmesg"
        text=$(dmesg 2>/dev/null | tail -n "$lines" | tail -c 65536)
    fi
    printf '{"source":%s,"lines":%s,"text":%s}' "$(jstr "$src")" "$lines" "$(jstr "$text")"
}

tool_wan_status() {
    local def gw dev ifaces="" d name state mac ipv4 rx tx first=1
    def=$(ip route show default 2>/dev/null | head -n1)
    gw=$(printf %s "$def" | awk '{for(i=1;i<=NF;i++) if($i=="via") print $(i+1)}')
    dev=$(printf %s "$def" | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}')
    for d in /sys/class/net/*; do
        [ -d "$d" ] || continue
        name=$(basename "$d")
        case "$name" in wan*|lan*|eth*|pppoe*|br-*) ;; *) [ "$name" = "$dev" ] || continue;; esac
        state=$(cat "$d/operstate" 2>/dev/null)
        mac=$(cat "$d/address" 2>/dev/null)
        ipv4=$(ip -4 -o addr show dev "$name" 2>/dev/null | awk '{print $4; exit}')
        rx=$(cat "$d/statistics/rx_bytes" 2>/dev/null)
        tx=$(cat "$d/statistics/tx_bytes" 2>/dev/null)
        [ $first -eq 1 ] || ifaces="$ifaces,"
        first=0
        ifaces="$ifaces{\"name\":$(jstr "$name"),\"state\":$(jstr "$state"),\"mac\":$(jstr "$mac"),\"ipv4\":$(jstr "$ipv4"),\"rx_bytes\":$(jnum "$rx"),\"tx_bytes\":$(jnum "$tx"),\"is_default\":$([ "$name" = "$dev" ] && echo true || echo false)}"
    done
    printf '{"default_gateway":%s,"default_device":%s,"default_route":%s,"interfaces":[%s]}' \
        "$(jstr "$gw")" "$(jstr "$dev")" "$(jstr "$def")" "$ifaces"
}

meta_field() { # metadata.json KEY
    sed -n "s/.*\"$2\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$1" 2>/dev/null | head -n1
}
tool_plugin_list() {
    local out="" d name alias ver running autostart pidf pid first=1
    for d in "$EXT_PLUGIN_INSTALL_DIR"/*/; do
        [ -d "$d" ] || continue
        name=$(basename "$d")
        case "$name" in *[!A-Za-z0-9_-]*) continue;; esac
        alias=$(meta_field "$d/html/metadata.json" alias)
        ver=$(meta_field "$d/html/metadata.json" version)
        running=false
        for pidf in "$EXT_PLUGIN_LOG_DIR/$name"/*.pid; do
            [ -f "$pidf" ] || continue
            pid=$(cat "$pidf" 2>/dev/null)
            case "$pid" in ''|*[!0-9]*) continue;; esac
            kill -0 "$pid" 2>/dev/null && { running=true; break; }
        done
        autostart=$(grep '^AUTOSTART=' "$EXT_PLUGIN_CONFIG_DIR/$name/config.sh" 2>/dev/null | head -n1 | cut -d= -f2)
        [ $first -eq 1 ] || out="$out,"
        first=0
        out="$out{\"name\":$(jstr "$name"),\"alias\":$(jstr "$alias"),\"version\":$(jstr "$ver"),\"running\":$running,\"autostart\":$(jbool "$autostart")}"
    done
    printf '{"plugins":[%s]}' "$out"
}

tool_route_table() {
    local v4 v6
    v4=$(ip route show table all 2>/dev/null | lines_json 200)
    v6=$(ip -6 route show 2>/dev/null | lines_json 100)
    if [ -z "$v4" ] || [ "$v4" = "[]" ]; then
        v4=$(cat /proc/net/route 2>/dev/null | lines_json 100)
    fi
    printf '{"ipv4":%s,"ipv6":%s}' "${v4:-[]}" "${v6:-[]}"
}

# ---------- write tools (gated: WRITE=yes in config AND confirm=true) ----------
require_write() { # TOOL CONFIRM_VALUE
    if [ "${WRITE:-no}" != "yes" ]; then
        audit_log "DENIED $1 write_ops disabled"
        printf '{"error":"write operations are disabled; enable the write switch in the ikuaimcp plugin page first"}'
        return 1
    fi
    if [ "$2" != "true" ]; then
        audit_log "DENIED $1 missing confirm=true"
        printf '{"error":"write operation requires argument confirm=true"}'
        return 1
    fi
    return 0
}

tool_plugin_control() { # ACTION(restart|stop) ARGS_JSON
    local action=$1 name confirm script out rc
    name=$(jget_str "$2" name); confirm=$(jget_raw "$2" confirm)
    require_write "plugin_$action" "$confirm" || return 1
    case "$name" in ''|*[!A-Za-z0-9_-]*)
        printf '{"error":"invalid plugin name"}'; return 1;; esac
    if [ "$name" = "ikuaimcp" ]; then
        printf '{"error":"refusing to %s ikuaimcp itself; use the plugin page"}' "$action"
        return 1
    fi
    script="/usr/ikuai/script/plugin_$name.sh"
    [ -x "$script" ] || script="$EXT_PLUGIN_INSTALL_DIR/$name/script/service.sh"
    if [ ! -x "$script" ]; then
        printf '{"error":"plugin not found: %s"}' "$(jesc "$name")"; return 1
    fi
    audit_log "EXEC plugin_$action name=$name"
    out=$("$script" "$action" </dev/null 2>&1); rc=$?
    out=$(printf %s "$out" | tail -c 4096)
    printf '{"plugin":%s,"action":%s,"exit_code":%s,"output":%s}' \
        "$(jstr "$name")" "$(jstr "$action")" "$rc" "$(jstr "$out")"
    [ $rc -eq 0 ]
}

tool_clear_arp_cache() { # ARGS_JSON
    local dev confirm out rc
    dev=$(jget_str "$1" device); confirm=$(jget_raw "$1" confirm)
    require_write "clear_arp_cache" "$confirm" || return 1
    case "$dev" in ''|*[!A-Za-z0-9_.-]*)
        printf '{"error":"invalid device name"}'; return 1;; esac
    if [ ! -d "/sys/class/net/$dev" ]; then
        printf '{"error":"no such interface: %s"}' "$(jesc "$dev")"; return 1
    fi
    audit_log "EXEC clear_arp_cache device=$dev"
    out=$(ip neigh flush dev "$dev" 2>&1); rc=$?
    printf '{"device":%s,"exit_code":%s,"output":%s}' \
        "$(jstr "$dev")" "$rc" "$(jstr "$out")"
    [ $rc -eq 0 ]
}
