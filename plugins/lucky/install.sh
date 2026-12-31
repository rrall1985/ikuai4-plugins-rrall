#!/bin/bash
# Called by framework: install.sh new|upgrade (install), install.sh boot (every boot)
PLUGIN_NAME="lucky"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME"
LOG_DIR="$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"

register() {
    mkdir -p "$CONFIG_DIR" "$LOG_DIR" /usr/ikuai/www/plugins /usr/ikuai/script /usr/ikuai/function
    chmod +x "$PLUGIN_DIR/bin/lucky" "$PLUGIN_DIR/install.sh" "$PLUGIN_DIR/uninstall.sh" "$PLUGIN_DIR/script/service.sh" 2>/dev/null
    rm -rf "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    ln -s "$PLUGIN_DIR/html" "/usr/ikuai/www/plugins/$PLUGIN_NAME"
    cp -f "$PLUGIN_DIR/script/service.sh" "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    chmod +x "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
    ln -sf "../script/plugin_$PLUGIN_NAME.sh" "/usr/ikuai/function/plugin_$PLUGIN_NAME"
    if [ ! -f "$CONFIG_DIR/config.sh" ]; then
        umask 077
        printf 'PORT=16601\nAUTOSTART=no\n' > "$CONFIG_DIR/config.sh"
        chmod 600 "$CONFIG_DIR/config.sh"
    fi
}

fetch_binaries() {
    LOG_DIR="$LOG_DIR" bash "$PLUGIN_DIR/script/fetch-binary.sh" \
        "$PLUGIN_DIR" "$PLUGIN_DIR/script/download-manifest.sh"
}

