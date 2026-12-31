#!/bin/bash
# bypass_sync daemon (self-implemented; idea borrowed from the public
# ikuai-bypass concept, no AGPL code copied).
#   daemon.sh once = one sync round; no arg = loop every OPT hours.
# Downloads IP/domain lists, validates + dedupes + chunks them and
# writes preview payloads under $CONFIG_DIR/out/. Only when MODE=apply
# (and a password is configured) does it log in to the local iKuai web
# API and replace rules whose comment carries our rrall_bypass_<tag>_
# marker. Any source failing aborts the whole round before any write,
# so the router keeps the previous rules (fail-closed).
trap 'exit 0' TERM INT
LIST="$CONFIG_DIR/list.txt"
OUT_DIR="$CONFIG_DIR/out"
MAX_BYTES=20971520
log() { echo "$(date '+%F %T') $*"; }
sleep_secs() { local n=$1; while [ "$n" -gt 0 ]; do sleep 5 & wait $!; n=$((n-5)); done; }

# ---------- list normalizers (stdin raw, stdout entries, stderr counts) ----------
normalize_ip() {
    awk '
    function octet(s) { return (s ~ /^[0-9]+$/ && s+0 <= 255 && length(s) <= 3) }
    {
        line = $0; sub(/\r$/, "", line)
        sub(/#.*/, "", line); gsub(/^[ \t]+|[ \t]+$/, "", line)
        if (line == "") next
        n = split(line, p, "/")
        if (n > 2) { skip++; next }
        if (n == 2 && (p[2] !~ /^[0-9]+$/ || p[2]+0 > 32)) { skip++; next }
        m = split(p[1], o, ".")
        if (m != 4 || !octet(o[1]) || !octet(o[2]) || !octet(o[3]) || !octet(o[4])) { skip++; next }
        print line; ok++
    }
    END { printf "%d %d\n", ok+0, skip+0 > "/dev/stderr" }'
}

normalize_domain() {
    awk '
    function isdomain(d,   n,p) {
        if (length(d) < 4 || length(d) > 253) return 0
        if (d !~ /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/) return 0
        n = split(d, p, ".")
        if (length(p[n]) < 2 || p[n] ~ /^[0-9]+$/) return 0
        return 1
    }
    function emit(d) {
        d = tolower(d); sub(/\.$/, "", d); sub(/^\*\./, "", d)
        if (isdomain(d)) { print d; ok++ } else skip++
    }
    {
        line = $0; sub(/\r$/, "", line)
        gsub(/^[ \t]+|[ \t]+$/, "", line)
        if (line == "" || line ~ /^[#!]/) next
        if (line ~ /^@@/) { skip++; next }
        if (line ~ /^\|\|/) {
            rest = substr(line, 3); sub(/[\^$].*$/, "", rest)
            if (rest ~ /[\/*]/) { skip++; next }
            sub(/:[0-9]+$/, "", rest); emit(rest); next
        }
        if (line ~ /^(0\.0\.0\.0|127\.0\.0\.1|::1?)[ \t]/) {
            n = split(line, a, /[ \t]+/)
            for (i = 2; i <= n; i++) { if (a[i] ~ /^#/) break; emit(a[i]) }
            next
        }
        if (line ~ /^[A-Za-z0-9.*-]+$/) { emit(line); next }
        skip++
    }
    END { printf "%d %d\n", ok+0, skip+0 > "/dev/stderr" }'
}

fetch() { # url outfile
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 10 --max-time 120 --max-filesize $MAX_BYTES \
            -A "ikuai4-bypass-sync/1.0" -o "$2" "$1" </dev/null 2>/dev/null
        return $?
    elif command -v wget >/dev/null 2>&1; then
        wget -q -T 120 -O - "$1" 2>/dev/null | head -c $((MAX_BYTES+1)) > "$2"
        [ "${PIPESTATUS[0]}" -eq 0 ] || return 1
        [ "$(wc -c < "$2")" -le $MAX_BYTES ] || return 1
        return 0
    fi
    log "无 curl/wget, 无法下载"
    return 1
}

jesc() { # stdin text -> JSON string content (newlines become \n)
    awk 'BEGIN{ORS=""} {
        if (NR>1) printf "\\n"
        for (i=1;i<=length($0);i++) { c=substr($0,i,1)
            if (c=="\"") printf "\\\""
            else if (c=="\\") printf "\\\\"
            else if (c=="\t") printf "\\t"
            else if (c=="\r") printf "\\r"
            else printf "%s", c }
    }'
}

# Build one Action/call body per chunk into $3 (payload jsonl).
# $1=type $2=tag $3=outfile $4=entries-file ; uses TARGET SRC_ADDR CHUNK
build_payload() {
    local type=$1 tag=$2 out=$3 entries=$4
    local total chunks i start chunk_file joined name
    total=$(wc -l < "$entries"); total=${total//[[:space:]]/}
    chunks=$(( (total + CHUNK - 1) / CHUNK ))
    : > "$out"
    i=1
    while [ "$i" -le "$chunks" ]; do
        start=$(( (i-1) * CHUNK + 1 ))
        chunk_file="$TMPD/chunk.txt"
        sed -n "${start},$((start + CHUNK - 1))p" "$entries" > "$chunk_file"
        joined=$(jesc < "$chunk_file")
        if [ "$type" = "isp" ]; then
            name=$TARGET
            [ "$chunks" -gt 1 ] && name="$TARGET-$i"
            printf '{"func_name":"custom_isp","action":"add","param":{"name":"%s","ipgroup":"%s","comment":"rrall_bypass_%s_%s"}}\n' \
                "$(printf %s "$name" | jesc)" "$joined" "$tag" "$i" >> "$out"
        else
            printf '{"func_name":"stream_domain","action":"add","param":{"interface":"%s","src_addr":"%s","domain":"%s","enabled":"yes","week":"1234567","time":"00:00-23:59","comment":"rrall_bypass_%s_%s"}}\n' \
                "$(printf %s "$TARGET" | jesc)" "$(printf %s "$SRC_ADDR" | jesc)" \
                "$joined" "$tag" "$i" >> "$out"
        fi
        i=$((i+1))
    done
    echo "$chunks"
}

# ---------- iKuai web API (apply mode only) ----------
api_result() { grep -o '"Result"[[:space:]]*:[[:space:]]*[0-9]*' "$1" 2>/dev/null | head -n1 | grep -o '[0-9]*$'; }
api_errmsg() { sed -n 's/.*"ErrMsg"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$1" 2>/dev/null | head -n1; }

api_post() { # path bodyfile respfile ; rc=0 when Result is a success code
    local path=$1 body=$2 resp=$3 code result
    local insecure=""
    [ "$INSECURE_TLS" = "yes" ] && insecure="-k"
    code=$(curl -s $insecure --connect-timeout 10 --max-time 60 \
        -b "$TMPD/cookies.txt" -c "$TMPD/cookies.txt" \
        -H 'Content-Type: application/json' --data @"$body" \
        -o "$resp" -w '%{http_code}' "$BASE_URL$path" </dev/null 2>/dev/null)
    result=$(api_result "$resp")
    case "$result" in
        10000|30000) return 0 ;;
        *) log "API $path 失败 HTTP=$code Result=${result:-无} ErrMsg=$(api_errmsg "$resp")"
           return 1 ;;
    esac
}

api_login() {
    command -v curl >/dev/null 2>&1 || { log "apply 需要 curl, 本机无 curl"; return 1; }
    command -v md5sum >/dev/null 2>&1 || { log "apply 需要 md5sum"; return 1; }
    local md5 pass
    md5=$(printf %s "$PASSWORD" | md5sum | awk '{print $1}')
    pass=$(printf %s "salt_11$PASSWORD" | base64 | tr -d '\n')
    printf '{"username":"%s","passwd":"%s","pass":"%s"}' \
        "$(printf %s "$USERNAME" | jesc)" "$md5" "$pass" > "$TMPD/login.json"
    : > "$TMPD/cookies.txt"; chmod 600 "$TMPD/cookies.txt" "$TMPD/login.json"
    api_post "/Action/login" "$TMPD/login.json" "$TMPD/login.resp" || return 1
    log "已登录爱快 API ($BASE_URL, 用户 $USERNAME)"
    return 0
}

api_show() { # func respfile
    printf '{"func_name":"%s","action":"show","param":{"TYPE":"data,total","limit":"0,2000","ORDER_BY":"","ORDER":""}}' "$1" > "$TMPD/show.json"
    api_post "/Action/call" "$TMPD/show.json" "$2"
}

# ids of our marker rules for tag $2 in show-response $1 -> stdout, one per line
marker_ids() {
    sed 's/}[[:space:]]*,[[:space:]]*{/},{/g' "$1" | awk -v marker="rrall_bypass_$2_" '
        BEGIN { RS = "},{" }
        {
            id = ""; comment = ""
            if (match($0, /"id"[ \t]*:[ \t]*[0-9]+/)) {
                s = substr($0, RSTART, RLENGTH); sub(/.*:/, "", s); gsub(/[ \t]/, "", s); id = s
            }
            if (match($0, /"comment"[ \t]*:[ \t]*"[^"]*"/)) {
                s = substr($0, RSTART, RLENGTH)
                sub(/^"comment"[ \t]*:[ \t]*"/, "", s); sub(/"$/, "", s); comment = s
            }
            if (id != "" && index(comment, marker) == 1) print id
        }' 
}

api_del() { # func id
    printf '{"func_name":"%s","action":"del","param":{"id":"%s"}}' "$1" "$2" > "$TMPD/del.json"
    api_post "/Action/call" "$TMPD/del.json" "$TMPD/del.resp"
}

func_of() { [ "$1" = "isp" ] && echo custom_isp || echo stream_domain; }

apply_all() { # reads $TMPD/sources.tsv (type tag target url) + payloads in $TMPD
    [ -n "$PASSWORD" ] || { log "MODE=apply 但 PASSWORD 为空, 拒绝写路由器"; return 1; }
    api_login || return 1
    # Phase 1: show + backup every touched rule set before deleting anything.
    local type tag target url func
    while IFS="$(printf '\t')" read -r type tag target url; do
        func=$(func_of "$type")
        if ! api_show "$func" "$TMPD/show-$tag.json"; then
            log "读取现有 $func 规则失败(tag=$tag), 整轮中止, 未删除任何规则"
            return 1
        fi
        marker_ids "$TMPD/show-$tag.json" "$tag" > "$TMPD/ids-$tag.txt"
        log "tag=$tag 现有自有标记规则 $(wc -l < "$TMPD/ids-$tag.txt" | tr -d ' ') 条"
    done < "$TMPD/sources.tsv"
    mkdir -p "$CONFIG_DIR/backup"
    local stamp=$(date '+%Y%m%d%H%M%S')
    cat "$TMPD"/show-*.json > "$CONFIG_DIR/backup/show-$stamp.json" 2>/dev/null
    chmod 600 "$CONFIG_DIR/backup/show-$stamp.json" 2>/dev/null
    ls -t "$CONFIG_DIR/backup"/show-*.json 2>/dev/null | tail -n +4 | while read -r f; do rm -f "$f"; done
    log "写前备份: $CONFIG_DIR/backup/show-$stamp.json (保留最近 3 份)"
    # Phase 2: per source delete own marker rules, add new chunks, verify.
    while IFS="$(printf '\t')" read -r type tag target url; do
        func=$(func_of "$type")
        local id
        while read -r id; do
            [ -n "$id" ] || continue
            if ! api_del "$func" "$id"; then
                log "删除旧标记规则失败 $func id=$id (tag=$tag), 中止; 已删部分见备份恢复"
                return 1
            fi
        done < "$TMPD/ids-$tag.txt"
        local n=0 line
        while IFS= read -r line; do
            [ -n "$line" ] || continue
            printf %s "$line" > "$TMPD/add.json"
            if ! api_post "/Action/call" "$TMPD/add.json" "$TMPD/add.resp"; then
                log "添加新规则失败 $func tag=$tag 第 $((n+1)) 片, 中止; 旧规则已删, 备份在 $CONFIG_DIR/backup/"
                return 1
            fi
            n=$((n+1))
        done < "$TMPD/payload-$tag.jsonl"
        if api_show "$func" "$TMPD/verify-$tag.json"; then
            local got=$(marker_ids "$TMPD/verify-$tag.json" "$tag" | wc -l | tr -d ' ')
            if [ "$got" -ne "$n" ]; then
                log "警告: tag=$tag 写入 $n 片, 回读标记规则 $got 条, 请到爱快后台核对"
                return 1
            fi
            log "tag=$tag 已同步 $n 片并回读确认"
        else
            log "警告: tag=$tag 已写入 $n 片但回读失败, 请到爱快后台核对"
            return 1
        fi
    done < "$TMPD/sources.tsv"
    return 0
}

# ---------- one sync round ----------
update() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" "$OUT_DIR"
    local lock="$CONFIG_DIR/.sync.lock"
    if ! mkdir "$lock" 2>/dev/null; then
        local lpid=$(cat "$lock/pid" 2>/dev/null)
        if [ -n "$lpid" ] && kill -0 "$lpid" 2>/dev/null; then
            log "已有同步在进行(pid $lpid), 跳过本次"; return 1
        fi
        rm -rf "$lock"; mkdir "$lock" 2>/dev/null || return 1
    fi
    echo $$ > "$lock/pid"
    TMPD=$(mktemp -d "$CONFIG_DIR/.tmp.XXXXXX" 2>/dev/null)
    if [ -z "$TMPD" ]; then log "无法创建临时目录"; rm -rf "$lock"; return 1; fi
    chmod 700 "$TMPD"

    MODE=dryrun; BASE_URL=https://127.0.0.1; USERNAME=admin; PASSWORD=""
    INSECURE_TLS=yes; CHUNK=500; SRC_ADDR=""
    : > "$TMPD/sources.tsv"
    local line key val rest type tag target url
    while IFS= read -r line || [ -n "$line" ]; do
        line=$(printf %s "$line" | tr -d '\r')
        case "$line" in ''|'#'*) continue;; esac
        key=${line%%=*}; val=${line#*=}
        case "$key" in
            MODE) MODE=$val ;;
            BASE_URL) BASE_URL=${val%/} ;;
            USERNAME) USERNAME=$val ;;
            PASSWORD) PASSWORD=$val ;;
            INSECURE_TLS) INSECURE_TLS=$val ;;
            CHUNK) CHUNK=$val ;;
            SRC_ADDR) SRC_ADDR=$val ;;
            SOURCE)
                type=$(printf %s "$val" | cut -d'|' -f1)
                tag=$(printf %s "$val" | cut -d'|' -f2)
                target=$(printf %s "$val" | cut -d'|' -f3)
                url=$(printf %s "$val" | cut -d'|' -f4-)
                printf '%s\t%s\t%s\t%s\n' "$type" "$tag" "$target" "$url" >> "$TMPD/sources.tsv"
                ;;
            *) log "忽略不识别的配置键: $key" ;;
        esac
    done < "$LIST" 2>/dev/null

    case "$CHUNK" in ''|*[!0-9]*) CHUNK=500;; esac
    [ "$CHUNK" -ge 50 ] && [ "$CHUNK" -le 5000 ] || CHUNK=500
    if [ ! -s "$TMPD/sources.tsv" ]; then
        log "未配置任何 SOURCE 规则源, 请在管理页填写后保存"
        rm -rf "$TMPD" "$lock"; return 1
    fi

    # Fetch + normalize + payload for ALL sources first (fail-closed).
    : > "$TMPD/manifest.tsv"
    local counts ok skip total chunks sha
    while IFS="$(printf '\t')" read -r type tag target url; do
        TARGET=$target
        if ! fetch "$url" "$TMPD/raw.txt" || [ ! -s "$TMPD/raw.txt" ]; then
            log "下载失败 tag=$tag url=$url, 整轮中止, 保留旧规则/旧预览"
            rm -rf "$TMPD" "$lock"; return 1
        fi
        if [ "$type" = "isp" ]; then
            normalize_ip < "$TMPD/raw.txt" > "$TMPD/norm.txt" 2> "$TMPD/counts.txt"
        else
            normalize_domain < "$TMPD/raw.txt" > "$TMPD/norm.txt" 2> "$TMPD/counts.txt"
        fi
        sort -u "$TMPD/norm.txt" > "$TMPD/entries-$tag.txt"
        total=$(wc -l < "$TMPD/entries-$tag.txt" | tr -d ' ')
        ok=$(awk '{print $1}' "$TMPD/counts.txt"); skip=$(awk '{print $2}' "$TMPD/counts.txt")
        if [ "$total" -eq 0 ]; then
            log "tag=$tag 有效条目为 0(跳过 ${skip:-0}), 整轮中止, 保留旧规则/旧预览"
            rm -rf "$TMPD" "$lock"; return 1
        fi
        chunks=$(build_payload "$type" "$tag" "$TMPD/payload-$tag.jsonl" "$TMPD/entries-$tag.txt")
        sha=$(sha256sum "$TMPD/entries-$tag.txt" 2>/dev/null | awk '{print $1}')
        [ -n "$sha" ] || sha=$(md5sum "$TMPD/entries-$tag.txt" | awk '{print $1}')
        printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$type" "$tag" "$target" "$total" "$chunks" "$sha" >> "$TMPD/manifest.tsv"
        log "源 tag=$tag type=$type target=$target 有效 $total 条(原始有效 ${ok:-?}/跳过 ${skip:-?}) 分 $chunks 片 sha=${sha%????????????????????????????????????????????????????}"
    done < "$TMPD/sources.tsv"

    # Publish previews atomically only after every source succeeded.
    while IFS="$(printf '\t')" read -r type tag target total chunks sha; do
        cp -f "$TMPD/entries-$tag.txt" "$OUT_DIR/.$tag.txt.tmp" && mv -f "$OUT_DIR/.$tag.txt.tmp" "$OUT_DIR/$tag.txt"
        cp -f "$TMPD/payload-$tag.jsonl" "$OUT_DIR/.$tag.payload.tmp" && mv -f "$OUT_DIR/.$tag.payload.tmp" "$OUT_DIR/$tag.payload.jsonl"
    done < "$TMPD/manifest.tsv"
    cp -f "$TMPD/manifest.tsv" "$OUT_DIR/.manifest.tmp" && mv -f "$OUT_DIR/.manifest.tmp" "$OUT_DIR/manifest.tsv"
    {
        echo "time=$(date '+%F %T')"
        echo "mode=$MODE"
        cat "$TMPD/manifest.tsv"
    } > "$CONFIG_DIR/status.txt"

    if [ "$MODE" = "apply" ]; then
        if apply_all; then
            log "同步完成(apply): 已写路由器, 预览在 $OUT_DIR"
            rm -rf "$TMPD" "$lock"; return 0
        fi
        log "同步失败(apply): 见上, 预览已更新在 $OUT_DIR"
        rm -rf "$TMPD" "$lock"; return 1
    fi
    log "同步完成(dry-run): 未写路由器, 预览 payload 在 $OUT_DIR/*.payload.jsonl, 确认无误后改 MODE=apply"
    rm -rf "$TMPD" "$lock"
    return 0
}

if [ "$1" = "once" ]; then update; exit $?; fi
log "bypass_sync 守护启动, 间隔 ${OPT:-24} 小时, 启动立即同步一次(模式见 list.txt MODE)"
while :; do
    update
    . "$CONFIG_DIR/config.sh" 2>/dev/null
    case "$OPT" in ''|*[!0-9]*) OPT=24;; esac
    [ "$OPT" -ge 1 ] || OPT=24
    sleep_secs $((OPT * 3600))
done
