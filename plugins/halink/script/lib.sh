#!/bin/bash
# halink shared helpers (self-implemented): state collection + HA MQTT
# Discovery payloads. Sourced by daemon.sh / handler.sh / mqtt_pub.sh.
# Config vars come from $CONFIG_DIR/list.txt via load_list().

load_list() {
    MQTT_ENABLED=no; MQTT_HOST=""; MQTT_PORT=1883; MQTT_USER=""; MQTT_PASS=""
    MQTT_TOPIC_PREFIX=ikuai; DISCOVERY_PREFIX=homeassistant
    DEVICE_NAME=rrall-iKuai; DEVICE_ID=rrall_ikuai; INTERVAL=30; IFACE=wan1
    [ -f "$CONFIG_DIR/list.txt" ] || return 0
    local line key val
    while IFS= read -r line || [ -n "$line" ]; do
        line=$(printf %s "$line" | tr -d '\r')
        case "$line" in ''|'#'*) continue;; *=*) ;; *) continue;; esac
        key=${line%%=*}; val=${line#*=}
        case "$key" in
            MQTT_ENABLED) MQTT_ENABLED=$val ;;
            MQTT_HOST) MQTT_HOST=$val ;;
            MQTT_PORT) MQTT_PORT=$val ;;
            MQTT_USER) MQTT_USER=$val ;;
            MQTT_PASS) MQTT_PASS=$val ;;
            MQTT_TOPIC_PREFIX) MQTT_TOPIC_PREFIX=$val ;;
            DISCOVERY_PREFIX) DISCOVERY_PREFIX=$val ;;
            DEVICE_NAME) DEVICE_NAME=$val ;;
            DEVICE_ID) DEVICE_ID=$val ;;
            INTERVAL) INTERVAL=$val ;;
            IFACE) IFACE=$val ;;
        esac
    done < "$CONFIG_DIR/list.txt"
    case "$INTERVAL" in ''|*[!0-9]*) INTERVAL=30;; esac
    [ "$INTERVAL" -ge 5 ] && [ "$INTERVAL" -le 3600 ] || INTERVAL=30
    case "$MQTT_PORT" in ''|*[!0-9]*) MQTT_PORT=1883;; esac
}

jesc() {
    printf %s "$1" | awk 'BEGIN{ORS=""} {
        if (NR>1) printf "\\n"
        for (i=1;i<=length($0);i++) { c=substr($0,i,1)
            if (c=="\"") printf "\\\""
            else if (c=="\\") printf "\\\\"
            else if (c=="\t") printf "\\t"
            else if (c=="\r") printf "\\r"
            else if (c<" ") printf " "
            else printf "%s", c } }'
}
jstr() { printf '"%s"' "$(jesc "$1")"; }
jnum() { case "$1" in ''|*[!0-9.-]*) printf 0;; *) printf %s "$1";; esac; }

