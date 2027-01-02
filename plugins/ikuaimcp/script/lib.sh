#!/bin/sh
# ikuaimcp shared helpers + tool implementations (self-implemented).
# Tool catalogue idea borrowed from gxxHuang/ikuai-mcp-server (MIT);
# no upstream code is copied. Runs with POSIX sh (ash) + socat only,
# no Python runtime needed on the router.
# Config comes from $CONFIG_DIR/config.sh (PORT/AUTOSTART/WRITE/OPT),
# sourced by handler.sh before this file. OPT is the access token.

# version follows metadata.json so metadata-only bumps never lag /status
IKUAIMCP_VERSION=$(sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "${PLUGIN_DIR:-/nonexistent}/html/metadata.json" 2>/dev/null | head -1)
[ -n "$IKUAIMCP_VERSION" ] || IKUAIMCP_VERSION="1.4.10"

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
    local arp neigh leases=""
    arp=$(awk 'NR>1 && $4!="00:00:00:00:00:00" {
        printf "%s{\"ip\":\"%s\",\"mac\":\"%s\",\"device\":\"%s\",\"flags\":\"%s\"}",
            (n++?",":""), $1, $4, $6, $3 }' /proc/net/arp 2>/dev/null)
    neigh=$(ip neigh show 2>/dev/null | lines_json 200)
    [ -n "$neigh" ] || neigh="[]"
    parse_dhcp_leases 200
    leases=$LEASES_JSON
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
        if [ "$plugin" = "iksshd" ]; then
            text=$(cat /tmp/iksshd.log /etc/log/ikdropbear.log 2>/dev/null | tail -n "$lines" | tail -c 65536)
        else
            text=$(cat "$EXT_PLUGIN_LOG_DIR/$plugin"/*.log 2>/dev/null | tail -n "$lines" | tail -c 65536)
        fi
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

# plugin_health: long-run inspection of installed plugins (read-only wrt
# plugins; only writes its own restart-tracking state in $CONFIG_DIR).
# Per plugin: pidfile processes (+1 level children), comm, RSS, CPU ticks,
# fd/thread counts, process age, listening ports owned by those pids,
# log size/age, error-like lines in the log tail, and anomalies.
# Restart count is observed, not kernel truth: each call compares the
# pid set with the previous call's state file; a changed pid set (or
# down->up) counts one restart. State is keyed by boot_id, so a router
# reboot resets the baseline instead of counting as a plugin restart.
# Poll it regularly (e.g. tools/plugin-longrun-check.py from fnOS) or
# restarts between polls collapse into a single count.
ph_file_size() { # FILE -> bytes (0 if unknown)
    local s
    s=$(stat -c %s "$1" 2>/dev/null) || s=$(wc -c < "$1" 2>/dev/null | tr -d ' ')
    case "$s" in ''|*[!0-9]*) s=0;; esac
    printf %s "$s"
}
ph_file_mtime() { # FILE -> epoch (0 if unknown)
    local s
    s=$(stat -c %Y "$1" 2>/dev/null) || s=$(date -r "$1" +%s 2>/dev/null)
    case "$s" in ''|*[!0-9]*) s=0;; esac
    printf %s "$s"
}
tool_plugin_health() { # ARGS_JSON: plugin? log_lines? err_warn? rss_warn_mb?
    local want lines err_warn rss_warn_mb
    want=$(jget_str "$1" plugin)
    lines=$(jget_raw "$1" log_lines); err_warn=$(jget_raw "$1" err_warn)
    rss_warn_mb=$(jget_raw "$1" rss_warn_mb)
    case "$want" in *[!A-Za-z0-9_-]*)
        printf '{"error":"invalid plugin name"}'; return 1;; esac
    case "$lines" in ''|*[!0-9]*) lines=200;; esac
    [ "$lines" -ge 1 ] || lines=1; [ "$lines" -le 500 ] || lines=500
    case "$err_warn" in ''|*[!0-9]*) err_warn=3;; esac
    [ "$err_warn" -ge 1 ] || err_warn=1
    case "$rss_warn_mb" in ''|*[!0-9]*) rss_warn_mb=512;; esac
    [ "$rss_warn_mb" -ge 16 ] || rss_warn_mb=16

    local uptime_s hz now boot state_file listeners
    uptime_s=$(cut -d. -f1 /proc/uptime 2>/dev/null)
    case "$uptime_s" in ''|*[!0-9]*) uptime_s=0;; esac
    hz=$(getconf CLK_TCK 2>/dev/null)
    case "$hz" in ''|*[!0-9]*|0) hz=100;; esac
    now=$(date +%s 2>/dev/null); case "$now" in ''|*[!0-9]*) now=0;; esac
    boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
    [ -n "$boot" ] || boot=unknown
    state_file="$CONFIG_DIR/plugin-health.state"
    listeners=$(netstat -lntup 2>/dev/null)
    [ -n "$listeners" ] || listeners=$(ss -lntup 2>/dev/null)

    local out="" first=1 new_state="" processed=""
    local n_installed=0 n_running=0 n_anomaly_plugins=0 n_anomalies=0
    local d name alias ver autostart
    for d in "$EXT_PLUGIN_INSTALL_DIR"/*/; do
        [ -d "$d" ] || continue
        name=$(basename "$d")
        case "$name" in *[!A-Za-z0-9_-]*) continue;; esac
        [ -z "$want" ] || [ "$want" = "$name" ] || continue
        processed="$processed $name"
        n_installed=$((n_installed+1))
        alias=$(meta_field "$d/html/metadata.json" alias)
        ver=$(meta_field "$d/html/metadata.json" version)
        autostart=$(grep '^AUTOSTART=' "$EXT_PLUGIN_CONFIG_DIR/$name/config.sh" 2>/dev/null | head -n1 | cut -d= -f2)

        # pidfile processes, then one level of children (wrapper shells
        # often exec/fork the real daemon, which owns the port)
        local pids="" dead_pidfiles=0 pidf pid p
        for pidf in "$EXT_PLUGIN_LOG_DIR/$name"/*.pid; do
            [ -f "$pidf" ] || continue
            pid=$(cat "$pidf" 2>/dev/null | tr -d ' \r\n')
            case "$pid" in ''|*[!0-9]*) dead_pidfiles=$((dead_pidfiles+1)); continue;; esac
            if kill -0 "$pid" 2>/dev/null; then
                case " $pids " in *" $pid "*) ;; *) pids="$pids $pid";; esac
            else
                dead_pidfiles=$((dead_pidfiles+1))
            fi
        done
        local all_pids="$pids" st rest
        for p in $pids; do
            for st in /proc/[0-9]*/stat; do
                [ -r "$st" ] || continue
                rest=$(cat "$st" 2>/dev/null); rest=${rest##*) }
                set -- $rest
                [ "$2" = "$p" ] || continue
                pid=${st#/proc/}; pid=${pid%/stat}
                case " $all_pids " in *" $pid "*) ;; *) all_pids="$all_pids $pid";; esac
            done
        done

        local running=false proc_json="" rss_sum=0 cpu_ticks=0 fds_sum=0
        local min_age="" ports="" port
        [ -n "$pids" ] && running=true
        [ "$running" = true ] && n_running=$((n_running+1))
        for p in $all_pids; do
            [ -d "/proc/$p" ] || continue
            local comm rss thr fds age starttime utime stime
            comm=$(cat "/proc/$p/comm" 2>/dev/null)
            rss=$(awk '/^VmRSS:/{print $2; exit}' "/proc/$p/status" 2>/dev/null)
            thr=$(awk '/^Threads:/{print $2; exit}' "/proc/$p/status" 2>/dev/null)
            case "$rss" in ''|*[!0-9]*) rss=0;; esac
            case "$thr" in ''|*[!0-9]*) thr=0;; esac
            fds=$(ls "/proc/$p/fd" 2>/dev/null | grep -c .)
            case "$fds" in ''|*[!0-9]*) fds=0;; esac
            rest=$(cat "/proc/$p/stat" 2>/dev/null); rest=${rest##*) }
            set -- $rest
            utime=${12:-0}; stime=${13:-0}; starttime=${20:-0}
            case "$utime" in ''|*[!0-9]*) utime=0;; esac
            case "$stime" in ''|*[!0-9]*) stime=0;; esac
            case "$starttime" in ''|*[!0-9]*) starttime=0;; esac
            age=$((uptime_s - starttime / hz)); [ "$age" -ge 0 ] || age=0
            case " $pids " in *" $p "*)
                if [ -z "$min_age" ] || [ "$age" -lt "$min_age" ]; then min_age=$age; fi;;
            esac
            rss_sum=$((rss_sum+rss)); fds_sum=$((fds_sum+fds))
            cpu_ticks=$((cpu_ticks+utime+stime))
            [ -n "$proc_json" ] && proc_json="$proc_json,"
            proc_json="$proc_json{\"pid\":$p,\"comm\":$(jstr "$comm"),\"rss_kb\":$rss,\"threads\":$thr,\"fds\":$fds,\"age_s\":$age,\"cpu_ticks\":$((utime+stime))}"
            for port in $(printf %s "$listeners" | awk -v pid="$p" '
                $0 ~ ("(^| )" pid "/") { print $1 ":" $4 }
                $0 ~ ("pid=" pid ",")  { print $1 ":" $5 }'); do
                case " $ports " in *" $port "*) ;; *) ports="$ports $port";; esac
            done
        done
        local ports_json="" 
        for port in $ports; do
            [ -n "$ports_json" ] && ports_json="$ports_json,"
            ports_json="$ports_json$(jstr "$port")"
        done

        # logs: size, newest mtime, error-like lines in the tail
        local log_bytes=0 log_files=0 log_mtime=0 lf sz mt
        for lf in "$EXT_PLUGIN_LOG_DIR/$name"/*.log; do
            [ -f "$lf" ] || continue
            log_files=$((log_files+1))
            sz=$(ph_file_size "$lf"); log_bytes=$((log_bytes+sz))
            mt=$(ph_file_mtime "$lf"); [ "$mt" -gt "$log_mtime" ] && log_mtime=$mt
        done
        local err_count=0 last_error="" err_pat
        err_pat='error|fail|fatal|panic|exception|denied|refused|out of memory|oom|killed|doesn.t agree|失败|异常'
        if [ "$log_files" -gt 0 ]; then
            err_count=$(cat "$EXT_PLUGIN_LOG_DIR/$name"/*.log 2>/dev/null | \
                tail -n "$lines" | grep -ciE "$err_pat")
            case "$err_count" in ''|*[!0-9]*) err_count=0;; esac
            if [ "$err_count" -gt 0 ]; then
                last_error=$(cat "$EXT_PLUGIN_LOG_DIR/$name"/*.log 2>/dev/null | \
                    tail -n "$lines" | grep -iE "$err_pat" | tail -n 1 | \
                    cut -c1-200 | sed -E 's/((token|password|passwd|secret|key|authorization)[=: ]+)[^ ,;]+/\1***/Ig')
            fi
        fi
        local log_age=-1
        [ "$log_mtime" -gt 0 ] && [ "$now" -gt 0 ] && log_age=$((now-log_mtime))

        # observed restart count from the previous call's state
        local pidset prev prev_pidset prev_count prev_last prev_boot
        pidset=$(printf %s "$pids" | sed 's/^ //; s/ /,/g')
        [ -n "$pidset" ] || pidset="-"
        prev=$(grep "^$name " "$state_file" 2>/dev/null | head -n1)
        set -- $prev
        prev_pidset=${2:-}; prev_count=${3:-0}; prev_last=${4:-0}; prev_boot=${5:-}
        case "$prev_count" in ''|*[!0-9]*) prev_count=0;; esac
        case "$prev_last" in ''|*[!0-9]*) prev_last=0;; esac
        local restart_count=$prev_count last_restart=$prev_last restarted_now=false
        if [ "$prev_boot" != "$boot" ]; then
            restart_count=0; last_restart=0
        elif [ -n "$prev_pidset" ] && [ "$prev_pidset" != "$pidset" ] && [ "$pidset" != "-" ]; then
            restart_count=$((restart_count+1)); last_restart=$now; restarted_now=true
        fi
        new_state="$new_state$name $pidset $restart_count $last_restart $boot
