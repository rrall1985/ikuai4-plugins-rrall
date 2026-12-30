#!/bin/bash
# wol shared helpers: magic packet, command parsing, WeCom robot notify.
# Self-implemented. Idea (remote wake via WeCom/Bemfa) borrowed from
# Sieeam-style setups; no third-party code copied.
# Config vars (PORT/OPT/WECOM_*/BEMFA_*) come from $CONFIG_DIR/config.sh,
# sourced by the caller before using these functions.
# NOTE: handler.sh stdout is the HTTP response and mqtt_session.sh stdout
# is the MQTT socket, so helpers here must stay silent on stdout except
# wake_command, whose message is meant to be captured by the caller.

wol_log() {
    [ -n "$LOG_DIR" ] || return 0
    mkdir -p "$LOG_DIR" 2>/dev/null
    printf '%s %s\n' "$(date '+%F %T' 2>/dev/null)" "$*" >> "$LOG_DIR/wol.log" 2>/dev/null
}

json_esc() { # text -> JSON string content (no quotes)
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

# Extract a flat JSON string field: json_get_str BODY KEY
# Handles \" \\ \/ \n \t \r and \uXXXX (BMP -> UTF-8) escapes.
json_get_str() {
    printf %s "$1" | awk -v k="\"$2\"" '
        function hexval(h,   v,i,c) { v=0
            for (i=1;i<=length(h);i++) { c=substr(h,i,1)
                if (c>="0"&&c<="9") v=v*16+(c+0)
                else if (c>="a"&&c<="f") v=v*16+index("abcdef",c)+9
                else if (c>="A"&&c<="F") v=v*16+index("ABCDEF",c)+9
                else return -1 }
            return v }
        function utf8(cp) {
            if (cp<128) return sprintf("%c",cp)
            if (cp<2048) return sprintf("%c%c",192+int(cp/64),128+(cp%64))
            return sprintf("%c%c%c",224+int(cp/4096),128+(int(cp/64)%64),128+(cp%64)) }
        { s=s $0 } END{
            i=index(s,k); if (!i) exit
            s=substr(s,i+length(k))
            if (!match(s,/^[ \t]*:[ \t]*"/)) exit
            s=substr(s,RLENGTH+1); out=""
            for (j=1;j<=length(s);j++) { c=substr(s,j,1)
                if (c=="\\") { j++; e=substr(s,j,1)
                    if (e=="n") out=out "\n"; else if (e=="t") out=out "\t"
                    else if (e=="r") out=out "\r"
                    else if (e=="u") { cp=hexval(substr(s,j+1,4)); j+=4
                        if (cp>=0) out=out utf8(cp) }
                    else out=out e }
                else if (c=="\"") break
                else out=out c }
            printf "%s", out }'
}

wake_one() { # mac bcast
    local mac=$(printf %s "$1" | tr -d ':-' | tr 'a-f' 'A-F') bcast=${2:-255.255.255.255}
    case "$mac" in *[!0-9A-F]*|'') return 1;; esac
    [ "${#mac}" -eq 12 ] || return 1
    case "$bcast" in *[!0-9.]*) return 1;; esac
    local hex="FFFFFFFFFFFF" i fmt=""
    for i in $(seq 1 16); do hex="$hex$mac"; done
    i=0
    while [ $i -lt ${#hex} ]; do fmt="$fmt\\x${hex:$i:2}"; i=$((i+2)); done
    local socat=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
    if [ -x "$socat" ] && printf "$fmt" | "$socat" - "UDP-DATAGRAM:$bcast:9,broadcast" 2>/dev/null; then
        return 0
    fi
    printf "$fmt" | nc -u -b -w 1 "$bcast" 9 2>/dev/null
}

wol_list_file() { printf %s "${LIST:-$CONFIG_DIR/list.txt}"; }

wake_all() { # echoes number of magic packets sent
    local n=0 name m b rest
    while read -r name m b rest; do
        case "$name" in ''|'#'*) continue;; esac
        wake_one "$m" "$b" && n=$((n+1))
    done < "$(wol_list_file)" 2>/dev/null
    printf %s "$n"
}

wake_by_name() { # exact device name from list.txt
    local want=$1 name m b rest
    while read -r name m b rest; do
        case "$name" in ''|'#'*) continue;; esac
        if [ "$name" = "$want" ]; then
            wake_one "$m" "$b"
            return $?
        fi
    done < "$(wol_list_file)" 2>/dev/null
    return 1
}

device_exists() {
    local want=$1 name m b rest
    while read -r name m b rest; do
        case "$name" in ''|'#'*) continue;; esac
        [ "$name" = "$want" ] && return 0
    done < "$(wol_list_file)" 2>/dev/null
    return 1
}

