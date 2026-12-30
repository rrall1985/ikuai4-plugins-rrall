#!/bin/bash
# fnoslink shared helpers; config is KEY=VALUE lines in $CONFIG_DIR/list.txt (never sourced)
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

fnos_probe() {
    local host=$(cfg_get HOST "") scheme=$(cfg_get SCHEME http) wport=$(cfg_get WEB_PORT 5666) ports=$(cfg_get PORTS 5666,80,443)
    case "$scheme" in http|https) ;; *) scheme=http;; esac
    if ! valid_host "$host"; then
        { echo "时间: $(date '+%F %T')"; echo "状态: 未配置/不合法 (HOST=$host)"; echo "请在管理页填写飞牛地址后保存, 再点立即探测"; } | write_status
        echo unknown; return 0
    fi
    local ping_r="失败" ms=""
    if ping -c 1 -W 2 "$host" >/dev/null 2>&1; then
        ping_r="通"; ms=$(ping -c 1 -W 2 "$host" 2>/dev/null | sed -n 's/.*time[=<]\([0-9.]*\).*/\1/p' | head -n1)
    fi
    local code=$(curl -k -s -m 4 -o /dev/null -w '%{http_code}' "$scheme://$host:$wport/" 2>/dev/null)
    [ -n "$code" ] || code=000
    local port_lines="" p any=no
    for p in $(printf %s "$ports" | tr ',' ' '); do
        valid_port "$p" || continue
        if tcp_check "$host" "$p"; then port_lines="$port_lines
  $p: 开放"; any=yes; else port_lines="$port_lines
  $p: 不通"; fi
    done
    local state=offline
    if [ "$code" != "000" ]; then state=online
    elif [ "$any" = yes ]; then state=partial
    elif [ "$ping_r" = "通" ]; then state=partial; fi
    local cn=离线; case "$state" in online) cn="在线(Web 可达)";; partial) cn="部分可达(ping/端口通但 Web 无响应)";; esac
    { echo "时间: $(date '+%F %T')"; echo "状态: $cn [$state]"; echo "飞牛: $scheme://$host:$wport HTTP=$code"
      echo "ping: $ping_r ${ms}ms"; echo "端口探测:$port_lines"
      echo "说明: 飞牛无公开官方 API, 本插件只做连通性探测, 不登录/不读存储与下载任务; TOKEN_PLACEHOLDER 仅占位, 未发送。"
    } | write_status
    echo "$state"
}