"

        local anomalies="" 
        _ph_anomaly() {
            [ -n "$anomalies" ] && anomalies="$anomalies,"
            anomalies="$anomalies$(jstr "$1")"; n_anomalies=$((n_anomalies+1))
        }
        [ "$autostart" = yes ] && [ "$running" = false ] && _ph_anomaly autostart_not_running
        [ "$dead_pidfiles" -gt 0 ] && [ "$running" = false ] && _ph_anomaly pidfile_dead
        [ "$dead_pidfiles" -gt 0 ] && [ "$running" = true ] && _ph_anomaly stale_pidfile
        if [ "$err_count" -ge "$err_warn" ] && { [ "$running" = true ] || [ "$autostart" = yes ]; }; then
            _ph_anomaly log_errors
        fi
        [ "$rss_sum" -gt $((rss_warn_mb*1024)) ] && _ph_anomaly high_rss
        [ "$fds_sum" -gt 1024 ] && _ph_anomaly high_fds
        [ "$log_bytes" -gt 52428800 ] && _ph_anomaly log_huge
        [ "$restarted_now" = true ] && _ph_anomaly restarted_observed
        if [ "$running" = true ] && [ "$autostart" = yes ] && [ -n "$min_age" ] && \
           [ "$min_age" -lt 300 ] && [ "$uptime_s" -gt 3600 ]; then
            _ph_anomaly young_pid
        fi
        [ -n "$anomalies" ] && n_anomaly_plugins=$((n_anomaly_plugins+1))

        [ $first -eq 1 ] || out="$out,"
        first=0
        out="$out{\"name\":$(jstr "$name"),\"alias\":$(jstr "$alias"),\"version\":$(jstr "$ver"),\"running\":$running,\"autostart\":$(jbool "$autostart"),\"processes\":[$proc_json],\"rss_kb\":$rss_sum,\"cpu_ticks\":$cpu_ticks,\"fds\":$fds_sum,\"min_pid_age_s\":${min_age:--1},\"ports\":[$ports_json],\"dead_pidfiles\":$dead_pidfiles,\"restart_count\":$restart_count,\"last_restart_epoch\":$last_restart,\"log_files\":$log_files,\"log_bytes\":$log_bytes,\"log_age_s\":$log_age,\"log_tail_lines\":$lines,\"log_error_count\":$err_count,\"last_error\":$(jstr "$last_error"),\"anomalies\":[$anomalies]}"
    done

    # persist restart state (merge: keep unprocessed plugins' lines)
    if [ -n "$CONFIG_DIR" ] && [ -d "$CONFIG_DIR" ]; then
        local merged="$new_state" line lname
        if [ -n "$want" ] && [ -f "$state_file" ]; then
            while IFS= read -r line; do
                lname=${line%% *}
                case " $processed " in *" $lname "*) ;; *) merged="$merged$line
";; esac
            done < "$state_file"
        fi
        printf %s "$merged" > "$state_file.tmp.$$" 2>/dev/null && \
            chmod 600 "$state_file.tmp.$$" 2>/dev/null && \
            mv "$state_file.tmp.$$" "$state_file" 2>/dev/null || \
            rm -f "$state_file.tmp.$$" 2>/dev/null
    fi

    local load1 load5 load15 mt ma mem_pct=0
    set -- $(cat /proc/loadavg 2>/dev/null); load1=${1:-0}; load5=${2:-0}; load15=${3:-0}
    mt=$(awk '/^MemTotal:/{print $2; exit}' /proc/meminfo 2>/dev/null)
    ma=$(awk '/^MemAvailable:/{print $2; exit}' /proc/meminfo 2>/dev/null)
    [ -n "$mt" ] && [ "$mt" -gt 0 ] 2>/dev/null && \
        mem_pct=$(awk -v t="$mt" -v a="${ma:-0}" 'BEGIN{printf "%.1f",(t-a)*100/t}')
    printf '{"time":%s,"uptime_s":%s,"load":[%s,%s,%s],"mem_used_pct":%s,"summary":{"installed":%s,"running":%s,"anomaly_plugins":%s,"anomalies":%s},"plugins":[%s]}' \
        "$(jnum "$now")" "$(jnum "$uptime_s")" "$(jnum "$load1")" "$(jnum "$load5")" \
        "$(jnum "$load15")" "$(jnum "$mem_pct")" "$n_installed" "$n_running" \
        "$n_anomaly_plugins" "$n_anomalies" "$out"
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


