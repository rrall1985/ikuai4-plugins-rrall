#!/bin/bash
# socat EXEC handler: Docker 只读列表 + 启停 (危险: token 持有者可控制容器)
. "$CONFIG_DIR/config.sh" 2>/dev/null
read -r REQ || exit 0
while read -r line; do case "$line" in ""|$'\r') break;; esac; done
PATHQ=$(printf %s "$REQ" | awk '{print $2}')
ROUTE=${PATHQ%%\?*}; QUERY=${PATHQ#*\?}
[ "$QUERY" = "$PATHQ" ] && QUERY=""
param() { printf %s "$QUERY" | tr '&' '\n' | sed -n "s/^$1=//p" | head -n1; }
esc() { printf %s "$1" | sed 's/&/\&amp;/g;s/</\&lt;/g;s/>/\&gt;/g;s/"/\&quot;/g'; }
respond() { printf "HTTP/1.1 %s\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s" "$1" "${#2}" "$2"; }
find_docker() {
    local p
    for p in "$(command -v docker 2>/dev/null)" /usr/bin/docker /usr/local/bin/docker \
             /etc/mnt/docker/docker /etc/mnt/plugins/docker/docker /opt/docker/docker /usr/sbin/docker /bin/docker /docker/docker /docker/bin/docker /etc/log/docker/docker /usr/ikuai/docker/docker; do
        [ -n "$p" ] && [ -x "$p" ] && { echo "$p"; return; }
    done
}
find_sock() {
    local p
    for p in /var/run/docker.sock /run/docker.sock /etc/mnt/docker/docker.sock \
             /etc/mnt/plugins/docker/docker.sock /docker/docker.sock /etc/log/docker/docker.sock /run/containerd/containerd.sock; do
        [ -S "$p" ] && { echo "$p"; return; }
    done
}
REFRESH_SEC=$(grep '^REFRESH_SEC=' "$CONFIG_DIR/list.txt" 2>/dev/null | head -n1 | cut -d= -f2 | tr -d '
')
case "$REFRESH_SEC" in 5|10|30|60) REFRESH_META="<meta http-equiv=refresh content=$REFRESH_SEC>";; *) REFRESH_META="";; esac
TOKEN=$(param token)
if [ -z "$OPT" ] || [ "$TOKEN" != "$OPT" ]; then
    respond "403 Forbidden" "<h3>403 bad token</h3>"; exit 0
fi
DOCKER=$(find_docker); SOCK=$(find_sock)
if [ -z "$DOCKER" ] && [ -z "$SOCK" ]; then
    respond "500 Internal Server Error" "<meta charset=utf-8><h3>未找到 docker 命令或 docker.sock</h3><p>已探测 PATH、/usr/bin/docker、/usr/local/bin/docker、/etc/mnt/docker/ 等路径与 /var/run/docker.sock、/run/docker.sock。爱快 Docker 是云插件, 需在高级应用-插件管理-docker 安装并开启服务+磁盘分区绑普通存储; 未装/未启用则无容器可管。请在管理页点「探测 Docker」看日志。</p>"
    exit 0
fi
case "$ROUTE" in
  /act)
    OP=$(param op); ID=$(param id)
    case "$OP" in start|stop|restart) ;; *) respond "400 Bad Request" "<h3>op 不合法</h3>"; exit 0;; esac
    case "$ID" in ''|*[!A-Za-z0-9_.-]*) respond "400 Bad Request" "<h3>容器 id 不合法</h3>"; exit 0;; esac
    if [ -n "$DOCKER" ]; then OUT=$("$DOCKER" "$OP" "$ID" 2>&1)
    else OUT=$(curl -s --unix-socket "$SOCK" -X POST "http://localhost/containers/$ID/$OP" 2>&1); fi
    echo "$(date '+%F %T') docker $OP $ID -> $OUT" >> "$LOG_DIR/dockerpanel.log"
    respond "200 OK" "<meta charset=utf-8><h3>docker $OP $(esc "$ID")</h3><pre>$(esc "$OUT")</pre><a href='/?token=$TOKEN'>返回列表</a>"
    ;;
  *)
    if [ -n "$DOCKER" ]; then
        ROWS=""
        while IFS='|' read -r id name image status; do
            [ -n "$id" ] || continue
            ROWS="$ROWS<tr><td>$(esc "$name")</td><td>$(esc "$image")</td><td>$(esc "$status")</td><td><a href='/act?token=$TOKEN&op=start&id=$id'>启动</a> <a href='/act?token=$TOKEN&op=stop&id=$id'>停止</a> <a href='/act?token=$TOKEN&op=restart&id=$id'>重启</a></td></tr>"
        done <<EOF
$("$DOCKER" ps -a --format '{{.ID}}|{{.Names}}|{{.Image}}|{{.Status}}' 2>&1)
EOF
        BODY="<meta charset=utf-8>$REFRESH_META<title>Docker 面板</title><h3>Docker 容器</h3><p style='color:red'>警告: 本面板可启停容器, 拿到 token 的人≈可控制宿主机服务, 切勿转发到公网。</p><table border=1 cellspacing=0 cellpadding=6><tr><th>名称</th><th>镜像</th><th>状态</th><th>操作</th></tr>$ROWS</table>"
    else
        RAW=$(curl -s --unix-socket "$SOCK" "http://localhost/containers/json?all=1" 2>&1)
        BODY="<meta charset=utf-8>$REFRESH_META<title>Docker 面板</title><h3>Docker 容器 (原始 JSON)</h3><p style='color:red'>警告: 切勿转发到公网。无 docker 命令, 经 $SOCK 读取; 启停需手动拼 /act?token=..&amp;op=start&amp;id=容器ID</p><pre>$(esc "$RAW")</pre>"
    fi
    respond "200 OK" "$BODY"
    ;;
esac
