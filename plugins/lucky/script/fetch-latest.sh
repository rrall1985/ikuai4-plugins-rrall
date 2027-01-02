#!/bin/bash
# fetch-latest.sh <plugin_dir> <log_dir> [--check]
# Probe the official Lucky release dir and fetch the newest wanji
# (non-Docker) x86_64 build, beta releases included: version dirs are
# tried from highest numeric version down (v3.11.0beta beats v3.10.0;
# for the same numeric version a stable dir beats its beta dir), never
# below the pinned floor 3.10.0. First candidate whose wanji tarball
# downloads and passes ELF/size sanity wins. Any total failure exits 1
# and the caller falls back to the pinned build. Boot never calls this.
# --check only probes and prints LATEST_DIR/LATEST_VER/LATEST_URL.
# LUCKY_LATEST=0 disables; LUCKY_RELEASE_BASE overrides the release host
# (used by tests).
PLUGIN_DIR="${1:-}"
LOG_DIR="${2:-/tmp}"
CHECK_ONLY=0
[ "${3:-}" = "--check" ] && CHECK_ONLY=1
BASE="${LUCKY_RELEASE_BASE:-https://release.66666.host}"
FLOOR_KEY=3010000

[ -n "$PLUGIN_DIR" ] || { echo "usage: fetch-latest.sh <plugin_dir> <log_dir> [--check]" >&2; exit 2; }
[ "${LUCKY_LATEST:-1}" = "0" ] && { echo "lucky-latest: disabled by LUCKY_LATEST=0"; exit 1; }

log_latest() {
    mkdir -p "$LOG_DIR" 2>/dev/null
    echo "$(date '+%F %T' 2>/dev/null) lucky-latest: $*" >>"$LOG_DIR/install-download.log" 2>/dev/null
    echo "lucky-latest: $*"
}
dl() { # $1 url $2 out $3 maxsec
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 5 --max-time "$3" -A "ikuai4-plugins install" -o "$2" "$1" 2>/dev/null
    elif command -v wget >/dev/null 2>&1; then
        wget -q -T 30 -O "$2" "$1" 2>/dev/null
    else
        return 1
    fi
    [ -s "$2" ]
}

tmp="$(mktemp -d "${TMPDIR:-/tmp}/lucky-latest.XXXXXX" 2>/dev/null)" || exit 1
trap 'rm -rf "$tmp"' EXIT

if ! dl "$BASE/" "$tmp/index.html" 30; then
    log_latest "probe failed"
    exit 1
fi
# Candidate version dirs, highest first, beta included. Same numeric
# version: stable dir (ends in digit) before beta dir.
candidates="$(grep -oE 'href="\./v[0-9]+\.[0-9]+\.[0-9]+[a-z]*/"' "$tmp/index.html" 2>/dev/null \
    | sed -e 's|href="\./||' -e 's|/"$||' \
    | awk '{ v=$0; sub(/^v/,"",v); beta=(v ~ /[a-z]$/); sub(/[a-z]+$/,"",v);
             split(v,a,"."); k=a[1]*1000000+a[2]*1000+a[3];
             print k, (beta?0:1), $0 }' \
    | sort -k1,1nr -k2,2nr \
    | awk -v floor="$FLOOR_KEY" '$1>=floor{print $3}')"
[ -n "$candidates" ] || { log_latest "no version dir >= floor"; exit 1; }

for dir in $candidates; do
    ver="$(printf '%s' "$dir" | sed -e 's/^v//' -e 's/[a-z]*$//')"
    if ! dl "$BASE/$dir/" "$tmp/ver.html" 30; then
        log_latest "$dir listing failed, try next"
        continue
    fi
    sub="$(grep -oE 'href="\./[0-9]+\.[0-9]+\.[0-9]+_wanji/"' "$tmp/ver.html" 2>/dev/null \
        | head -n1 | sed -e 's|href="\./||' -e 's|/"$||')"
    [ -n "$sub" ] || { log_latest "no wanji subdir in $dir, try next"; continue; }
    if ! dl "$BASE/$dir/$sub/" "$tmp/sub.html" 30; then
        log_latest "$dir/$sub listing failed, try next"
        continue
    fi
    file="$(grep -oE 'lucky_[0-9]+\.[0-9]+\.[0-9]+_Linux_x86_64_wanji\.tar\.gz' "$tmp/sub.html" 2>/dev/null | head -n1)"
    [ -n "$file" ] || { log_latest "no x86_64 wanji tarball in $dir/$sub, try next"; continue; }
    url="$BASE/$dir/$sub/$file"
    if [ "$CHECK_ONLY" = "1" ]; then
        echo "LATEST_DIR=$dir"
        echo "LATEST_VER=$ver"
        echo "LATEST_URL=$url"
        exit 0
    fi
    log_latest "latest candidate $dir -> $url"
    if ! dl "$url" "$tmp/pkg.tar.gz" 900; then
        log_latest "download failed for $dir, try next"
        continue
    fi
    rm -rf "$tmp/x"; mkdir -p "$tmp/x"
    if ! tar -xzf "$tmp/pkg.tar.gz" -C "$tmp/x" lucky 2>/dev/null; then
        rm -rf "$tmp/x"; mkdir -p "$tmp/x"
        tar -xzf "$tmp/pkg.tar.gz" -C "$tmp/x" 2>/dev/null \
            || { log_latest "extract failed for $dir, try next"; continue; }
    fi
    bin="$tmp/x/lucky"
    [ -f "$bin" ] || bin="$(find "$tmp/x" -type f -name lucky 2>/dev/null | head -n1)"
    bsize=0; bmagic=""
    if [ -n "$bin" ] && [ -f "$bin" ]; then
        bsize="$(wc -c <"$bin" 2>/dev/null | tr -d ' ')"
        bmagic="$(dd if="$bin" bs=1 count=3 skip=1 2>/dev/null)"
    fi
    if [ -z "$bin" ] || [ ! -s "$bin" ] || [ "${bsize:-0}" -lt 10485760 ] || [ "$bmagic" != "ELF" ]; then
        log_latest "binary sanity failed for $dir (size=$bsize magic=$bmagic), try next"
        continue
    fi
    mkdir -p "$PLUGIN_DIR/bin" "$PLUGIN_DIR/.downloaded" || exit 1
    cp -f "$bin" "$PLUGIN_DIR/bin/lucky.fetch-new" || exit 1
    chmod 755 "$PLUGIN_DIR/bin/lucky.fetch-new"
    mv -f "$PLUGIN_DIR/bin/lucky.fetch-new" "$PLUGIN_DIR/bin/lucky" || exit 1
    printf '%s\n%s\n%s\n' "$url" "$dir" "$(date '+%F %T' 2>/dev/null)" \
        > "$PLUGIN_DIR/.downloaded/lucky-latest-$ver"
    printf '%s %s\n' "$ver" "$dir" > "$PLUGIN_DIR/.downloaded/lucky-version.txt"
    log_latest "installed latest wanji $ver ($dir)"
    echo "INSTALLED_DIR=$dir"
    echo "INSTALLED_VER=$ver"
    exit 0
done

log_latest "all candidates failed"
exit 1