# WeCom group-robot webhook push (outbound only: the robot can post into
# the group but cannot receive commands; inbound commands arrive via the
# panel /webhook endpoint or Bemfa MQTT, results are pushed back here).
# Never logs the webhook URL (it carries the robot key).
wecom_notify() { # title body
    [ "${WECOM_ENABLED:-no}" = "yes" ] || return 1
    [ -n "${WECOM_WEBHOOK:-}" ] || return 1
    command -v curl >/dev/null 2>&1 || { wol_log "wecom notify skipped: curl not found"; return 1; }
    local payload resp rc
    payload="{\"msgtype\":\"text\",\"text\":{\"content\":\"$(json_esc "$1")\\n$(json_esc "$2")\"}}"
    resp=$(curl -s -m 5 -H 'Content-Type: application/json' -d "$payload" "$WECOM_WEBHOOK" 2>/dev/null)
    rc=$?
    if [ $rc -ne 0 ]; then
        wol_log "wecom notify failed curl rc=$rc"
        return 1
    fi
    case "$resp" in
        *'"errcode":0'*|*'"errcode": 0'*) wol_log "wecom notify ok"; return 0 ;;
        '') wol_log "wecom notify ok (empty response)"; return 0 ;;
        *) wol_log "wecom notify rejected: $(printf %s "$resp" | head -c 200)"; return 1 ;;
    esac
}

maybe_notify() { # body -- honour the notify-on-wake switch
    [ "${WECOM_NOTIFY:-yes}" = "yes" ] || return 0
    wecom_notify "网络唤醒" "$1"
}

# Parse a wake command from webhook/MQTT. Echoes a human message.
# rc: 0 = packet(s) sent, 1 = failed, 2 = ignored (off/empty-ish).
# Accepted: on/开/开机 (default device or all), all/全部/唤醒全部,
# 唤醒 <名称>, wake <名称>, <名称>, a bare MAC, off/关 (ignored).
wake_command() { # text [default_device]
    local text=$1 defdev=${2:-${BEMFA_DEVICE:-}} msg n target
    text=$(printf %s "$text" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    case "$text" in
        '' ) printf '空指令，未唤醒'; return 2 ;;
    esac
    local lower=$(printf %s "$text" | tr 'A-Z' 'a-z')
    case "$lower" in
        off|关|关闭|关机)
            printf 'off 指令已忽略（本插件只唤醒、不关机）'; return 2 ;;
        on|开|开机|唤醒|wake)
            target=$defdev ;;
        all|全部|唤醒全部|wakeall|wake_all)
            target="" ;;
        *)
            target=$text
            case "$target" in
                唤醒\ *) target=${target#唤醒 } ;;
                开机\ *) target=${target#开机 } ;;
                wake\ *) target=${target#wake } ;;
            esac
            target=$(printf %s "$target" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
            ;;
    esac
    if [ -z "$target" ]; then
        n=$(wake_all)
        if [ "$n" -gt 0 ] 2>/dev/null; then
            msg="已唤醒全部 $n 台设备"
            wol_log "wake_command all sent=$n"
            maybe_notify "$msg
时间: $(date '+%F %T')"
            printf %s "$msg"; return 0
        fi
        msg="唤醒全部失败：设备列表为空或全部不合法"
        wol_log "wake_command all failed"
        maybe_notify "$msg"
        printf %s "$msg"; return 1
    fi
    # bare MAC?
    local mac=$(printf %s "$target" | tr -d ':-')
    case "$mac" in
        *[!0-9A-Fa-f]*|'') ;;
        *) if [ "${#mac}" -eq 12 ]; then
               if wake_one "$target" "255.255.255.255"; then
                   msg="已发送唤醒包: $target"
                   wol_log "wake_command mac=$target"
                   maybe_notify "$msg
时间: $(date '+%F %T')"
                   printf %s "$msg"; return 0
               fi
               msg="唤醒失败: $target 发包被拒"
               wol_log "wake_command mac=$target failed"
               maybe_notify "$msg"
               printf %s "$msg"; return 1
           fi ;;
    esac
    if device_exists "$target"; then
        if wake_by_name "$target"; then
            msg="已发送唤醒包: $target"
            wol_log "wake_command device=$target"
            maybe_notify "$msg
时间: $(date '+%F %T')"
            printf %s "$msg"; return 0
        fi
        msg="唤醒失败: $target 发包被拒"
        wol_log "wake_command device=$target failed"
        maybe_notify "$msg"
        printf %s "$msg"; return 1
    fi
    msg="未找到设备: $target（名称须与设备列表一致）"
    wol_log "wake_command unknown device=$target"
    maybe_notify "$msg"
    printf %s "$msg"; return 1
}
