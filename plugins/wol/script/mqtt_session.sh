#!/bin/bash
# One Bemfa (巴法云) MQTT 3.1.1 session, self-implemented in shell.
# Run by bemfa.sh as: socat TCP:<host>:<port> EXEC:mqtt_session.sh
# so stdin/stdout ARE the MQTT socket: log to stderr/file only, never
# print anything else to stdout. ClientID = Bemfa private key (UID),
# no username/password, per Bemfa MQTT docs (bemfa.com:9501 plain,
# 9503 TLS -- TLS needs socat OPENSSL, not used here; plain only).
# Payload "on" wakes the configured device (or all), a device name or
# "唤醒 <名称>" wakes that device, "off" is ignored. After a wake we
# publish "off" to <topic>/up (Bemfa: update cloud state without
# pushing) so a voice-assistant switch resets instead of staying on.
# Retained messages are ignored so a reconnect cannot re-wake.
[ -n "$CONFIG_DIR" ] && [ -f "$CONFIG_DIR/config.sh" ] && . "$CONFIG_DIR/config.sh" 2>/dev/null
PLUGIN_DIR=${PLUGIN_DIR:-$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)}
. "$PLUGIN_DIR/script/lib.sh"

BEMFA_HOST=${BEMFA_HOST:-bemfa.com}
BEMFA_PORT=${BEMFA_PORT:-9501}

# ---- hex packet helpers (topic/uid/payload are ASCII by validation) ----
str_hex() { printf %s "$1" | od -An -v -tx1 | tr -d ' \n'; }
len_hex() { printf %04x "${#1}"; } # 2-byte big-endian length of ASCII $1
varint_hex() { # MQTT remaining-length varint
    local n=$1 out="" b
    while :; do
        b=$((n % 128)); n=$((n / 128))
        [ $n -gt 0 ] && b=$((b + 128))
        out="$out$(printf %02x "$b")"
        [ $n -eq 0 ] && break
    done
    printf %s "$out"
}
write_hex() { # hex string -> raw bytes on stdout (the socket)
    local hex=$1 fmt="" i=0
    while [ $i -lt ${#hex} ]; do fmt="$fmt\\x${hex:$i:2}"; i=$((i+2)); done
    printf "$fmt"
}
send_packet() { # fixed-header-byte-hex body-hex
    local body=$2
    write_hex "$1$(varint_hex $((${#body} / 2)))$body"
}
read_hex() { # n bytes from stdin -> hex, rc!=0 on EOF/short read
    local n=$1 hex
    [ "$n" -eq 0 ] && { printf ''; return 0; }
    hex=$(dd bs=1 count="$n" 2>/dev/null | od -An -v -tx1 | tr -d ' \n')
    [ "${#hex}" -eq $((n * 2)) ] || return 1
    printf %s "$hex"
}
hex_text() { # hex -> raw bytes as text (UTF-8 device names survive)
    local hex=$1 fmt="" i=0
    while [ $i -lt ${#hex} ]; do fmt="$fmt\\x${hex:$i:2}"; i=$((i+2)); done
    printf "$fmt"
}
hex_num() { printf %d "0x$1" 2>/dev/null || printf 0; }

publish() { # topic payload (QoS0, not retained)
    send_packet 30 "$(len_hex "$1")$(str_hex "$1")$(str_hex "$2")"
}

# ---- CONNECT ----
if [ -z "$BEMFA_UID" ] || [ -z "$BEMFA_TOPIC" ]; then
    wol_log "bemfa session aborted: uid/topic not configured"
    exit 1
fi
# variable header: "MQTT" + level 4 + clean-session + keepalive 60s
send_packet 10 "00044d5154540402003c$(len_hex "$BEMFA_UID")$(str_hex "$BEMFA_UID")"

read_packet() { # sets PKT_TYPE PKT_FLAGS PKT_BODY(hex); rc!=0 = disconnect
    local hdr b rl mult
    hdr=$(read_hex 1) || return 1
    PKT_TYPE=$(( $(hex_num "$hdr") / 16 ))
    PKT_FLAGS=$(( $(hex_num "$hdr") % 16 ))
    rl=0; mult=1
    while :; do
        b=$(read_hex 1) || return 1
        rl=$((rl + ($(hex_num "$b") % 128) * mult))
        [ $(( $(hex_num "$b") / 128 )) -eq 0 ] && break
        mult=$((mult * 128))
        [ $mult -gt 2097152 ] && return 1
    done
    [ $rl -le 65536 ] || return 1
    PKT_BODY=$(read_hex "$rl") || return 1
    return 0
}

read_packet || { wol_log "bemfa: no CONNACK (disconnect)"; exit 1; }
if [ "$PKT_TYPE" -ne 2 ]; then
    wol_log "bemfa: expected CONNACK, got packet type $PKT_TYPE"
    exit 1
fi
connack_rc=$(hex_num "${PKT_BODY:2:2}")
if [ "$connack_rc" -ne 0 ]; then
    wol_log "bemfa: CONNACK refused rc=$connack_rc (check UID 私钥)"
    exit 1
fi
wol_log "bemfa: connected $BEMFA_HOST:$BEMFA_PORT, subscribing topic=$BEMFA_TOPIC"

# ---- SUBSCRIBE (packet id 1, QoS0) ----
send_packet 82 "0001$(len_hex "$BEMFA_TOPIC")$(str_hex "$BEMFA_TOPIC")00"

# ---- keepalive pinger (stdout is the socket; packets are tiny) ----
( while sleep 45; do write_hex c000; done ) &
PINGER=$!
trap 'kill $PINGER 2>/dev/null; exit 0' TERM INT
trap 'kill $PINGER 2>/dev/null' EXIT

# ---- message loop ----
while read_packet; do
    case "$PKT_TYPE" in
        3) # PUBLISH
            tlen=$(hex_num "${PKT_BODY:0:4}")
            topic=$(hex_text "${PKT_BODY:4:$((tlen * 2))}")
            off=$((4 + tlen * 2))
            qos=$(( (PKT_FLAGS / 2) % 4 ))
            [ $qos -gt 0 ] && off=$((off + 4)) # skip packet id
            payload=$(hex_text "${PKT_BODY:$off}")
            retained=$((PKT_FLAGS % 2))
            if [ $retained -eq 1 ]; then
                wol_log "bemfa: retained message ignored topic=$topic payload=$payload"
                continue
            fi
            wol_log "bemfa: message topic=$topic payload=$payload"
            # reload config so device/notify edits apply without restart
            [ -f "$CONFIG_DIR/config.sh" ] && . "$CONFIG_DIR/config.sh" 2>/dev/null
            msg=$(wake_command "$payload" "$BEMFA_DEVICE"); rc=$?
            wol_log "bemfa: wake_command rc=$rc $msg"
            if [ $rc -eq 0 ]; then
                publish "$BEMFA_TOPIC/up" "off"
            fi
            ;;
        9)  wol_log "bemfa: subscribed topic=$BEMFA_TOPIC" ;;
        13) : ;; # PINGRESP
        *)  wol_log "bemfa: packet type $PKT_TYPE ignored" ;;
    esac
done
wol_log "bemfa: disconnected"
exit 1
