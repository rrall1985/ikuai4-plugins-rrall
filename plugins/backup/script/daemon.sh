#!/bin/bash
# 定时备份守护: daemon.sh once = 立即备份一次后退出
. "$CONFIG_DIR/config.sh" 2>/dev/null
trap 'exit 0' TERM INT
sleep_secs() { local n=$1; while [ "$n" -gt 0 ]; do sleep 5 & wait $!; n=$((n-5)); done; }
read_conf() {
    TARGET=$(grep -v '^[[:space:]]*#' "$CONFIG_DIR/list.txt" 2>/dev/null | grep -v '^[[:space:]]*$' | sed -n '1p' | awk '{print $1}')
    KEEP=$(grep -v '^[[:space:]]*#' "$CONFIG_DIR/list.txt" 2>/dev/null | grep -v '^[[:space:]]*$' | sed -n '2p' | awk '{print $1}')
    case "$KEEP" in ''|*[!0-9]*) KEEP=7;; esac
    [ "$KEEP" -ge 1 ] || KEEP=7
}
do_backup() {
    read_conf
    if [ -z "$TARGET" ]; then echo "$(date '+%F %T') 未配置目标目录, 跳过备份"; return 1; fi
    case "$TARGET" in /*) ;; *) echo "$(date '+%F %T') 目标目录须为绝对路径: $TARGET"; return 1;; esac
    mkdir -p "$TARGET" 2>/dev/null || { echo "$(date '+%F %T') 目标目录不可写: $TARGET"; return 1; }
    local lock="$CONFIG_DIR/.backup.lock"
    mkdir "$lock" 2>/dev/null || { echo "$(date '+%F %T') 已有备份在进行, 跳过"; return 1; }
    local srcs="" p
    for p in /etc/mnt/plugins/configs /etc/mnt/ikuai /etc/ikuai /usr/ikuai/config /etc/mnt/config; do
        [ -e "$p" ] && srcs="$srcs ${p#/}"
    done
    if [ -z "$srcs" ]; then echo "$(date '+%F %T') 未找到可备份的配置目录"; rmdir "$lock"; return 1; fi
    local ts=$(date '+%Y%m%d-%H%M%S')
    local file="$TARGET/ikuai-backup-$ts.tar.gz"
    if tar -czf "$file" -C / $srcs 2>/dev/null && [ -s "$file" ]; then
        echo "$(date '+%F %T') 备份完成 $file ($(wc -c < "$file") B) 包含:$srcs"
    else
        rm -f "$file"; file="$TARGET/ikuai-backup-$ts.tar"
        if tar -cf "$file" -C / $srcs 2>/dev/null && [ -s "$file" ]; then
            echo "$(date '+%F %T') 备份完成(无gzip) $file ($(wc -c < "$file") B) 包含:$srcs"
        else
            echo "$(date '+%F %T') 备份失败 tar 出错 目标 $TARGET"; rm -f "$file"; rmdir "$lock"; return 1
        fi
    fi
    # 保留最近 KEEP 份
    ls -t "$TARGET"/ikuai-backup-*.tar.gz "$TARGET"/ikuai-backup-*.tar 2>/dev/null | tail -n +$((KEEP+1)) | while read -r old; do
        rm -f "$old" && echo "$(date '+%F %T') 删除旧备份 $old"
    done
    rmdir "$lock"
    return 0
}
if [ "$1" = "once" ]; then do_backup; exit $?; fi
echo "$(date '+%F %T') backup 守护启动, 间隔 ${OPT:-24} 小时, 启动立即备份一次"
while :; do
    do_backup
    . "$CONFIG_DIR/config.sh" 2>/dev/null
    sleep_secs $(( ${OPT:-24} * 3600 ))
done