# Install-time latest: probe official release dir for highest vX.Y.Z[beta],
# download its wanji_docker x86_64 tarball. Any failure -> return 1 and the
# caller falls back to the pinned 3.10.0 (sha256-verified, mirror first).
# Boot never downloads. Set LUCKY_LATEST=0 to disable.
fetch_latest() {
    [ "${LUCKY_LATEST:-1}" = "0" ] && return 1
    local base="https://release.66666.host" tmp ver dir sub file url
    tmp="$(mktemp -d "$PLUGIN_DIR/.latest.XXXXXX" 2>/dev/null)" || return 1
    dl() { # $1 url $2 out $3 maxsec
        if command -v curl >/dev/null 2>&1; then
            curl -fsSL --connect-timeout 5 --max-time "$3" -A "ikuai4-plugins install" -o "$2" "$1" 2>/dev/null
        elif command -v wget >/dev/null 2>&1; then
            wget -q -T 30 -O "$2" "$1" 2>/dev/null
        else return 1; fi
        [ -s "$2" ]
    }
    log_latest() { mkdir -p "$LOG_DIR" 2>/dev/null; echo "$(date '+%F %T' 2>/dev/null) lucky-latest: $*" >>"$LOG_DIR/install-download.log" 2>/dev/null; echo "lucky-latest: $*"; }
    if ! dl "$base/" "$tmp/index.html" 30; then log_latest "probe failed, fallback pinned"; rm -rf "$tmp"; return 1; fi
    # highest version dir href="./v3.10.0beta/" (numeric compare, beta kept)
    dir="$(grep -oE 'href="\./v[0-9]+\.[0-9]+\.[0-9]+[a-z]*/"' "$tmp/index.html" 2>/dev/null \
        | sed -e 's|href="\./||' -e 's|/"$||' \
        | awk '{ v=$0; sub(/^v/,"",v); sub(/[a-z]+$/,"",v); split(v,a,"."); k=a[1]*1000000+a[2]*1000+a[3]; if(k>best){best=k;out=$0} } END{print out}')"
    [ -n "$dir" ] || { log_latest "no version dir, fallback pinned"; rm -rf "$tmp"; return 1; }
    ver="$(printf '%s' "$dir" | sed -e 's/^v//' -e 's/[a-z]*$//')"
    if ! dl "$base/$dir/" "$tmp/ver.html" 30; then log_latest "version listing failed, fallback pinned"; rm -rf "$tmp"; return 1; fi
    sub="$(grep -oE 'href="\./[0-9]+\.[0-9]+\.[0-9]+_wanji_docker/"' "$tmp/ver.html" 2>/dev/null | head -n1 | sed -e 's|href="\./||' -e 's|/"$||')"
    [ -n "$sub" ] || { log_latest "no wanji_docker subdir in $dir, fallback pinned"; rm -rf "$tmp"; return 1; }
    if ! dl "$base/$dir/$sub/" "$tmp/sub.html" 30; then log_latest "subdir listing failed, fallback pinned"; rm -rf "$tmp"; return 1; fi
    file="$(grep -oE 'lucky_[0-9]+\.[0-9]+\.[0-9]+_Linux_x86_64_wanji_docker\.tar\.gz' "$tmp/sub.html" 2>/dev/null | head -n1)"
    [ -n "$file" ] || { log_latest "no x86_64 wanji_docker tarball, fallback pinned"; rm -rf "$tmp"; return 1; }
    url="$base/$dir/$sub/$file"
    log_latest "latest $dir -> $url"
    if ! dl "$url" "$tmp/pkg.tar.gz" 900; then log_latest "download failed, fallback pinned"; rm -rf "$tmp"; return 1; fi
    mkdir -p "$tmp/x"
    if ! tar -xzf "$tmp/pkg.tar.gz" -C "$tmp/x" lucky 2>/dev/null; then
        rm -rf "$tmp/x"; mkdir -p "$tmp/x"
        tar -xzf "$tmp/pkg.tar.gz" -C "$tmp/x" 2>/dev/null || { log_latest "extract failed, fallback pinned"; rm -rf "$tmp"; return 1; }
    fi
    local bin="$tmp/x/lucky"
    [ -f "$bin" ] || bin="$(find "$tmp/x" -type f -name lucky 2>/dev/null | head -n1)"
    # sanity: >10MB and ELF magic, never execute it here
    local bsize=0 bmagic=""
    [ -n "$bin" ] && [ -f "$bin" ] && bsize="$(wc -c <"$bin" 2>/dev/null | tr -d ' ')"
    [ -n "$bin" ] && [ -f "$bin" ] && bmagic="$(head -c4 "$bin" 2>/dev/null | od -An -tx1 2>/dev/null | tr -d ' \n')"
    if [ -z "$bin" ] || [ ! -s "$bin" ] || [ "${bsize:-0}" -lt 10485760 ] || [ "$bmagic" != "7f454c46" ]; then
        log_latest "binary sanity failed (bin=$bin size=$bsize magic=$bmagic), fallback pinned"; rm -rf "$tmp"; return 1
    fi
    mkdir -p "$PLUGIN_DIR/bin" "$PLUGIN_DIR/.downloaded"
    cp -f "$bin" "$PLUGIN_DIR/bin/lucky.fetch-new" || { rm -rf "$tmp"; return 1; }
    chmod 755 "$PLUGIN_DIR/bin/lucky.fetch-new"
    mv -f "$PLUGIN_DIR/bin/lucky.fetch-new" "$PLUGIN_DIR/bin/lucky" || { rm -rf "$tmp"; return 1; }
    printf '%s\n%s\n' "$url" "$(date '+%F %T' 2>/dev/null)" > "$PLUGIN_DIR/.downloaded/lucky-latest-$ver"
    log_latest "installed latest wanji_docker $ver ($dir)"
    rm -rf "$tmp"
    return 0
}

case "$1" in
    boot)
        register
        . "$CONFIG_DIR/config.sh" 2>/dev/null
        if [ ! -x "$PLUGIN_DIR/bin/lucky" ]; then
            echo "$(date '+%F %T') lucky binary missing, boot does not download" >>"$LOG_DIR/boot.log"
        elif [ "$AUTOSTART" = "yes" ]; then
            "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh" start </dev/null >>"$LOG_DIR/boot.log" 2>&1 &
        fi
        ;;
    *)
        if fetch_latest; then
            :
        elif ! fetch_binaries; then
            echo "lucky binary download/verify failed, rolled back" >&2
            exit 1
        fi
        register
        ;;
esac
exit 0
