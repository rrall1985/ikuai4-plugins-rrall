#!/bin/bash
# One MQTT 3.1.1 publish round (self-implemented in shell, same style
# as this source's wol Bemfa session). Run by daemon.sh as:
#   socat TCP:<host>:<port> EXEC:mqtt_pub.sh
# so stdin/stdout ARE the MQTT socket: log to stderr/file only.
# Publishes retained HA Discovery configs + retained state +
# availability=online; CONNECT carries a retained Last-Will
# availability=offline so HA marks entities unavailable if we vanish.
# Plain MQTT only (1883); TLS brokers are not supported in v1.
PLUGIN_DIR=${PLUGIN_DIR:-$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)}
. "$PLUGIN_DIR/script/lib.sh"
load_list

halink_log() { echo "$(date '+%F %T') $*" >> "$LOG_DIR/halink.log" 2>/dev/null; }

str_hex() { printf %s "$1" | od -An -v -tx1 | tr -d ' \n'; }
len_hex() { printf %04x "$(printf %s "$1" | wc -c | tr -d ' ')"; }
varint_hex() {
    local n=$1 out="" b
    while :; do
        b=$((n % 128)); n=$((n / 128))
        [ $n -gt 0 ] && b=$((b + 128))
        out="$out$(printf %02x "$b")"
        [ $n -eq 0 ] && break
    done
    printf %s "$out"
}
write_hex() {
    local hex=$1 fmt="" i=0
    while [ $i -lt ${#hex} ]; do fmt="$fmt\\x${hex:$i:2}"; i=$((i+2)); done
    printf "$fmt"
}
send_packet() { # fixed-header-byte-hex body-hex
    write_hex "$1$(varint_hex $((${#2} / 2)))$2"
}
read_hex() {
    local n=$1 hex
    [ "$n" -eq 0 ] && { printf ''; return 0; }
    hex=$(dd bs=1 count="$n" 2>/dev/null | od -An -v -tx1 | tr -d ' \n')
    [ "${#hex}" -eq $((n * 2)) ] || return 1
    printf %s "$hex"
}
field() { printf '%s%s' "$(len_hex "$1")" "$(str_hex "$1")"; } # MQTT UTF-8 field
publish_retained() { # topic payload
    send_packet 31 "$(field "$1")$(str_hex "$2")"
}

STATE_JSON=$(cat "$CONFIG_DIR/state.json" 2>/dev/null)
[ -n "$STATE_JSON" ] || STATE_JSON=$(collect_state)
AVAIL_TOPIC="$MQTT_TOPIC_PREFIX/availability"
CLIENT_ID="halink-$DEVICE_ID"

# CONNECT: flags = clean-session(0x02) | will(0x04) | will-retain(0x20)
#          | password(0x40) | username(0x80); keepalive 60s
flags=38
[ -n "$MQTT_USER" ] && flags=$((flags + 128))
[ -n "$MQTT_USER" ] && [ -n "$MQTT_PASS" ] && flags=$((flags + 64))
body="00044d51545404$(printf %02x "$flags")003c"
body="$body$(field "$CLIENT_ID")$(field "$AVAIL_TOPIC")$(field "offline")"
[ -n "$MQTT_USER" ] && body="$body$(field "$MQTT_USER")"
[ -n "$MQTT_USER" ] && [ -n "$MQTT_PASS" ] && body="$body$(field "$MQTT_PASS")"
send_packet 10 "$body"

# CONNACK: 0x20 0x02 <session-present> <rc>
hdr=$(read_hex 4) || { halink_log "mqtt: no CONNACK from $MQTT_HOST:$MQTT_PORT"; exit 1; }
case "$hdr" in
    2002??00) : ;;
    2002????) halink_log "mqtt: CONNACK refused ($hdr), check broker账号/密码"; exit 1 ;;
    *) halink_log "mqtt: unexpected reply $hdr"; exit 1 ;;
esac

publish_retained "$AVAIL_TOPIC" "online"
count=0
while IFS="$(printf '\t')" read -r topic payload; do
    [ -n "$topic" ] || continue
    publish_retained "$topic" "$payload"
    count=$((count+1))
done < <(discovery_payloads)
publish_retained "$MQTT_TOPIC_PREFIX/state" "$STATE_JSON"
write_hex e000
halink_log "mqtt: published discovery x$count + state to $MQTT_HOST:$MQTT_PORT prefix=$MQTT_TOPIC_PREFIX"
exit 0
