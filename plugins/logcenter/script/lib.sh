#!/bin/bash
# logcenter shared helpers; config is KEY=VALUE lines in $CONFIG_DIR/list.txt (never sourced)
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

tail_lines() { local n=$(cfg_get TAIL_LINES 200); case "$n" in ''|*[!0-9]*) n=200;; esac; [ "$n" -ge 10 ] || n=10; [ "$n" -le 1000 ] || n=1000; echo "$n"; }
plugin_log_text() { # plugin name (validated by caller)
    local dir="$EXT_PLUGIN_LOG_DIR/$1" n=$(tail_lines) f found=0
    [ -d "$dir" ] || { echo "(无日志目录: $1)"; return; }
    for f in "$dir"/*.log; do
        [ -f "$f" ] || continue; found=1
        echo "===== $(basename "$f") (尾部 $n 行) ====="
        tail -n "$n" "$f" 2>/dev/null | tail -c 65536
        echo
    done
    [ "$found" -eq 1 ] || echo "(该插件暂无 .log 文件)"
}
