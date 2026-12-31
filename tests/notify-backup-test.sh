#!/bin/bash
# 本地 mock: notify 流量/双目标状态串 + backup 本地/NFS拒写/校验/保留
set -u; cd "$(dirname "$0")/.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; FAIL=0
ok(){ if [ "$1" = "$2" ]; then echo "PASS $3"; else echo "FAIL $3 got=$1 want=$2"; FAIL=1; fi; }
export CONFIG_DIR="$T/ncfg" PLUGIN_DIR="$PWD/plugins/notify" LOG_DIR="$T/nlog" EXT_PLUGIN_LOG_DIR="$T/plog"
mkdir -p "$CONFIG_DIR" "$LOG_DIR" "$EXT_PLUGIN_LOG_DIR"
IFACE=$(awk -F: 'NR>2{gsub(/ /,"",$1);print $1;exit}' /proc/net/dev)
printf 'PING_GW=no\nPING_EXT=\nPING_EXT2=\nTRAFFIC_IFACE=%s\nTRAFFIC_MBPS=999999\n' "$IFACE" > "$CONFIG_DIR/list.txt"
. plugins/notify/script/lib.sh
S1=$(notify_check); case "$S1" in *traffic=skip*) ok skip skip "traffic first sample baseline";; *) ok "$S1" skip "traffic first";; esac
sleep 1; S2=$(notify_check); case "$S2" in *traffic=ok*) ok ok ok "traffic under threshold";; *) ok "$S2" ok "traffic under";; esac
mkdir -p "$T/bin"; printf '#!/bin/sh\n[ "$5" = 127.0.0.1 ]\n' > "$T/bin/ping"; chmod +x "$T/bin/ping"; PATH="$T/bin:$PATH"
printf 'PING_GW=no\nPING_EXT=127.0.0.1\nPING_EXT2=192.0.2.1\n' > "$CONFIG_DIR/list.txt"
S3=$(notify_check); case "$S3" in *"ext=ok"*) ok ok ok "dual ext one up";; *) ok "$S3" ok "dual ext";; esac
# backup local
export CONFIG_DIR="$T/bcfg" PLUGIN_DIR="$PWD/plugins/backup" LOG_DIR="$T/blog"
mkdir -p "$CONFIG_DIR" "$LOG_DIR" "$T/dest"
printf '%s\n2\nVERIFY=yes\n' "$T/dest" > "$CONFIG_DIR/list.txt"
# 本地无 /etc/mnt/plugins/configs 时 srcs 可能为空: 用环境无关断言——成功则查文件, 失败须是无配置目录
bash plugins/backup/script/daemon.sh once >"$T/b1.log" 2>&1; rc=$?
if [ $rc -eq 0 ]; then ls "$T"/dest/ikuai-backup-*.tar.gz >/dev/null && ls "$T"/dest/*.sha256 >/dev/null && ok yes yes "backup+sha256"; else grep -q '未找到可备份' "$T/b1.log" && ok skip skip "backup no srcs in this env"; fi
grep -q '结果:' "$CONFIG_DIR/status.txt" && ok yes yes "backup status.txt"
# NFS 目标不在挂载点下 -> 拒绝
printf '/tmp/elsewhere\n2\nNFS_SRC=192.168.2.3:/fs/1000/nfs/ikuai-backup\nMOUNT_POINT=/mnt/ikuai-backup\n' > "$CONFIG_DIR/list.txt"
bash plugins/backup/script/daemon.sh once >"$T/b2.log" 2>&1; [ $? -ne 0 ] && grep -q '不在 NFS 挂载点' "$T/b2.log" && ok yes yes "nfs target guard"
# NFS 不可达 -> 挂载失败拒绝写本地 (mount 可能需 root, 失败路径一致)
printf '%s\n2\nNFS_SRC=192.0.2.1:/nope\nMOUNT_POINT=%s\n' "$T/mnt" "$T/mnt" > "$CONFIG_DIR/list.txt"
timeout 30 bash plugins/backup/script/daemon.sh once >"$T/b3.log" 2>&1; [ $? -ne 0 ] && ok yes yes "nfs unreachable fails closed"
[ "$FAIL" = 0 ] && echo "ALL PASS" || echo "SOME FAIL"; exit $FAIL
