#!/bin/bash
# 定时备份守护: daemon.sh once = 立即备份一次后退出
# 配置 list.txt: 第1行目标目录, 第2行保留份数, 之后可选 KEY=VALUE:
#   NFS_SRC=192.168.2.3:/fs/1000/nfs/data1/ikuai-backup   异地 NFS 源(空=不用)
#   MOUNT_POINT=/mnt/ikuai-backup                   NFS 挂载点(目标目录须在其下)
#   VERIFY=yes                                      备份后 tar 校验+sha256 旁文件
. "$CONFIG_DIR/config.sh" 2>/dev/null
trap 'exit 0' TERM INT
sleep_secs() { local n=$1; while [ "$n" -gt 0 ]; do sleep 5 & wait $!; n=$((n-5)); done; }
cfg_kv() { grep "^$1=" "$CONFIG_DIR/list.txt" 2>/dev/null | head -n1 | cut -d= -f2- | tr -d '\r'; }
read_conf() {
    TARGET=$(grep -v '^[[:space:]]*#' "$CONFIG_DIR/list.txt" 2>/dev/null | grep -v '^[[:space:]]*$' | grep -v '^[A-Z_]*=' | sed -n '1p' | awk '{print $1}')
    KEEP=$(grep -v '^[[:space:]]*#' "$CONFIG_DIR/list.txt" 2>/dev/null | grep -v '^[[:space:]]*$' | grep -v '^[A-Z_]*=' | sed -n '2p' | awk '{print $1}')
    case "$KEEP" in ''|*[!0-9]*) KEEP=7;; esac
    [ "$KEEP" -ge 1 ] || KEEP=7
    NFS_SRC=$(cfg_kv NFS_SRC); MOUNT_POINT=$(cfg_kv MOUNT_POINT); VERIFY=$(cfg_kv VERIFY)
    [ -n "$MOUNT_POINT" ] || MOUNT_POINT=/mnt/ikuai-backup
    [ -n "$VERIFY" ] || VERIFY=yes
}
write_status() { # result detail
    mkdir -p "$CONFIG_DIR" 2>/dev/null; umask 077
    printf '时间: %s\n结果: %s\n目标: %s\nNFS: %s\n详情: %s\n' "$(date '+%F %T')" "$1" "$TARGET" "${NFS_SRC:-未配置(本地目录)}" "$2" > "$CONFIG_DIR/status.txt"
    chmod 600 "$CONFIG_DIR/status.txt" 2>/dev/null
}
ensure_target() {
    if [ -n "$NFS_SRC" ]; then
        case "$TARGET" in "$MOUNT_POINT"|"$MOUNT_POINT"/*) ;; *)
            echo "$(date '+%F %T') 目标目录 $TARGET 不在 NFS 挂载点 $MOUNT_POINT 下, 拒绝(防误写本地)"; return 1;; esac
        mkdir -p "$MOUNT_POINT" 2>/dev/null || { echo "$(date '+%F %T') 挂载点不可建: $MOUNT_POINT"; return 1; }
        if ! grep -q " $MOUNT_POINT nfs" /proc/mounts 2>/dev/null; then
            echo "$(date '+%F %T') 挂载 NFS $NFS_SRC -> $MOUNT_POINT"
            mount -t nfs -o vers=3,nolock,soft,timeo=50,retrans=2 "$NFS_SRC" "$MOUNT_POINT" 2>/dev/null \
              || mount -t nfs -o nolock,soft,timeo=50,retrans=2 "$NFS_SRC" "$MOUNT_POINT" 2>/dev/null \
              || { echo "$(date '+%F %T') NFS 挂载失败 $NFS_SRC (查飞牛 NFS 服务/导出/防火墙)"; return 1; }
        fi
        grep -q " $MOUNT_POINT nfs" /proc/mounts 2>/dev/null || { echo "$(date '+%F %T') 挂载点未确认 NFS, 拒绝写本地"; return 1; }
    fi
    mkdir -p "$TARGET" 2>/dev/null || { echo "$(date '+%F %T') 目标目录不可写: $TARGET"; return 1; }
    local probe="$TARGET/.ikuai-backup-probe-$$"
    printf 'probe %s\n' "$(date '+%F %T')" > "$probe" 2>/dev/null && rm -f "$probe" \
      || { echo "$(date '+%F %T') 目标目录写探针失败: $TARGET"; return 1; }
    return 0
}
do_backup() {
    read_conf
    if [ -z "$TARGET" ]; then echo "$(date '+%F %T') 未配置目标目录, 跳过备份"; write_status 失败 未配置目标目录; return 1; fi
    case "$TARGET" in /*) ;; *) echo "$(date '+%F %T') 目标目录须为绝对路径: $TARGET"; write_status 失败 目标非绝对路径; return 1;; esac
    local lock="$CONFIG_DIR/.backup.lock"
    mkdir "$lock" 2>/dev/null || { echo "$(date '+%F %T') 已有备份在进行, 跳过"; return 1; }
    if ! ensure_target; then write_status 失败 "目标/NFS 不可用"; rmdir "$lock"; return 1; fi
    local srcs="" p
    for p in /etc/mnt/plugins/configs /etc/mnt/ikuai /etc/ikuai /usr/ikuai/config /etc/mnt/config; do
        [ -e "$p" ] && srcs="$srcs ${p#/}"
    done
    if [ -z "$srcs" ]; then echo "$(date '+%F %T') 未找到可备份的配置目录"; write_status 失败 无配置目录; rmdir "$lock"; return 1; fi
    local ts=$(date '+%Y%m%d-%H%M%S')
    local file="$TARGET/ikuai-backup-$ts.tar.gz" tmp="$TARGET/.ikuai-backup-$ts.tmp"
    rm -f "$tmp"
    if tar -czf "$tmp" -C / $srcs 2>/dev/null && [ -s "$tmp" ]; then
        mv "$tmp" "$file" || { echo "$(date '+%F %T') 落盘改名失败 $file"; rm -f "$tmp"; write_status 失败 改名失败; rmdir "$lock"; return 1; }
    else
        rm -f "$tmp"; file="$TARGET/ikuai-backup-$ts.tar"; tmp="$TARGET/.ikuai-backup-$ts.tmp"
        if tar -cf "$tmp" -C / $srcs 2>/dev/null && [ -s "$tmp" ]; then mv "$tmp" "$file"
        else echo "$(date '+%F %T') 备份失败 tar 出错 目标 $TARGET"; rm -f "$tmp"; write_status 失败 tar出错; rmdir "$lock"; return 1; fi
    fi
    local size=$(wc -c < "$file")
    echo "$(date '+%F %T') 备份完成 $file ($size B) 包含:$srcs"
    if [ "$VERIFY" = "yes" ]; then
        if tar -tzf "$file" >/dev/null 2>&1 || tar -tf "$file" >/dev/null 2>&1; then
            echo "$(date '+%F %T') 校验通过 tar 可列目录"
        else echo "$(date '+%F %T') 校验失败 tar 不可读: $file"; write_status 失败 "校验失败 $file"; rmdir "$lock"; return 1; fi
        if command -v sha256sum >/dev/null 2>&1; then
            ( cd "$TARGET" && sha256sum "$(basename "$file")" > "$(basename "$file").sha256" ) 2>/dev/null \
              && echo "$(date '+%F %T') sha256 旁文件已写" || echo "$(date '+%F %T') sha256 旁文件写失败(不影响备份)"
        fi
    fi
    ls -t "$TARGET"/ikuai-backup-*.tar.gz "$TARGET"/ikuai-backup-*.tar 2>/dev/null | tail -n +$((KEEP+1)) | while read -r old; do
        rm -f "$old" "$old.sha256" && echo "$(date '+%F %T') 删除旧备份 $old"
    done
    write_status 成功 "$file ($size B)"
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
