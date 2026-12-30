#!/bin/bash
# adguard_rules daemon: daemon.sh once = update once; no arg = loop every OPT hours
# Downloads rule sources from list.txt, merges/dedupes domains into
# $CONFIG_DIR/hosts.txt (0.0.0.0 domain) and $CONFIG_DIR/adguard.txt (||domain^).
# Optional @agh lines: push to AdGuard Home API (add_url + refresh).
trap 'exit 0' TERM INT
LIST="$CONFIG_DIR/list.txt"
OUT_HOSTS="$CONFIG_DIR/hosts.txt"
OUT_AG="$CONFIG_DIR/adguard.txt"
MAX_BYTES=20971520
log() { echo "$(date '+%F %T') $*"; }
sleep_secs() { local n=$1; while [ "$n" -gt 0 ]; do sleep 5 & wait $!; n=$((n-5)); done; }

# stdin: raw rules in adblock/hosts/plain format; stdout: domains (with dups);
# stderr: "<valid> <skipped>"
normalize() {
    awk '
    function isdomain(d,   n,p) {
        if (length(d) < 4 || length(d) > 253) return 0
        if (d !~ /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/) return 0
        n = split(d, p, ".")
        if (length(p[n]) < 2 || p[n] ~ /^[0-9]+$/) return 0
        return 1
    }
    function emit(d) {
        d = tolower(d); sub(/\.$/, "", d)
        if (isdomain(d)) { print d; ok++ } else skip++
    }
    {
        line = $0; sub(/\r$/, "", line)
        gsub(/^[ \t]+|[ \t]+$/, "", line)
        if (line == "") next
        if (line ~ /^[#!]/) next
        if (line ~ /^@@/) { skip++; next }
        if (line ~ /^\|\|/) {
            rest = substr(line, 3)
            sub(/[\^$].*$/, "", rest)
            if (rest ~ /[\/*]/) { skip++; next }
            sub(/:[0-9]+$/, "", rest)
            emit(rest); next
        }
        if (line ~ /^(0\.0\.0\.0|127\.0\.0\.1|::1?)[ \t]/) {
            n = split(line, a, /[ \t]+/)
            for (i = 2; i <= n; i++) {
                if (a[i] ~ /^#/) break
                emit(a[i])
            }
            next
        }
        if (line ~ /^[A-Za-z0-9.-]+$/) { emit(line); next }
        skip++
    }
    END { printf "%d %d\n", ok+0, skip+0 > "/dev/stderr" }
    '
}

fetch() { # url outfile
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 10 --max-time 120 --max-filesize $MAX_BYTES \
            -A "ikuai4-adguard-rules/1.0" -o "$2" "$1" 2>/dev/null
        return $?
    elif command -v wget >/dev/null 2>&1; then
        wget -q -T 120 -O - "$1" 2>/dev/null | head -c $((MAX_BYTES+1)) > "$2"
        local st=${PIPESTATUS[0]}
        [ "$st" -eq 0 ] || return 1
        [ "$(wc -c < "$2")" -le $MAX_BYTES ] || return 1
        return 0
    fi
    log "无 curl/wget, 无法下载"
    return 1
}

valid_url() {
    case "$1" in http://*|https://*) ;; *) return 1;; esac
    case "$1" in *[[:space:]\'\"\\\`\$\;\<\>\|]*) return 1;; esac
    return 0
}

push_agh() { # uses AGH_BASE AGH_USER AGH_PASS AGH_NAME AGH_URL
    [ -n "$AGH_BASE" ] || return 0
    if ! command -v curl >/dev/null 2>&1; then
        log "推送 AdGuard Home 需要 curl, 本机无 curl, 跳过推送(本地文件已生成)"
        return 0
    fi
    local base=${AGH_BASE%/}
    case "$base" in http://*|https://*) ;; *) log "AdGuard Home 地址不合法, 跳过推送: $AGH_BASE"; return 0;; esac
    case "$base" in *[@?#[:space:]\'\"\\\`\$\;\<\>\|]*) log "AdGuard Home 地址含非法字符, 跳过推送"; return 0;; esac
    case "$AGH_NAME" in ''|*[!A-Za-z0-9._-]*) AGH_NAME="rrall-merged";; esac
    local filter_url="$OUT_HOSTS"
    if [ -n "$AGH_URL" ]; then
        if valid_url "$AGH_URL"; then filter_url="$AGH_URL";
        else log "@agh_url 不合法, 改用本机文件路径推送"; fi
    fi
    local tmpd="$1" body="$1/agh.json" resp="$1/agh.resp" cfg="$1/curl.cfg"
    printf '{"name":"%s","url":"%s","whitelist":false}' "$AGH_NAME" "$filter_url" > "$body"
    local auth=()
    if [ -n "$AGH_USER" ]; then
        local u=$(printf %s "$AGH_USER" | sed 's/\\/\\\\/g; s/"/\\"/g')
        local p=$(printf %s "$AGH_PASS" | sed 's/\\/\\\\/g; s/"/\\"/g')
        ( umask 077; printf 'user = "%s:%s"\n' "$u" "$p" > "$cfg" )
        auth=(-K "$cfg")
    fi
    local code
    code=$(curl -s --max-time 30 -o "$resp" -w '%{http_code}' "${auth[@]}" \
        -H 'Content-Type: application/json' --data @"$body" \
        "$base/control/filtering/add_url" 2>/dev/null)
    if [ "$code" = "200" ]; then
        log "AdGuard Home 已添加过滤器 $AGH_NAME -> $filter_url"
    else
        log "AdGuard Home add_url 返回 HTTP $code (若过滤器已存在属正常, 继续刷新): $(head -c 200 "$resp" 2>/dev/null)"
    fi
    printf '{"force":true}' > "$body"
    code=$(curl -s --max-time 60 -o "$resp" -w '%{http_code}' "${auth[@]}" \
        -H 'Content-Type: application/json' --data @"$body" \
        "$base/control/filtering/refresh" 2>/dev/null)
    if [ "$code" = "200" ]; then
        log "AdGuard Home 过滤器刷新成功"
    else
        log "AdGuard Home 刷新失败 HTTP $code: $(head -c 200 "$resp" 2>/dev/null) (不影响本地规则文件, 可在 AGH 界面手动添加 $filter_url)"
    fi
    rm -f "$cfg"
    return 0
}

update() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR"
    local lock="$CONFIG_DIR/.update.lock"
    if ! mkdir "$lock" 2>/dev/null; then
        local lpid=$(cat "$lock/pid" 2>/dev/null)
        if [ -n "$lpid" ] && kill -0 "$lpid" 2>/dev/null; then
            log "已有更新在进行(pid $lpid), 跳过本次"
            return 1
        fi
        rm -rf "$lock"; mkdir "$lock" 2>/dev/null || return 1
    fi
    echo $$ > "$lock/pid"
    local tmpd=$(mktemp -d "$CONFIG_DIR/.tmp.XXXXXX" 2>/dev/null)
    if [ -z "$tmpd" ]; then log "无法创建临时目录"; rm -rf "$lock"; return 1; fi

    AGH_BASE=""; AGH_USER=""; AGH_PASS=""; AGH_NAME="rrall-merged"; AGH_URL=""
    local urls="" a b c d rest
    while read -r a b c d rest; do
        case "$a" in
            ''|'#'*) continue;;
            @agh) AGH_BASE=$b; AGH_USER=$c; AGH_PASS=$d;;
            @agh_name) AGH_NAME=$b;;
            @agh_url) AGH_URL=$b;;
            http://*|https://*) urls="$urls $a";;
            *) log "忽略不识别的行: $a";;
        esac
    done < "$LIST" 2>/dev/null

    if [ -z "$urls" ]; then
        log "未配置任何规则源 URL, 请在管理页填写后保存"
        rm -rf "$tmpd" "$lock"; return 1
    fi

    local ok_src=0 fail_src=0 raw_total=0 url counts ok skip
    : > "$tmpd/all.txt"
    for url in $urls; do
        if ! valid_url "$url"; then
            log "规则源 URL 不合法, 跳过: $url"; fail_src=$((fail_src+1)); continue
        fi
        if ! fetch "$url" "$tmpd/raw.txt" || [ ! -s "$tmpd/raw.txt" ]; then
            log "下载失败: $url"; fail_src=$((fail_src+1)); continue
        fi
        normalize < "$tmpd/raw.txt" > "$tmpd/dom.txt" 2> "$tmpd/counts.txt"
        cat "$tmpd/dom.txt" >> "$tmpd/all.txt"
        ok=$(awk '{print $1}' "$tmpd/counts.txt"); skip=$(awk '{print $2}' "$tmpd/counts.txt")
        case "$ok" in ''|*[!0-9]*) ok=$(wc -l < "$tmpd/dom.txt"); skip=0;; esac
        case "$skip" in ''|*[!0-9]*) skip=0;; esac
        raw_total=$((raw_total+ok))
        ok_src=$((ok_src+1))
        log "源 $url 有效域名 $ok 条, 跳过 $skip 条"
    done

    if [ "$ok_src" -eq 0 ]; then
        log "全部规则源下载失败, 保留旧规则文件不变"
        rm -rf "$tmpd" "$lock"; return 1
    fi
    sort -u "$tmpd/all.txt" > "$tmpd/uniq.txt"
    local total=$(wc -l < "$tmpd/uniq.txt")
    if [ "$total" -eq 0 ]; then
        log "合并后域名为 0, 保留旧规则文件不变"
        rm -rf "$tmpd" "$lock"; return 1
    fi
    {
        echo "# rrall adguard_rules merged hosts, $(date '+%F %T'), $total domains from $ok_src source(s)"
        awk '{print "0.0.0.0 " $0}' "$tmpd/uniq.txt"
    } > "$tmpd/hosts.txt"
    {
        echo "! rrall adguard_rules merged rules, $(date '+%F %T'), $total domains from $ok_src source(s)"
        awk '{print "||" $0 "^"}' "$tmpd/uniq.txt"
    } > "$tmpd/adguard.txt"
    chmod 644 "$tmpd/hosts.txt" "$tmpd/adguard.txt"
    mv -f "$tmpd/hosts.txt" "$OUT_HOSTS"
    mv -f "$tmpd/adguard.txt" "$OUT_AG"
    log "合并完成: 去重前 $raw_total 条, 去重后 $total 条 -> $OUT_HOSTS / $OUT_AG"
    [ "$fail_src" -gt 0 ] && log "警告: $fail_src 个规则源失败, 本次规则可能不完整"
    push_agh "$tmpd"
    rm -rf "$tmpd" "$lock"
    return 0
}

if [ "$1" = "once" ]; then update; exit $?; fi
log "adguard_rules 守护启动, 间隔 ${OPT:-24} 小时, 启动立即更新一次"
while :; do
    update
    . "$CONFIG_DIR/config.sh" 2>/dev/null
    case "$OPT" in ''|*[!0-9]*) OPT=24;; esac
    [ "$OPT" -ge 1 ] || OPT=24
    sleep_secs $((OPT * 3600))
done