# Sets LEASE_SOURCE / LEASES_JSON / LEASE_COUNT / LEASE_TOTAL.
# dnsmasq lease line: expiry mac ip hostname client-id
parse_dhcp_leases() { # limit
    local limit=${1:-200} f files oldifs
    LEASE_SOURCE=""; LEASES_JSON=""; LEASE_COUNT=0; LEASE_TOTAL=0
    files=${IKUAIMCP_LEASE_FILES:-"/var/lib/misc/dnsmasq.leases:/tmp/dhcp.leases:/var/lib/dhcp/dnsmasq.leases:/etc/dnsmasq.leases:/tmp/dnsmasq.leases"}
    oldifs=$IFS; IFS=:
    for f in $files; do
        [ -f "$f" ] || continue
        LEASE_TOTAL=$(awk '$2 ~ /^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/ {n++} END{print n+0}' "$f" 2>/dev/null)
        [ "${LEASE_TOTAL:-0}" -gt 0 ] 2>/dev/null || { LEASE_TOTAL=0; continue; }
        LEASE_SOURCE=$f
        LEASES_JSON=$(awk -v lim="$limit" '$2 ~ /^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/ {
            if (n>=lim) exit
            host=$4; gsub(/["\\]/,"",host)
            cid=$5; gsub(/["\\]/,"",cid)
            printf "%s{\"mac\":\"%s\",\"ip\":\"%s\",\"hostname\":\"%s\",\"expiry\":\"%s\",\"client_id\":\"%s\"}",
                (n++?",":""), $2, $3, host, $1, cid }' "$f" 2>/dev/null)
        break
    done
    IFS=$oldifs
    LEASE_COUNT=$LEASE_TOTAL
    [ "$LEASE_COUNT" -gt "$limit" ] 2>/dev/null && LEASE_COUNT=$limit
}

tool_dhcp_leases() { # ARGS_JSON
    local limit
    limit=$(jget_raw "$1" limit)
    case "$limit" in ''|*[!0-9]*) limit=200;; esac
    [ "$limit" -ge 1 ] || limit=1; [ "$limit" -le 500 ] || limit=500
    parse_dhcp_leases "$limit"
    printf '{"source":%s,"count":%s,"total":%s,"leases":[%s]}' \
        "$(jstr "$LEASE_SOURCE")" "$(jnum "$LEASE_COUNT")" \
        "$(jnum "$LEASE_TOTAL")" "$LEASES_JSON"
}

tool_arp_table() { # ARGS_JSON, optional device filter
    local dev arp neigh arp_file
    dev=$(jget_str "$1" device)
    case "$dev" in *[!A-Za-z0-9_.-]*) printf '{"error":"invalid device name"}'; return 1;; esac
    arp_file=${IKUAIMCP_ARP_FILE:-/proc/net/arp}
    arp=$(awk -v dev="$dev" 'NR>1 && (dev=="" || $6==dev) {
        printf "%s{\"ip\":\"%s\",\"hw_type\":\"%s\",\"flags\":\"%s\",\"mac\":\"%s\",\"mask\":\"%s\",\"device\":\"%s\"}",
            (n++?",":""), $1, $2, $3, $4, $5, $6 }' "$arp_file" 2>/dev/null)
    if [ -n "$dev" ]; then
        neigh=$(ip neigh show dev "$dev" 2>/dev/null | lines_json 200)
    else
        neigh=$(ip neigh show 2>/dev/null | lines_json 200)
    fi
    [ -n "$neigh" ] || neigh="[]"
    printf '{"device":%s,"arp":[%s],"neighbours":%s}' "$(jstr "$dev")" "$arp" "$neigh"
}

iface_snapshot() { # optional device -> "name rx tx rxp txp rxe txe rxd txd" lines
    local want=$1 d name
    for d in /sys/class/net/*; do
        [ -d "$d" ] || continue
        name=$(basename "$d")
        [ -n "$want" ] && [ "$name" != "$want" ] && continue
        printf '%s %s %s %s %s %s %s %s %s\n' "$name" \
            "$(cat "$d/statistics/rx_bytes" 2>/dev/null || echo 0)" \
            "$(cat "$d/statistics/tx_bytes" 2>/dev/null || echo 0)" \
            "$(cat "$d/statistics/rx_packets" 2>/dev/null || echo 0)" \
            "$(cat "$d/statistics/tx_packets" 2>/dev/null || echo 0)" \
            "$(cat "$d/statistics/rx_errors" 2>/dev/null || echo 0)" \
            "$(cat "$d/statistics/tx_errors" 2>/dev/null || echo 0)" \
            "$(cat "$d/statistics/rx_dropped" 2>/dev/null || echo 0)" \
            "$(cat "$d/statistics/tx_dropped" 2>/dev/null || echo 0)"
    done
}

tool_iface_traffic() { # ARGS_JSON: device?, sample_seconds? (0-5, rate)
    local dev sample first second out=""
    dev=$(jget_str "$1" device)
    case "$dev" in *[!A-Za-z0-9_.-]*) printf '{"error":"invalid device name"}'; return 1;; esac
    if [ -n "$dev" ] && [ ! -d "/sys/class/net/$dev" ]; then
        printf '{"error":"no such interface: %s"}' "$(jesc "$dev")"; return 1
    fi
    sample=$(jget_raw "$1" sample_seconds)
    case "$sample" in ''|*[!0-9]*) sample=0;; esac
    [ "$sample" -le 5 ] || sample=5
    first=$(iface_snapshot "$dev")
    if [ "$sample" -gt 0 ]; then
        sleep "$sample"
        second=$(iface_snapshot "$dev")
    else
        second=$first
    fi
    local name rx tx rxp txp rxe txe rxd txd state mac ipv4 line frx ftx rx_bps tx_bps
    printf '%s\n' "$second" | while read -r name rx tx rxp txp rxe txe rxd txd; do
        [ -n "$name" ] || continue
        state=$(cat "/sys/class/net/$name/operstate" 2>/dev/null)
        mac=$(cat "/sys/class/net/$name/address" 2>/dev/null)
        ipv4=$(ip -4 -o addr show dev "$name" 2>/dev/null | awk '{print $4; exit}')
        rx_bps=0; tx_bps=0
        if [ "$sample" -gt 0 ]; then
            line=$(printf %s "$first" | awk -v n="$name" '$1==n{print $2, $3; exit}')
            frx=$(printf %s "$line" | awk '{print $1}'); ftx=$(printf %s "$line" | awk '{print $2}')
            rx_bps=$(awk -v a="${frx:-0}" -v b="$rx" -v s="$sample" 'BEGIN{d=b-a; if(d<0)d=0; printf "%.0f", d/s}')
            tx_bps=$(awk -v a="${ftx:-0}" -v b="$tx" -v s="$sample" 'BEGIN{d=b-a; if(d<0)d=0; printf "%.0f", d/s}')
        fi
        printf '%s{"name":%s,"state":%s,"mac":%s,"ipv4":%s,"rx_bytes":%s,"tx_bytes":%s,"rx_packets":%s,"tx_packets":%s,"rx_errors":%s,"tx_errors":%s,"rx_dropped":%s,"tx_dropped":%s,"rx_bytes_per_sec":%s,"tx_bytes_per_sec":%s}\n' \
            "" "$(jstr "$name")" "$(jstr "$state")" "$(jstr "$mac")" "$(jstr "$ipv4")" \
            "$(jnum "$rx")" "$(jnum "$tx")" "$(jnum "$rxp")" "$(jnum "$txp")" \
            "$(jnum "$rxe")" "$(jnum "$txe")" "$(jnum "$rxd")" "$(jnum "$txd")" \
            "$(jnum "$rx_bps")" "$(jnum "$tx_bps")"
    done > "${TMPDIR:-/tmp}/.ikuaimcp-iface.$$"
    out=$(awk 'BEGIN{ORS=""} {if(NR>1)printf ","; printf "%s",$0}' "${TMPDIR:-/tmp}/.ikuaimcp-iface.$$" 2>/dev/null)
    rm -f "${TMPDIR:-/tmp}/.ikuaimcp-iface.$$"
    printf '{"sample_seconds":%s,"interfaces":[%s]}' "$sample" "$out"
}

tool_dns_status() {
    local resolv ns search listeners procs p pid hosts_count
    resolv=${IKUAIMCP_RESOLV_CONF:-/etc/resolv.conf}
    ns=$(awk '$1=="nameserver"{print $2}' "$resolv" 2>/dev/null | lines_json 20)
    search=$(awk '$1=="search"||$1=="domain"{$1=""; sub(/^ /,""); print}' "$resolv" 2>/dev/null | lines_json 10)
    if command -v ss >/dev/null 2>&1; then
        listeners=$(ss -lunpt 2>/dev/null | grep -E '[:.]53[[:space:]]' | lines_json 50)
    elif command -v netstat >/dev/null 2>&1; then
        listeners=$(netstat -lunp 2>/dev/null | grep -E '[:.]53[[:space:]]' | lines_json 50)
    else
        listeners="[]"
    fi
    [ -n "$listeners" ] || listeners="[]"
    procs=""
    for p in dnsmasq smartdns mosdns AdGuardHome unbound named; do
        pid=$(pgrep -x "$p" 2>/dev/null | head -n 1)
        case "$pid" in ''|*[!0-9]*) continue;; esac
        [ -n "$procs" ] && procs="$procs,"
        procs="$procs{\"name\":$(jstr "$p"),\"pid\":$pid}"
    done
    hosts_count=$(grep -cvE '^[[:space:]]*(#|$)' "${IKUAIMCP_HOSTS_FILE:-/etc/hosts}" 2>/dev/null)
    printf '{"resolv_conf":%s,"nameservers":%s,"search":%s,"port53_listeners":%s,"dns_processes":[%s],"hosts_entries":%s}' \
        "$(jstr "$resolv")" "${ns:-[]}" "${search:-[]}" "$listeners" "$procs" "$(jnum "$hosts_count")"
}

tool_firewall_rules() { # ARGS_JSON: table?, family?(v4|v6|both), limit?
    local table family limit out="" fam bin rules total shown trunc avail note
    table=$(jget_str "$1" table); [ -n "$table" ] || table=filter
    case "$table" in filter|nat|mangle|raw) ;; *)
        printf '{"error":"table must be filter|nat|mangle|raw"}'; return 1;; esac
    family=$(jget_str "$1" family); [ -n "$family" ] || family=both
    case "$family" in v4|v6|both) ;; *)
        printf '{"error":"family must be v4|v6|both"}'; return 1;; esac
    limit=$(jget_raw "$1" limit)
    case "$limit" in ''|*[!0-9]*) limit=200;; esac
    [ "$limit" -ge 1 ] || limit=1; [ "$limit" -le 500 ] || limit=500
    for fam in v4 v6; do
        [ "$family" = "both" ] || [ "$family" = "$fam" ] || continue
        bin=iptables; [ "$fam" = "v6" ] && bin=ip6tables
        avail=false; note=""; rules="[]"; total=0; shown=0; trunc=false
        if ! command -v "$bin" >/dev/null 2>&1; then
            note="$bin not found"
        else
            local raw rc
            if command -v timeout >/dev/null 2>&1; then
                raw=$(timeout 5 "$bin" -t "$table" -S 2>&1); rc=$?
            else
                raw=$("$bin" -t "$table" -S 2>&1); rc=$?
            fi
            if [ $rc -ne 0 ]; then
                note=$(printf %s "$raw" | head -n 1)
            else
                avail=true
                total=$(printf %s "$raw" | grep -c .)
                shown=$total; [ "$shown" -gt "$limit" ] && { shown=$limit; trunc=true; }
                rules=$(printf %s "$raw" | lines_json "$limit")
                [ -n "$rules" ] || rules="[]"
            fi
        fi
        [ -n "$out" ] && out="$out,"
        out="$out{\"family\":\"$fam\",\"table\":$(jstr "$table"),\"available\":$avail,\"note\":$(jstr "$note"),\"total_rules\":$(jnum "$total"),\"shown\":$(jnum "$shown"),\"truncated\":$trunc,\"rules\":$rules}"
    done
    printf '{"tables":[%s]}' "$out"
}

tool_dhcp_status() { # DHCP service: daemon, udp/67 listener, pools, leases
    local pid listeners ranges range_count files f oldifs
    pid=$(pgrep -x dnsmasq 2>/dev/null | head -n 1)
    [ -n "$pid" ] || pid=$(pgrep -x ik_dhcpd 2>/dev/null | head -n 1)
    case "$pid" in ''|*[!0-9]*) pid="";; esac
    if command -v ss >/dev/null 2>&1; then
        listeners=$(ss -lunp 2>/dev/null | grep -E '[:.]67[[:space:]]' | lines_json 20)
    elif command -v netstat >/dev/null 2>&1; then
        listeners=$(netstat -lunp 2>/dev/null | grep -E '[:.]67[[:space:]]' | lines_json 20)
    else
        listeners="[]"
    fi
    [ -n "$listeners" ] || listeners="[]"
    files=${IKUAIMCP_DHCP_CONF_FILES:-"/etc/dnsmasq.conf:/etc/dnsmasq.d/*.conf:/etc/mnt/ikuai/dnsmasq.conf:/tmp/dnsmasq.conf"}
    ranges=""; range_count=0
    oldifs=$IFS; IFS=:
    for f in $files; do
        [ -f "$f" ] || continue
        local found
        found=$(grep -hE '^[[:space:]]*dhcp-(range|host|option)=' "$f" 2>/dev/null)
        [ -n "$found" ] || continue
        range_count=$((range_count + $(printf %s "$found" | grep -c .)))
        ranges="$ranges
$found"
    done
    IFS=$oldifs
    local ranges_json
    ranges_json=$(printf %s "$ranges" | grep . | lines_json 50)
    [ -n "$ranges_json" ] || ranges_json="[]"
    parse_dhcp_leases 5
    printf '{"dhcp_daemon_pid":%s,"udp67_listeners":%s,"dhcp_config_lines":%s,"dhcp_config_total":%s,"lease_source":%s,"lease_total":%s}' \
        "$(jnum "${pid:-0}")" "$listeners" "$ranges_json" \
        "$(jnum "$range_count")" "$(jstr "$LEASE_SOURCE")" \
        "$(jnum "$LEASE_TOTAL")"
}

tool_stream_rules() { # 分流: policy routing rules + per-table routes + mangle marks
    local limit rules4 rules6 routes mark_lines mark_total
    limit=$(jget_raw "$1" limit)
    case "$limit" in ''|*[!0-9]*) limit=100;; esac
    [ "$limit" -ge 1 ] || limit=1; [ "$limit" -le 500 ] || limit=500
    rules4=$(ip rule show 2>/dev/null | lines_json "$limit")
    rules6=$(ip -6 rule show 2>/dev/null | lines_json "$limit")
    routes=$(ip route show table all 2>/dev/null | grep -vE '^(local|broadcast) ' | lines_json "$limit")
    mark_total=0; mark_lines="[]"
    if command -v iptables >/dev/null 2>&1; then
        local raw
        raw=$(iptables -t mangle -S 2>/dev/null | grep -E 'MARK|CONNMARK')
        mark_total=$(printf %s "$raw" | grep -c .)
        [ -n "$raw" ] || mark_total=0
        mark_lines=$(printf %s "$raw" | lines_json "$limit")
        [ -n "$mark_lines" ] || mark_lines="[]"
    fi
    printf '{"ip_rules_v4":%s,"ip_rules_v6":%s,"routes_all_tables":%s,"mangle_mark_total":%s,"mangle_mark_rules":%s}' \
        "${rules4:-[]}" "${rules6:-[]}" "${routes:-[]}" \
        "$(jnum "$mark_total")" "$mark_lines"
}

tool_qos_status() { # 流控: tc qdisc/class (HTB etc.) per interface, capped
    local limit qdisc classes avail=false note=""
    limit=$(jget_raw "$1" limit)
    case "$limit" in ''|*[!0-9]*) limit=100;; esac
    [ "$limit" -ge 1 ] || limit=1; [ "$limit" -le 500 ] || limit=500
    qdisc="[]"; classes="[]"
    if ! command -v tc >/dev/null 2>&1; then
        note="tc not found"
    else
        avail=true
        qdisc=$(tc qdisc show 2>/dev/null | lines_json "$limit")
        classes=$(tc class show dev "$(ip route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1); exit}')" 2>/dev/null | lines_json "$limit")
        [ -n "$qdisc" ] || qdisc="[]"
        [ -n "$classes" ] || classes="[]"
    fi
    printf '{"available":%s,"note":%s,"qdiscs":%s,"default_dev_classes":%s}' \
        "$avail" "$(jstr "$note")" "$qdisc" "$classes"
}

tool_conntrack_status() { # connection tracking count/max + protocol mix
    local count max protos src
    count=$(cat /proc/sys/net/netfilter/nf_conntrack_count 2>/dev/null)
    max=$(cat /proc/sys/net/netfilter/nf_conntrack_max 2>/dev/null)
    src=${IKUAIMCP_CONNTRACK_FILE:-/proc/net/nf_conntrack}
    protos="[]"
    if [ -r "$src" ]; then
        protos=$(head -n 20000 "$src" 2>/dev/null | awk '{p="other"; for(i=1;i<=NF;i++) if($i ~ /^(tcp|udp|icmp|icmpv6|sctp|gre|esp)$/){p=$i; break} c[p]++} END{
            n=0; for (p in c) { printf "%s{\"protocol\":\"%s\",\"count\":%d}", (n++?",":""), p, c[p] } }')
        protos="[$protos]"
    fi
    printf '{"count":%s,"max":%s,"protocols_sampled":%s}' \
        "$(jnum "${count:-0}")" "$(jnum "${max:-0}")" "$protos"
}

tool_listening_ports() { # ARGS_JSON: protocol?(tcp|udp|all) limit?
    local proto limit lines total
    proto=$(jget_str "$1" protocol); [ -n "$proto" ] || proto=all
    case "$proto" in tcp|udp|all) ;; *)
        printf '{"error":"protocol must be tcp|udp|all"}'; return 1;; esac
    limit=$(jget_raw "$1" limit)
    case "$limit" in ''|*[!0-9]*) limit=200;; esac
    [ "$limit" -ge 1 ] || limit=1; [ "$limit" -le 500 ] || limit=500
    local raw=""
    if command -v ss >/dev/null 2>&1; then
        case "$proto" in
            tcp) raw=$(ss -lntp 2>/dev/null);;
            udp) raw=$(ss -lnup 2>/dev/null);;
            all) raw=$(ss -lntup 2>/dev/null);;
        esac
    elif command -v netstat >/dev/null 2>&1; then
        case "$proto" in
            tcp) raw=$(netstat -lntp 2>/dev/null);;
            udp) raw=$(netstat -lnup 2>/dev/null);;
            all) raw=$(netstat -lntup 2>/dev/null);;
        esac
    fi
    total=$(printf %s "$raw" | grep -c .)
    [ -n "$raw" ] || total=0
    lines=$(printf %s "$raw" | lines_json "$limit")
    [ -n "$lines" ] || lines="[]"
    printf '{"protocol":%s,"total_lines":%s,"listeners":%s}' \
        "$(jstr "$proto")" "$(jnum "$total")" "$lines"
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

tool_plugin_control() { # ACTION(start|restart|stop) ARGS_JSON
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

tool_plugin_call() { # ARGS_JSON: name action param{flat} confirm
    # Invoke a plugin backend action (the same functions its web page
    # calls via /Action/call, e.g. wireguard show/add_peer/selftest).
    # Params are passed three ways for framework compatibility: as
    # environment variables, as JSON on stdin, and as $2. Param keys and
    # values are whitelist-validated; audit logs name+action only, never
    # param values (they may contain secrets). Refuses ikuaimcp itself
    # (its show would expose the MCP token) and lifecycle actions.
    local args=$1 name action confirm script out rc param_obj env_lines head
    head=$(printf %s "$args" | awk '{s=s $0} END{i=index(s,"\"param\""); if(i) printf "%s", substr(s,1,i-1); else printf "%s", s}')
    name=$(jget_str "$head" name); action=$(jget_str "$head" action)
    confirm=$(jget_raw "$args" confirm)
    require_write "plugin_call" "$confirm" || return 1
    case "$name" in ''|*[!A-Za-z0-9_-]*)
        printf '{"error":"invalid plugin name"}'; return 1;; esac
    case "$action" in ''|*[!A-Za-z0-9_-]*)
        printf '{"error":"invalid action"}'; return 1;; esac
    if [ "$name" = "ikuaimcp" ]; then
        printf '{"error":"refusing to call ikuaimcp itself; use the plugin page"}'
        return 1
    fi
    case "$action" in start|stop|restart|boot|install|uninstall)
        printf '{"error":"use plugin_start/plugin_stop/plugin_restart for lifecycle actions"}'
        return 1;; esac
    script="/usr/ikuai/script/plugin_$name.sh"
    [ -x "$script" ] || script="$EXT_PLUGIN_INSTALL_DIR/$name/script/service.sh"
    if [ ! -x "$script" ]; then
        printf '{"error":"plugin not found: %s"}' "$(jesc "$name")"; return 1
    fi
    param_obj=$(printf %s "$args" | awk '{s=s $0} END{
        i=index(s,"\"param\""); if(!i){print "{}"; exit}
        s=substr(s,i+7); j=index(s,"{"); if(!j){print "{}"; exit}
        s=substr(s,j); depth=0; instr=0
        for(k=1;k<=length(s);k++){c=substr(s,k,1)
            if(instr){ if(c=="\\") k++; else if(c=="\"") instr=0 }
            else if(c=="\"") instr=1
            else if(c=="{") depth++
            else if(c=="}"){ depth--; if(depth==0){ print substr(s,1,k); exit } } }
        print "{}" }')
    env_lines=$(printf %s "$param_obj" | awk '{
        s=s $0 } END{
        n=length(s); i=2; count=0
        while(i<=n){
            while(i<=n && substr(s,i,1) ~ /[ \t,]/) i++
            if(i>n || substr(s,i,1)=="}") break
            if(substr(s,i,1)!="\""){ print "ERROR bad param key"; exit }
            i++; key=""
            while(i<=n && substr(s,i,1)!="\""){ key=key substr(s,i,1); i++ }
            i++
            while(i<=n && substr(s,i,1) ~ /[ \t:]/) i++
            if(substr(s,i,1)=="\""){
                i++; val=""
                while(i<=n && substr(s,i,1)!="\""){
                    c=substr(s,i,1)
                    if(c=="\\"){ i++; val=val substr(s,i,1) } else val=val c
                    i++ }
                i++
            } else {
                val=""
                while(i<=n && substr(s,i,1) ~ /[A-Za-z0-9.+-]/){ val=val substr(s,i,1); i++ }
            }
            if(key !~ /^[A-Za-z_][A-Za-z0-9_]*$/){ print "ERROR bad param key"; exit }
            if(val ~ /[^A-Za-z0-9._:\/,=+-]/){ print "ERROR bad param value for " key; exit }
            if(length(val)>512){ print "ERROR param value too long for " key; exit }
            count++; if(count>32){ print "ERROR too many params"; exit }
            print key "=" val
        } }')
    case "$env_lines" in ERROR*)
        printf '{"error":"%s"}' "$(jesc "$env_lines")"; return 1;; esac
    audit_log "EXEC plugin_call name=$name action=$action"
    set --
    if [ -n "$env_lines" ]; then
        while IFS= read -r kv; do
            [ -n "$kv" ] && set -- "$@" "$kv"
        done <<EOF
$env_lines
EOF
    fi
    if command -v timeout >/dev/null 2>&1; then
        out=$(printf %s "$param_obj" | timeout 60 env "$@" "$script" "$action" "$param_obj" 2>&1); rc=$?
    else
        out=$(printf %s "$param_obj" | env "$@" "$script" "$action" "$param_obj" 2>&1); rc=$?
    fi
    out=$(printf %s "$out" | tail -c 16384)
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

fw_fetch() { # URL OUTFILE MAXTIME -> curl, fallback wget
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 10 --max-time "$3" -o "$2" "$1" 2>/dev/null
    elif command -v wget >/dev/null 2>&1; then
        wget -q -T "$3" -O "$2" "$1" 2>/dev/null
    else
        return 127
    fi
}

tool_firmware_upgrade() { # ARGS_JSON
    # variant: nocloud|cloudtoggle (required unless url given)
    # fix: integer, default = mirror version.json "fix"
    # mirror: base URL, default $IKUAIMCP_FW_MIRROR or http://192.168.2.3:18080
    # url: full BIN URL override; md5: expected MD5 (default: fetch <url>.md5)
    # dry_run: download+verify only; reboot: default true (5s after success)
    local confirm variant fix mirror url md5 dry reboot
    confirm=$(jget_raw "$1" confirm)
    require_write "firmware_upgrade" "$confirm" || return 1
    variant=$(jget_str "$1" variant)
    fix=$(jget_raw "$1" fix)
    mirror=$(jget_str "$1" mirror)
    url=$(jget_str "$1" url)
    md5=$(jget_str "$1" md5)
    dry=$(jget_raw "$1" dry_run)
    reboot=$(jget_raw "$1" reboot)
    [ -n "$mirror" ] || mirror=${IKUAIMCP_FW_MIRROR:-http://192.168.2.3:18080}
    mirror=$(printf %s "$mirror" | sed 's:/*$::')
    case "$mirror" in http://*|https://*) ;; *)
        printf '{"error":"mirror must be http(s) URL"}'; return 1;; esac
    case "$mirror$url" in *\"*|*"'"*|*'`'*|*'\\'*|*' '*|*'$('*)
        printf '{"error":"illegal character in mirror/url"}'; return 1;; esac
    if [ -z "$url" ]; then
        case "$variant" in nocloud|cloudtoggle) ;; *)
            printf '{"error":"variant must be nocloud or cloudtoggle (or give url)"}'
            return 1;; esac
        if [ -z "$fix" ]; then
            local vjson
            vjson=$(fw_fetch "$mirror/version.json" - 15 2>/dev/null) || vjson=""
            [ -n "$vjson" ] || vjson=$(curl -fsSL --connect-timeout 5 --max-time 15 \
                "$mirror/version.json" 2>/dev/null)
            fix=$(printf %s "$vjson" | sed -n 's/.*"fix"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n1)
        fi
        case "$fix" in ''|*[!0-9]*)
            printf '{"error":"fix unknown: give fix or make %s/version.json reachable"}' \
                "$(jesc "$mirror")"; return 1;; esac
        url="$mirror/firmware/iKuai8_x64_4.0.318_Build202611301430-shell-plugins-fix${fix}-${variant}.bin"
    else
        case "$url" in http://*.bin|https://*.bin) ;; *)
            printf '{"error":"url must be http(s) and end with .bin"}'; return 1;; esac
        [ -n "$variant" ] || variant="custom"
    fi
    local file base tmpdir lockdir
    base=$(basename "$url")
    tmpdir=${IKUAIMCP_FW_TMPDIR:-/tmp}
    file="$tmpdir/ikuaimcp-fw-$$.bin"
    lockdir="$tmpdir/ikuaimcp-fw.lock"
    if ! mkdir "$lockdir" 2>/dev/null; then
        printf '{"error":"another firmware_upgrade is already running"}'; return 1
    fi
    # expected MD5: argument wins, else <url>.md5 sidecar on the mirror
    if [ -z "$md5" ]; then
        md5=$(curl -fsSL --connect-timeout 5 --max-time 15 "$url.md5" 2>/dev/null \
            | awk '{print $1; exit}')
        [ -n "$md5" ] || md5=$(wget -q -T 15 -O - "$url.md5" 2>/dev/null \
            | awk '{print $1; exit}')
    fi
    md5=$(printf %s "$md5" | tr 'A-Z' 'a-z')
    case "$md5" in *[!0-9a-f]*|'')
        rmdir "$lockdir" 2>/dev/null
        printf '{"error":"expected md5 unknown: give md5 or publish %s.md5"}' \
            "$(jesc "$url")"; return 1;; esac
    if [ ${#md5} -ne 32 ]; then
        rmdir "$lockdir" 2>/dev/null
        printf '{"error":"md5 must be 32 hex chars"}'; return 1
    fi
    audit_log "EXEC firmware_upgrade variant=$variant fix=${fix:-custom} url=$url md5=$md5 dry_run=${dry:-false}"
    if ! fw_fetch "$url" "$file" 600; then
        rm -f "$file"; rmdir "$lockdir" 2>/dev/null
        audit_log "FAIL firmware_upgrade download url=$url"
        printf '{"error":"download failed: %s"}' "$(jesc "$url")"; return 1
    fi
    local size got
    size=$(wc -c < "$file" 2>/dev/null | tr -d ' ')
    case "$size" in ''|*[!0-9]*) size=0;; esac
    if [ "$size" -lt 10485760 ]; then
        rm -f "$file"; rmdir "$lockdir" 2>/dev/null
        audit_log "FAIL firmware_upgrade size=$size url=$url"
        printf '{"error":"downloaded file too small: %s bytes"}' "$size"; return 1
    fi
    got=$(md5sum "$file" 2>/dev/null | awk '{print $1}')
    if [ "$got" != "$md5" ]; then
        rm -f "$file"; rmdir "$lockdir" 2>/dev/null
        audit_log "FAIL firmware_upgrade md5 mismatch got=$got want=$md5"
        printf '{"error":"md5 mismatch","got":%s,"want":%s}' \
            "$(jstr "$got")" "$(jstr "$md5")"; return 1
    fi
    if [ "$dry" = "true" ]; then
        rm -f "$file"; rmdir "$lockdir" 2>/dev/null
        audit_log "OK firmware_upgrade dry_run verified md5=$md5 size=$size"
        printf '{"ok":true,"dry_run":true,"variant":%s,"fix":%s,"url":%s,"file":%s,"size":%s,"md5":%s,"verified":true}' \
            "$(jstr "$variant")" "$(jnum "${fix:-0}")" "$(jstr "$url")" \
            "$(jstr "$base")" "$size" "$(jstr "$md5")"
        return 0
    fi
    # Official upgrade path: upgrade.sh autoupgrade = __parse_file (header/
    # md5/sha256/firmwareid checks) + __upgrade_x86 -> /sbin/sysupgrade.
    # It deletes the source BIN itself.
    local out rc
    if [ -n "$IKUAIMCP_UPGRADE_CMD" ]; then
        out=$($IKUAIMCP_UPGRADE_CMD "$file" </dev/null 2>&1); rc=$?
    else
        out=$(/usr/ikuai/script/upgrade.sh autoupgrade "$file" </dev/null 2>&1); rc=$?
    fi
    out=$(printf %s "$out" | tail -c 4096)
    rm -f "$file"
    if [ $rc -ne 0 ]; then
        rmdir "$lockdir" 2>/dev/null
        audit_log "FAIL firmware_upgrade autoupgrade rc=$rc"
        printf '{"error":"official upgrade failed","exit_code":%s,"output":%s}' \
            "$rc" "$(jstr "$out")"; return 1
    fi
    local reboot_scheduled=false
    if [ "$reboot" != "false" ]; then
        reboot_scheduled=true
        if [ -n "$IKUAIMCP_REBOOT_CMD" ]; then
            $IKUAIMCP_REBOOT_CMD </dev/null >/dev/null 2>&1
        elif command -v setsid >/dev/null 2>&1; then
            setsid /bin/sh -c 'sleep 5; sync; /sbin/reboot' </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- &
        else
            ( trap '' HUP; sleep 5; sync; /sbin/reboot ) \
                </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- &
        fi
    fi
    audit_log "OK firmware_upgrade applied variant=$variant fix=${fix:-custom} md5=$md5 reboot=$reboot_scheduled"
    printf '{"ok":true,"variant":%s,"fix":%s,"url":%s,"file":%s,"size":%s,"md5":%s,"verified":true,"upgrade_exit_code":0,"output":%s,"reboot_scheduled":%s,"reboot_in_seconds":5}' \
        "$(jstr "$variant")" "$(jnum "${fix:-0}")" "$(jstr "$url")" \
        "$(jstr "$base")" "$size" "$(jstr "$md5")" "$(jstr "$out")" \
        "$reboot_scheduled"
    return 0
}

# ---------- plugin_install / plugin_update ----------
# Download ipk from a plugin source (default fnOS mirror), verify tar +
# metadata name/version, stage-extract, backup old, swap in, run
# install.sh new|upgrade, restart if it was running. Self-update of
# ikuaimcp: install.sh itself schedules a detached (setsid) restart when
# the old listener is running, so the listener/service copy refresh to
# the new code automatically; no second restart is scheduled here.
pkg_field() { # FILE KEY -> first "KEY": "value"
    sed -n "s/.*\"$2\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p" "$1" 2>/dev/null | head -n1
}
source_entry() { # PLUGINS_JSON NAME -> "version build compat_all(0/1)"
    awk -v name="$2" '
        /"name"[[:space:]]*:/ { cur=$0; sub(/.*"name"[[:space:]]*:[[:space:]]*"/,"",cur); sub(/".*/,"",cur);
            if (cur==name) { found=1; ver=""; build=""; all=0 } else if (found && ver!="") exit }
        found && /"version"[[:space:]]*:/ && ver=="" { v=$0; sub(/.*"version"[[:space:]]*:[[:space:]]*"/,"",v); sub(/".*/,"",v); ver=v }
        found && /"build"[[:space:]]*:/ && build=="" { b=$0; sub(/.*"build"[[:space:]]*:[[:space:]]*"?/,"",b); sub(/[^0-9].*/,"",b); build=b }
        found && /"compatibility"/ { incomp=1 }
        found && incomp && /"all"/ { all=1 }
        found && incomp && /\]/ { incomp=0; if (ver!="" && build!="") { print ver, build, all; exit } }
        END { if (found && ver!="" && build!="") print ver, build, all }' "$1" 2>/dev/null | head -n1
}
tool_plugin_install() { # MODE(install|update) ARGS_JSON
    local mode=$1 name confirm source version build dry
    name=$(jget_str "$2" name); confirm=$(jget_raw "$2" confirm)
    source=$(jget_str "$2" source); version=$(jget_str "$2" version)
    build=$(jget_str "$2" build); dry=$(jget_raw "$2" dry_run)
    [ -n "$name" ] || name=ikuaimcp
    require_write "plugin_$mode" "$confirm" || return 1
    case "$name" in ''|*[!A-Za-z0-9_-]*)
        printf '{"error":"invalid plugin name"}'; return 1;; esac
    [ -n "$source" ] || source=${IKUAIMCP_PLUGIN_SOURCE:-http://192.168.2.3:18080}
    source=$(printf %s "$source" | sed 's:/*$::')
    case "$source" in http://*|https://*) ;; *)
        printf '{"error":"source must be http(s) URL"}'; return 1;; esac
    case "$source" in *'"'*|*"'"*|*'`'*|*'\'*|*' '*|*'$('*)
        printf '{"error":"illegal character in source"}'; return 1;; esac
    case "$version" in *[!0-9.]*)
        printf '{"error":"invalid version"}'; return 1;; esac
    case "$build" in *[!0-9]*)
        printf '{"error":"invalid build"}'; return 1;; esac
    local install_dir=${EXT_PLUGIN_INSTALL_DIR:-/etc/log/plugins/installed}
    local curver="" was_running=false
    [ -f "$install_dir/$name/html/metadata.json" ] && \
        curver=$(pkg_field "$install_dir/$name/html/metadata.json" version)
    if [ "$mode" = update ] && [ -z "$curver" ]; then
        printf '{"error":"plugin not installed: %s (use plugin_install)"}' "$(jesc "$name")"
        return 1
    fi
    local tmpdir=${IKUAIMCP_FW_TMPDIR:-/tmp}
    local lockdir="$tmpdir/ikuaimcp-pkg.lock"
    if ! mkdir "$lockdir" 2>/dev/null; then
        printf '{"error":"another plugin_install/update is already running"}'; return 1
    fi
    local compat_all=0
    if [ -z "$version" ] || [ -z "$build" ]; then
        local pjson="$tmpdir/ikuaimcp-plugins-$$.json" entry
        if ! fw_fetch "$source/plugins.json?t=$(date +%s 2>/dev/null)" "$pjson" 60; then
            rm -f "$pjson"; rmdir "$lockdir" 2>/dev/null
            printf '{"error":"cannot fetch %s/plugins.json"}' "$(jesc "$source")"; return 1
        fi
        entry=$(source_entry "$pjson" "$name"); rm -f "$pjson"
        [ -n "$version" ] || version=$(printf %s "$entry" | awk '{print $1}')
        [ -n "$build" ] || build=$(printf %s "$entry" | awk '{print $2}')
        compat_all=$(printf %s "$entry" | awk '{print $3}')
        if [ -z "$version" ] || [ -z "$build" ]; then
            rmdir "$lockdir" 2>/dev/null
            printf '{"error":"plugin %s not found in source %s"}' \
                "$(jesc "$name")" "$(jesc "$source")"; return 1
        fi
    fi
    local arch fn url file
    arch=$(uname -m 2>/dev/null); [ -n "$arch" ] || arch=x86_64
    if [ "$compat_all" = 1 ]; then
        fn="plugin-$name-v$version-Build$build.ipk"
    else
        fn="plugin-$name-$arch-v$version-Build$build.ipk"
    fi
    url="$source/ipk/$fn"; file="$tmpdir/$fn"
    audit_log "EXEC plugin_$mode name=$name from=${curver:-none} to=$version build=$build source=$source dry_run=${dry:-false}"
    if ! fw_fetch "$url" "$file" 300; then
        # compat_all unknown when version/build were given: try no-arch name
        if [ "$compat_all" != 1 ] && fw_fetch "$source/ipk/plugin-$name-v$version-Build$build.ipk" "$file" 300; then
            fn="plugin-$name-v$version-Build$build.ipk"; url="$source/ipk/$fn"
        else
            rm -f "$file"; rmdir "$lockdir" 2>/dev/null
            audit_log "FAIL plugin_$mode download url=$url"
            printf '{"error":"download failed: %s"}' "$(jesc "$url")"; return 1
        fi
    fi
    local size; size=$(wc -c < "$file" 2>/dev/null | tr -d ' ')
    case "$size" in ''|*[!0-9]*) size=0;; esac
    if [ "$size" -lt 1024 ] || [ "$size" -gt 104857600 ]; then
        rm -f "$file"; rmdir "$lockdir" 2>/dev/null
        printf '{"error":"ipk size out of range: %s bytes"}' "$size"; return 1
    fi
    # tar safety: no absolute paths, no .. components; metadata must match
    local listing="$tmpdir/ikuaimcp-list-$$.txt"
    if ! tar -tzf "$file" > "$listing" 2>/dev/null; then
        rm -f "$file" "$listing"; rmdir "$lockdir" 2>/dev/null
        printf '{"error":"ipk is not a valid tar.gz"}'; return 1
    fi
    if grep -Eq '^/|(^|/)\.\.(/|$)' "$listing"; then
        rm -f "$file" "$listing"; rmdir "$lockdir" 2>/dev/null
        printf '{"error":"ipk contains unsafe paths"}'; return 1
    fi
    if ! grep -Eq '^\./html/metadata\.json$|^html/metadata\.json$' "$listing"; then
        rm -f "$file" "$listing"; rmdir "$lockdir" 2>/dev/null
        printf '{"error":"ipk missing html/metadata.json"}'; return 1
    fi
    rm -f "$listing"
    local stage="$tmpdir/ikuaimcp-stage-$name-$$"
    rm -rf "$stage"; mkdir -p "$stage"
    if ! tar -xzf "$file" -C "$stage" 2>/dev/null; then
        rm -rf "$stage" "$file"; rmdir "$lockdir" 2>/dev/null
        printf '{"error":"ipk extract failed"}'; return 1
    fi
    rm -f "$file"
    local mname mver
    mname=$(pkg_field "$stage/html/metadata.json" name)
    mver=$(pkg_field "$stage/html/metadata.json" version)
    if [ "$mname" != "$name" ] || [ "$mver" != "$version" ]; then
        rm -rf "$stage"; rmdir "$lockdir" 2>/dev/null
        audit_log "FAIL plugin_$mode metadata mismatch name=$mname version=$mver"
        printf '{"error":"metadata mismatch: got %s %s, want %s %s"}' \
            "$(jesc "$mname")" "$(jesc "$mver")" "$(jesc "$name")" "$(jesc "$version")"
        return 1
    fi
    if [ "$dry" = "true" ]; then
        rm -rf "$stage"; rmdir "$lockdir" 2>/dev/null
        audit_log "OK plugin_$mode dry_run name=$name to=$version"
        printf '{"ok":true,"dry_run":true,"plugin":%s,"from_version":%s,"to_version":%s,"build":%s,"url":%s,"size":%s,"verified":true}' \
            "$(jstr "$name")" "$(jstr "$curver")" "$(jstr "$version")" \
            "$(jstr "$build")" "$(jstr "$url")" "$size"
        return 0
    fi
    # was it running? (pidfile in log dir or our own socat for ikuaimcp)
    if [ "$name" = ikuaimcp ]; then was_running=true
    elif ls "$EXT_PLUGIN_LOG_DIR/$name"/*.pid >/dev/null 2>&1; then
        local pf ppid
        for pf in "$EXT_PLUGIN_LOG_DIR/$name"/*.pid; do
            ppid=$(cat "$pf" 2>/dev/null)
            case "$ppid" in ''|*[!0-9]*) continue;; esac
            kill -0 "$ppid" 2>/dev/null && was_running=true
        done
    fi
    mkdir -p "$install_dir"
    local backup="$install_dir/.$name.bak-$$" action=new
    rm -rf "$backup"
    if [ -d "$install_dir/$name" ]; then
        action=upgrade
        mv "$install_dir/$name" "$backup" || {
            rm -rf "$stage"; rmdir "$lockdir" 2>/dev/null
            printf '{"error":"cannot backup current plugin dir"}'; return 1; }
    fi
    if ! mv "$stage" "$install_dir/$name"; then
        [ -d "$backup" ] && mv "$backup" "$install_dir/$name"
        rmdir "$lockdir" 2>/dev/null
        printf '{"error":"cannot move new plugin into place; rolled back"}'; return 1
    fi
    chmod +x "$install_dir/$name/install.sh" "$install_dir/$name/uninstall.sh" \
        "$install_dir/$name"/script/*.sh 2>/dev/null
    local out rc
    out=$(cd "$install_dir/$name" && ./install.sh "$action" </dev/null 2>&1); rc=$?
    out=$(printf %s "$out" | tail -c 4096)
    if [ $rc -ne 0 ]; then
        rm -rf "$install_dir/$name"
        [ -d "$backup" ] && mv "$backup" "$install_dir/$name"
        rmdir "$lockdir" 2>/dev/null
        audit_log "FAIL plugin_$mode install.sh rc=$rc name=$name rolled_back"
        printf '{"error":"install.sh failed; rolled back","exit_code":%s,"output":%s}' \
            "$rc" "$(jstr "$out")"; return 1
    fi
    rm -rf "$backup"
    rmdir "$lockdir" 2>/dev/null
    local restarted=false
    if [ "$name" = ikuaimcp ]; then
        # install.sh (run above) already scheduled the detached auto-
        # restart of the old listener; scheduling another here would
        # bounce it twice.
        restarted=true
    elif [ "$was_running" = true ]; then
        restarted=true
        local script="/usr/ikuai/script/plugin_$name.sh"
        [ -x "$script" ] || script="$install_dir/$name/script/service.sh"
        "$script" restart </dev/null >/dev/null 2>&1 &
    fi
    audit_log "OK plugin_$mode name=$name from=${curver:-none} to=$version restarted=$restarted"
    printf '{"ok":true,"plugin":%s,"action":%s,"from_version":%s,"to_version":%s,"build":%s,"url":%s,"size":%s,"was_running":%s,"restart_scheduled":%s,"output":%s}' \
        "$(jstr "$name")" "$(jstr "$action")" "$(jstr "$curver")" \
        "$(jstr "$version")" "$(jstr "$build")" "$(jstr "$url")" "$size" \
        "$was_running" "$restarted" "$(jstr "$out")"
    return 0
}

tool_plugin_uninstall() { # ARGS_JSON: name confirm keep_config? dry_run?
    local name confirm keep dry
    name=$(jget_str "$1" name); confirm=$(jget_raw "$1" confirm)
    keep=$(jget_raw "$1" keep_config); dry=$(jget_raw "$1" dry_run)
    require_write "plugin_uninstall" "$confirm" || return 1
    case "$name" in ''|*[!A-Za-z0-9_-]*)
        printf '{"error":"invalid plugin name"}'; return 1;; esac
    if [ "$name" = "ikuaimcp" ]; then
        printf '{"error":"refusing to uninstall ikuaimcp itself; use the plugin page"}'
        return 1
    fi
    local install_dir=${EXT_PLUGIN_INSTALL_DIR:-/etc/log/plugins/installed}
    if [ ! -d "$install_dir/$name" ]; then
        printf '{"error":"plugin not installed: %s"}' "$(jesc "$name")"; return 1
    fi
    local curver=""
    [ -f "$install_dir/$name/html/metadata.json" ] && \
        curver=$(pkg_field "$install_dir/$name/html/metadata.json" version)
    if [ "$dry" = "true" ]; then
        printf '{"ok":true,"dry_run":true,"plugin":%s,"version":%s,"keep_config":%s}' \
            "$(jstr "$name")" "$(jstr "$curver")" \
            "$([ "$keep" = "true" ] && echo true || echo false)"
        return 0
    fi
    local tmpdir=${IKUAIMCP_FW_TMPDIR:-/tmp}
    local lockdir="$tmpdir/ikuaimcp-pkg.lock"
    if ! mkdir "$lockdir" 2>/dev/null; then
        printf '{"error":"another plugin_install/update/uninstall is already running"}'
        return 1
    fi
    audit_log "EXEC plugin_uninstall name=$name version=${curver:-unknown} keep_config=${keep:-false}"
    # preserve config across uninstall.sh when asked
    local cfg_backup=""
    if [ "$keep" = "true" ] && [ -d "$EXT_PLUGIN_CONFIG_DIR/$name" ]; then
        cfg_backup="$tmpdir/ikuaimcp-cfg-$name-$$"
        rm -rf "$cfg_backup"
        cp -a "$EXT_PLUGIN_CONFIG_DIR/$name" "$cfg_backup" 2>/dev/null || cfg_backup=""
    fi
    # stop first, then the plugin's own uninstall.sh, then verify/clean
    # any leftovers with the same paths uninstall.sh is expected to remove
    local script="/usr/ikuai/script/plugin_$name.sh"
    [ -x "$script" ] && "$script" stop </dev/null >/dev/null 2>&1
    local out="" rc=0
    if [ -x "$install_dir/$name/uninstall.sh" ]; then
        out=$(cd "$install_dir/$name" && ./uninstall.sh </dev/null 2>&1); rc=$?
        out=$(printf %s "$out" | tail -c 4096)
    fi
    rm -rf "/usr/ikuai/www/plugins/$name" \
        "$EXT_PLUGIN_LOG_DIR/$name" "$install_dir/$name"
    rm -f "/usr/ikuai/function/plugin_$name" \
        "/usr/ikuai/script/plugin_$name.sh" "$EXT_PLUGIN_IPK_DIR/$name.ipk"
    if [ "$keep" = "true" ]; then
        if [ -n "$cfg_backup" ] && [ -d "$cfg_backup" ]; then
            mkdir -p "$EXT_PLUGIN_CONFIG_DIR"
            rm -rf "$EXT_PLUGIN_CONFIG_DIR/$name"
            mv "$cfg_backup" "$EXT_PLUGIN_CONFIG_DIR/$name"
        fi
    else
        rm -rf "$EXT_PLUGIN_CONFIG_DIR/$name"
    fi
    rmdir "$lockdir" 2>/dev/null
    if [ -d "$install_dir/$name" ]; then
        audit_log "FAIL plugin_uninstall name=$name still present"
        printf '{"error":"uninstall incomplete: install dir still present","plugin":%s}' \
            "$(jstr "$name")"; return 1
    fi
    audit_log "OK plugin_uninstall name=$name version=${curver:-unknown}"
    printf '{"ok":true,"plugin":%s,"version":%s,"keep_config":%s,"uninstall_exit_code":%s,"output":%s}' \
        "$(jstr "$name")" "$(jstr "$curver")" \
        "$([ "$keep" = "true" ] && echo true || echo false)" "$rc" "$(jstr "$out")"
    return 0
}

tool_system_reboot() {
    local confirm; confirm=$(jget_raw "$1" confirm)
    require_write "system_reboot" "$confirm" || return 1
    audit_log "OK system_reboot"
    if command -v setsid >/dev/null 2>&1; then
        setsid /bin/sh -c 'sleep 5; sync; /sbin/reboot' </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- &
    else
        ( trap '' HUP; sleep 5; sync; /sbin/reboot ) </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- &
    fi
    printf '{"ok":true,"reboot_in_seconds":5}'
}

tool_systool_get() { # control-panel systool.conf effective values (read-only)
    local out="" conf=/etc/mnt/ikuai/systool.conf exists=false
    [ -f "$conf" ] && exists=true
    if [ -x /usr/sbin/iksystool ]; then out=$(/usr/sbin/iksystool get 2>/dev/null); fi
    printf %s "$out" | awk -v exists="$exists" -v conf="$conf" '
      BEGIN{ split("fix_version disable_remote disable_fwupdate plugin_autoupdate web_whitelist plugins_disabled ssh_block_wan audit_enabled auto_check_updates ssh_enabled ssh_running", nums, " ")
             for(i in nums) isnum[nums[i]]=1
             split("fix_version disable_remote disable_fwupdate plugin_autoupdate web_whitelist plugins_disabled ssh_block_wan ssh_banned_ips ssh_ports audit_enabled auto_check_updates ssh_enabled ssh_running ssh_listen", keys, " ") }
      { i=index($0,"="); if(i>0){ k=substr($0,1,i-1); v=substr($0,i+1); val[k]=v } }
      END{ printf "{\"conf_path\":\"%s\",\"conf_exists\":%s", conf, exists
           for(j=1;j<=length(keys);j++){ k=keys[j]; printf ",\"%s\":", k
             if(!(k in val)) printf "null"
             else { v=val[k]
               if(k in isnum){ if(v ~ /^-?[0-9]+$/) printf "%s", v; else printf "null" }
               else { gsub(/\\/,"\\\\",v); gsub(/"/,"\\\"",v); printf "\"%s\"", v } } }
           printf "}" }'
}

