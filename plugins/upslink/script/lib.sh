#!/bin/bash
# upslink shared helpers; config is KEY=VALUE lines in $CONFIG_DIR/list.txt (never sourced)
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

ups_probe() { # writes status.txt, echoes state: online|onbatt|lowbatt|unknown|unreachable
    local mode=$(cfg_get MODE nut) host=$(cfg_get HOST "") port=$(cfg_get UPS_PORT 3493)
    local name=$(cfg_get UPS_NAME ups) path=$(cfg_get HTTP_PATH /api/status)
    local raw="" state=unknown detail=""
    if ! valid_host "$host" || ! valid_port "$port"; then
        { echo "时间: $(date '+%F %T')"; echo "状态: 未配置/不合法 (HOST=$host UPS_PORT=$port)"; echo "请在管理页填写 UPSMonitor/NUT 地址端口后保存, 再点立即探测"; } | write_status
        echo unknown; return 0
    fi
    case "$name" in *[!A-Za-z0-9._@-]*) name=ups;; esac
    case "$path" in /*) ;; *) path="/$path";; esac
    if [ "$mode" = "http" ]; then
        raw=$(curl -s -m 5 "http://$host:$port$path" 2>/dev/null | head -c 4096)
        if [ -z "$raw" ]; then
            if tcp_check "$host" "$port"; then state=unknown; detail="HTTP 无响应但端口可连, HTTP_PATH 可能不对"
            else state=unreachable; detail="HTTP 无响应且端口不可连"; fi
        else
            case "$raw" in
              *'"OB"'*|*ONBATT*|*on_battery*|*电池供电*|*断电*|*停电*) state=onbatt;;
              *'"OL"'*|*online*|*市电*|*正常供电*) state=online;;
              *) state=unknown; detail="响应中未找到 OL/OB 等关键字";;
            esac
            case "$raw" in *LB*|*低电量*) [ "$state" = onbatt ] && state=lowbatt;; esac
        fi
    else
        local socat=$(command -v socat 2>/dev/null || echo /usr/bin/socat)
        if [ -x "$socat" ]; then
            raw=$(printf 'LIST UPS\nGET VAR %s ups.status\nGET VAR %s battery.charge\nGET VAR %s input.voltage\nLOGOUT\n' "$name" "$name" "$name" | "$socat" - "TCP:$host:$port,connect-timeout=3" 2>/dev/null | head -c 4096)
        elif command -v nc >/dev/null 2>&1; then
            raw=$(printf 'LIST UPS\nGET VAR %s ups.status\nGET VAR %s battery.charge\nLOGOUT\n' "$name" "$name" | nc -w 4 "$host" "$port" 2>/dev/null | head -c 4096)
        fi
        if [ -z "$raw" ]; then
            if tcp_check "$host" "$port"; then state=unknown; detail="端口可连但 NUT 协议无响应(可能需账号或不是 upsd)"
            else state=unreachable; detail="端口不可连"; fi
        else
            local st=$(printf %s "$raw" | sed -n 's/.*ups\.status[^"]*"\([^"]*\)".*/\1/p' | head -n1)
            local chg=$(printf %s "$raw" | sed -n 's/.*battery\.charge[^"]*"\([0-9.]*\)".*/\1/p' | head -n1)
            case " $st " in *" OB "*) state=onbatt;; *" OL "*) state=online;; esac
            case " $st " in *" LB "*) [ "$state" = onbatt ] && state=lowbatt;; esac
            detail="ups.status=$st battery.charge=${chg}%"
            [ "$state" = unknown ] && detail="$detail (未解析到 OL/OB, UPS_NAME 可能不对, 看下方原始响应)"
        fi
    fi
    local cn=未知; case "$state" in online) cn="市电正常(OL)";; onbatt) cn="电池供电/断电(OB)";; lowbatt) cn="电池低电量(OB+LB)";; unreachable) cn="不可达";; esac
    { echo "时间: $(date '+%F %T')"; echo "状态: $cn [$state]"; echo "目标: $mode://$host:$port (UPS_NAME=$name HTTP_PATH=$path)"
      [ -n "$detail" ] && echo "详情: $detail"
      echo "断电动作: 停插件=$(cfg_get ON_BATTERY_STOP_PLUGINS no) 通知=$(cfg_get ON_BATTERY_NOTIFY no) (默认关)"
      echo "--- 原始响应(截断) ---"; printf '%s\n' "$raw" | head -c 2048; } | write_status
    echo "$state"
}
ups_on_battery() { # only called on transition into onbatt/lowbatt
    echo "$(date '+%F %T') UPS 进入电池供电"
    if [ "$(cfg_get ON_BATTERY_NOTIFY no)" = "yes" ]; then
        local url=$(cfg_get NOTIFY_URL "")
        case "$url" in http://*|https://*)
            curl -s -m 8 -X POST -d "UPS断电: $(date '+%F %T') 爱快 upslink 检测到电池供电" "$url" >/dev/null 2>&1 \
              && echo "$(date '+%F %T') 断电通知已发送" || echo "$(date '+%F %T') 断电通知发送失败";;
        *) echo "$(date '+%F %T') ON_BATTERY_NOTIFY=yes 但 NOTIFY_URL 未填/不合法, 跳过通知";; esac
    fi
    if [ "$(cfg_get ON_BATTERY_STOP_PLUGINS no)" = "yes" ]; then
        local list=$(cfg_get STOP_LIST "") p
        for p in $(printf %s "$list" | tr ',' ' '); do
            case "$p" in ''|upslink|*[!a-z0-9_]*) echo "$(date '+%F %T') 跳过不合法/自身插件名: $p"; continue;; esac
            if [ -x "/usr/ikuai/script/plugin_$p.sh" ]; then
                "/usr/ikuai/script/plugin_$p.sh" stop </dev/null >/dev/null 2>&1
                echo "$(date '+%F %T') 已按断电联动停止插件 $p"
            else echo "$(date '+%F %T') 插件 $p 无启动脚本, 跳过"; fi
        done
    fi
}
