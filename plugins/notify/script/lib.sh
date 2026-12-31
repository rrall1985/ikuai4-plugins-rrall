#!/bin/bash
# notify shared helpers; config is KEY=VALUE lines in $CONFIG_DIR/list.txt (never sourced)
cfg_get() { # KEY default
    local v=$(grep "^$1=" "$CONFIG_DIR/list.txt" 2>/dev/null | head -n1 | cut -d= -f2- | tr -d '\r')
    [ -n "$v" ] && printf %s "$v" || printf %s "$2"
}
tcp_check() { # host port -> 0 if connectable
    local socat=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
    if [ -x "$socat" ]; then
        printf '' | "$socat" - "TCP:$1:$2,connect-timeout=2" >/dev/null 2>&1
        return $?
    fi
    command -v nc >/dev/null 2>&1 && nc -z -w 2 "$1" "$2" >/dev/null 2>&1
}
valid_host() { case "$1" in ''|*[!A-Za-z0-9._-]*) return 1;; *) return 0;; esac; }
valid_port() { case "$1" in ''|*[!0-9]*) return 1;; esac; [ "$1" -ge 1 ] && [ "$1" -le 65535 ]; }
write_status() { mkdir -p "$CONFIG_DIR"; umask 077; cat > "$CONFIG_DIR/status.txt"; chmod 600 "$CONFIG_DIR/status.txt" 2>/dev/null; }

urlenc() { printf %s "$1" | od -An -tx1 | tr -d ' \n' | sed 's/../%&/g'; }
json_esc() { printf %s "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n' ' '; }
send_notify() { # title body -> 0 if at least one channel ok
    local title="$1" body="$2" ok=1 sent=0
    local bark=$(cfg_get BARK_URL "") wecom=$(cfg_get WECOM_WEBHOOK "")
    local tgt=$(cfg_get TG_BOT_TOKEN "") tgc=$(cfg_get TG_CHAT_ID "")
    if [ -n "$bark" ]; then
        sent=1
        curl -s -m 8 -o /dev/null "${bark%/}/$(urlenc "$title")/$(urlenc "$body")" && ok=0
        echo "$(date '+%F %T') bark 推送 rc=$?"
    fi
    if [ -n "$wecom" ]; then
        sent=1
        curl -s -m 8 -o /dev/null -H 'Content-Type: application/json' \
          -d "{\"msgtype\":\"text\",\"text\":{\"content\":\"$(json_esc "$title")\n$(json_esc "$body")\"}}" "$wecom" && ok=0
        echo "$(date '+%F %T') 企业微信推送 rc=$?"
    fi
    if [ -n "$tgt" ] && [ -n "$tgc" ]; then
        sent=1
        curl -s -m 8 -o /dev/null --data-urlencode "chat_id=$tgc" --data-urlencode "text=$title
$body" "https://api.telegram.org/bot$tgt/sendMessage" && ok=0
        echo "$(date '+%F %T') telegram 推送 rc=$?"
    fi
    [ "$sent" -eq 0 ] && echo "$(date '+%F %T') 未配置任何通知渠道, 跳过推送"
    return $ok
}
notify_check() { # echoes state string, writes status.txt
    local gw=$(ip route show default 2>/dev/null | awk '{print $3; exit}')
    local ext=$(cfg_get PING_EXT 223.5.5.5) ext2=$(cfg_get PING_EXT2 "") watch=$(cfg_get WATCH_PLUGINS "")
    local gw_st=skip ext_st=skip lines=""
    if [ "$(cfg_get PING_GW yes)" = "yes" ]; then
        if [ -n "$gw" ] && ping -c 1 -W 2 "$gw" >/dev/null 2>&1; then gw_st=ok; else gw_st=down; fi
        lines="$lines
网关 ${gw:-无默认路由}: $gw_st"
    fi
    if [ -n "$ext" ] || [ -n "$ext2" ]; then
        ext_st=down
        [ -n "$ext" ] && ping -c 1 -W 2 "$ext" >/dev/null 2>&1 && ext_st=ok
        [ "$ext_st" = down ] && [ -n "$ext2" ] && ping -c 1 -W 2 "$ext2" >/dev/null 2>&1 && ext_st=ok
        lines="$lines
外网 ${ext:-无}${ext2:+ / $ext2}: $ext_st"
    fi
    local tif=$(cfg_get TRAFFIC_IFACE "") tmbps=$(cfg_get TRAFFIC_MBPS 0) traf_st=skip
    case "$tmbps" in ''|*[!0-9]*) tmbps=0;; esac
    if [ -n "$tif" ] && [ "$tmbps" -gt 0 ]; then
        local cur=$(awk -v i="$tif:" '$1==i{print $2, $10}' /proc/net/dev 2>/dev/null)
        local now=$(date +%s) prev=$(cat "$CONFIG_DIR/.traffic_prev" 2>/dev/null)
        if [ -n "$cur" ]; then
            printf '%s %s\n' "$now" "$cur" > "$CONFIG_DIR/.traffic_prev"
            if [ -n "$prev" ]; then
                local rate=$(printf '%s %s %s\n' "$prev" "$now" "$cur" | awk '{dt=$4-$1; if(dt<=0) exit; d=($5-$2)+($6-$3); if(d<0) exit; printf "%.1f", d*8/dt/1000000}')
                if [ -n "$rate" ]; then
                    traf_st=ok
                    awk -v r="$rate" -v t="$tmbps" 'BEGIN{exit !(r>=t)}' && traf_st=high
                    lines="$lines
流量 $tif: ${rate} Mbps (阈值 ${tmbps}) $traf_st"
                else lines="$lines
流量 $tif: 计数器重置, 本轮跳过"; fi
            else lines="$lines
流量 $tif: 首次采样建基线"; fi
        else lines="$lines
流量 $tif: 接口不存在"; traf_st=down; fi
    fi
    local plug_st="" p pidf pid pst
    for p in $(printf %s "$watch" | tr ',' ' '); do
        case "$p" in *[!a-z0-9_]*) continue;; esac
        pidf="$EXT_PLUGIN_LOG_DIR/$p/$p.pid"; pst=down
        if [ -f "$pidf" ]; then pid=$(cat "$pidf" 2>/dev/null); [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && pst=ok; fi
        plug_st="$plug_st $p=$pst"; lines="$lines
插件 $p: $pst"
    done
    local bark=no wecom=no tg=no
    [ -n "$(cfg_get BARK_URL "")" ] && bark=yes
    [ -n "$(cfg_get WECOM_WEBHOOK "")" ] && wecom=yes
    [ -n "$(cfg_get TG_BOT_TOKEN "")" ] && [ -n "$(cfg_get TG_CHAT_ID "")" ] && tg=yes
    { echo "时间: $(date '+%F %T')"; echo "渠道: Bark=$bark 企业微信=$wecom Telegram=$tg (密钥不回显)"
      echo "检测:$lines"; } | write_status
    echo "gw=$gw_st ext=$ext_st traffic=$traf_st$plug_st"
}