# collect_state: one JSON object on stdout. CPU% and iface rates are
# deltas against $CONFIG_DIR/.prev (updated each call); first call
# samples CPU over 1s and reports rate 0.
collect_state() {
    load_list
    local now up load1 load5 load15 cores host kern
    now=$(date +%s 2>/dev/null); case "$now" in ''|*[!0-9]*) now=0;; esac
    up=$(cut -d. -f1 /proc/uptime 2>/dev/null)
    set -- $(cat /proc/loadavg 2>/dev/null); load1=${1:-0}; load5=${2:-0}; load15=${3:-0}
    cores=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null)
    host=$(hostname 2>/dev/null); kern=$(uname -r 2>/dev/null)
    local mt ma mem_pct=0
    mt=$(awk '/^MemTotal:/{print $2}' /proc/meminfo 2>/dev/null)
    ma=$(awk '/^MemAvailable:/{print $2}' /proc/meminfo 2>/dev/null)
    [ -n "$mt" ] && [ "$mt" -gt 0 ] 2>/dev/null && \
        mem_pct=$(awk -v t="$mt" -v a="${ma:-0}" 'BEGIN{printf "%.1f",(t-a)*100/t}')
    local cpu_now cpu_u cpu_t
    cpu_now=$(awk '/^cpu /{u=$2+$3+$4+$7+$8; print u, u+$5+$6; exit}' /proc/stat 2>/dev/null)
    cpu_u=${cpu_now% *}; cpu_t=${cpu_now#* }
    local rx=0 tx=0 istate=unknown iipv4=""
    if [ -d "/sys/class/net/$IFACE" ]; then
        rx=$(cat "/sys/class/net/$IFACE/statistics/rx_bytes" 2>/dev/null)
        tx=$(cat "/sys/class/net/$IFACE/statistics/tx_bytes" 2>/dev/null)
        istate=$(cat "/sys/class/net/$IFACE/operstate" 2>/dev/null)
        iipv4=$(ip -4 -o addr show dev "$IFACE" 2>/dev/null | awk '{print $4; exit}')
    fi
    case "$rx" in ''|*[!0-9]*) rx=0;; esac
    case "$tx" in ''|*[!0-9]*) tx=0;; esac
    local online conns
    online=$(awk 'NR>1 && $4!="00:00:00:00:00:00"{n++} END{print n+0}' /proc/net/arp 2>/dev/null)
    conns=$(cat /proc/sys/net/netfilter/nf_conntrack_count 2>/dev/null)
    case "$conns" in ''|*[!0-9]*) conns=0;; esac

    local prev="$CONFIG_DIR/.prev" p_now=0 p_u=0 p_t=0 p_rx=0 p_tx=0
    [ -f "$prev" ] && read -r p_now p_u p_t p_rx p_tx < "$prev" 2>/dev/null
    local cpu_pct=0 rx_rate=0 tx_rate=0 dt=$((now - p_now))
    if [ "$p_t" -gt 0 ] 2>/dev/null && [ "$cpu_t" -gt "$p_t" ] 2>/dev/null; then
        cpu_pct=$(awk -v du=$((cpu_u-p_u)) -v dt2=$((cpu_t-p_t)) 'BEGIN{if(dt2>0)printf "%.1f",du*100/dt2; else print 0}')
    else
        sleep 1
        cpu_pct=$(awk -v a="$cpu_u" -v b="$cpu_t" '/^cpu /{u=$2+$3+$4+$7+$8; t=u+$5+$6;
            if (t-b>0) printf "%.1f",(u-a)*100/(t-b); else printf "0"; exit}' /proc/stat 2>/dev/null)
        now=$(date +%s 2>/dev/null); case "$now" in ''|*[!0-9]*) now=0;; esac
        cpu_now=$(awk '/^cpu /{u=$2+$3+$4+$7+$8; print u, u+$5+$6; exit}' /proc/stat 2>/dev/null)
        cpu_u=${cpu_now% *}; cpu_t=${cpu_now#* }
    fi
    if [ "$dt" -gt 0 ] && [ "$p_now" -gt 0 ] 2>/dev/null; then
        [ "$rx" -ge "$p_rx" ] 2>/dev/null && rx_rate=$(( (rx - p_rx) / dt ))
        [ "$tx" -ge "$p_tx" ] 2>/dev/null && tx_rate=$(( (tx - p_tx) / dt ))
    fi
    mkdir -p "$CONFIG_DIR" 2>/dev/null
    printf '%s %s %s %s %s\n' "$now" "$cpu_u" "$cpu_t" "$rx" "$tx" > "$prev.tmp.$$" 2>/dev/null \
        && mv -f "$prev.tmp.$$" "$prev" 2>/dev/null

    printf '{"hostname":%s,"kernel":%s,"uptime_s":%s,"cpu_cores":%s,"cpu_used_pct":%s,"load1":%s,"load5":%s,"load15":%s,"mem_total_kb":%s,"mem_available_kb":%s,"mem_used_pct":%s,"online_devices":%s,"connections":%s,"iface":%s,"iface_state":%s,"iface_ipv4":%s,"wan_rx_bytes":%s,"wan_tx_bytes":%s,"wan_rx_rate_bps":%s,"wan_tx_rate_bps":%s,"lan_ip":%s,"time":%s}' \
        "$(jstr "$host")" "$(jstr "$kern")" "$(jnum "$up")" "$(jnum "$cores")" \
        "$(jnum "$cpu_pct")" "$(jnum "$load1")" "$(jnum "$load5")" "$(jnum "$load15")" \
        "$(jnum "$mt")" "$(jnum "$ma")" "$(jnum "$mem_pct")" \
        "$(jnum "$online")" "$(jnum "$conns")" \
        "$(jstr "$IFACE")" "$(jstr "$istate")" "$(jstr "$iipv4")" \
        "$(jnum "$rx")" "$(jnum "$tx")" "$(jnum "$rx_rate")" "$(jnum "$tx_rate")" \
        "$(jstr "${LAN_IP:-}")" "$(jnum "$now")"
}

# discovery_payloads: lines of "<topic>\t<json>" for HA MQTT Discovery.
discovery_payloads() {
    load_list
    local state_topic="$MQTT_TOPIC_PREFIX/state"
    local avail_topic="$MQTT_TOPIC_PREFIX/availability"
    local dev="\"device\":{\"identifiers\":[\"$DEVICE_ID\"],\"name\":\"$(jesc "$DEVICE_NAME")\",\"manufacturer\":\"rrall\",\"model\":\"iKuai4 halink\"}"
    local base="\"has_entity_name\":true,\"state_topic\":\"$state_topic\",\"availability_topic\":\"$avail_topic\",\"payload_available\":\"online\",\"payload_not_available\":\"offline\",$dev"
    sensor() { # key name template unit device_class state_class
        local extra=""
        [ -n "$4" ] && extra="$extra,\"unit_of_measurement\":\"$4\""
        [ -n "$5" ] && extra="$extra,\"device_class\":\"$5\""
        [ -n "$6" ] && extra="$extra,\"state_class\":\"$6\""
        printf '%s/sensor/%s/%s/config\t{"name":"%s","unique_id":"%s_%s","value_template":"{{ value_json.%s }}",%s%s}\n' \
            "$DISCOVERY_PREFIX" "$DEVICE_ID" "$1" "$2" "$DEVICE_ID" "$1" "$3" "$base" "$extra"
    }
    sensor cpu_used_pct "CPU" cpu_used_pct "%" "" measurement
    sensor mem_used_pct "Memory" mem_used_pct "%" "" measurement
    sensor load1 "Load 1m" load1 "" "" measurement
    sensor uptime_s "Uptime" uptime_s "s" duration total_increasing
    sensor online_devices "Online devices" online_devices "" "" measurement
    sensor connections "Connections" connections "" "" measurement
    sensor wan_rx_rate_bps "WAN download rate" wan_rx_rate_bps "B/s" data_rate measurement
    sensor wan_tx_rate_bps "WAN upload rate" wan_tx_rate_bps "B/s" data_rate measurement
    sensor wan_rx_bytes "WAN download total" wan_rx_bytes "B" data_size total_increasing
    sensor wan_tx_bytes "WAN upload total" wan_tx_bytes "B" data_size total_increasing
    printf '%s/binary_sensor/%s/wan_online/config\t{"name":"WAN online","unique_id":"%s_wan_online","value_template":"{{ %s }}","payload_on":"ON","payload_off":"OFF","device_class":"connectivity",%s}\n' \
        "$DISCOVERY_PREFIX" "$DEVICE_ID" "$DEVICE_ID" \
        "'ON' if value_json.iface_state == 'up' else 'OFF'" "$base"
}
