#!/bin/bash
# fetch-binary.sh - install-time download of large upstream binaries.
#
# Why: ipk files over ~20MB cannot be served by the jsDelivr CDN mirror, so
# large plugins ship a small ipk and download the pinned upstream binary at
# install time instead (binary.json items marked "install_time": true;
# build.py generates script/download-manifest.sh from binary.json and copies
# this script into the ipk as script/fetch-binary.sh).
#
# Usage: fetch-binary.sh <plugin_dir> <manifest.sh>
#   manifest.sh contains fetch_one '<url>' '<sha256>' '<kind>' '<map>' lines
#   kind: tar.gz | gzip | raw | zip
#   map:  'member=dest;member=dest' (tar.gz/zip) or '=dest' (gzip/raw)
#         member/dest are paths relative to the archive / plugin dir.
#
# Download order per file:
#   1. LAN mirror cache: $IKUAI_PLUGIN_MIRROR/<sha256>/<basename-of-url>
#      default IKUAI_PLUGIN_MIRROR=http://192.168.2.3:18080/mirror
#      (rrall's fnOS mirror; set IKUAI_PLUGIN_MIRROR='' to disable, or point
#      it at your own mirror root - see README "大包拆分".)
#   2. Upstream official URL from binary.json.
# Every download is sha256-verified; a mirror copy that fails verification
# falls through to upstream, and an upstream copy that fails verification
# aborts the install.
#
# Atomicity / rollback: all files are downloaded and extracted into a staging
# dir inside the plugin dir first. Only when every file verified+extracted
# are they moved into place. Any failure before that point leaves existing
# binaries untouched and no partial files behind; exit code is non-zero so
# install.sh aborts without registering the plugin.
#
# Idempotence: a stamp file .downloaded/<sha256> plus existing dest files
# means "already fetched" and the download is skipped. Offline full packages
# (build.py --offline) ship the binaries plus these stamps, so installing
# them needs no network. Upgrading to a version with a different sha256
# re-downloads.
#
# Environment:
#   IKUAI_PLUGIN_MIRROR  mirror base URL ('' disables the mirror step)
#   LOG_DIR              if set, progress is also appended to
#                        $LOG_DIR/install-download.log
set -u

PLUGIN_DIR="${1:-}"
MANIFEST="${2:-}"
if [ -z "$PLUGIN_DIR" ] || [ -z "$MANIFEST" ] || [ ! -f "$MANIFEST" ]; then
    echo "fetch-binary: usage: fetch-binary.sh <plugin_dir> <manifest.sh>" >&2
    exit 2
fi
MIRROR_BASE="${IKUAI_PLUGIN_MIRROR-http://192.168.2.3:18080/mirror}"
STAMP_DIR="$PLUGIN_DIR/.downloaded"

log() {
    echo "fetch-binary: $*"
    if [ -n "${LOG_DIR:-}" ]; then
        mkdir -p "$LOG_DIR" 2>/dev/null
        echo "$(date '+%F %T' 2>/dev/null) fetch-binary: $*" >> "$LOG_DIR/install-download.log" 2>/dev/null
    fi
}
die() { log "ERROR: $*"; exit 1; }

ITEM_URL=(); ITEM_SHA=(); ITEM_KIND=(); ITEM_MAP=()
fetch_one() {
    ITEM_URL+=("$1"); ITEM_SHA+=("$2"); ITEM_KIND+=("$3"); ITEM_MAP+=("$4")
}
# shellcheck disable=SC1090
. "$MANIFEST"
[ "${#ITEM_URL[@]}" -gt 0 ] || die "empty manifest $MANIFEST"

# dest list of item $1, one per line
item_dests() {
    local pair
    local IFS=';'
    for pair in ${ITEM_MAP[$1]}; do echo "${pair#*=}"; done
}

check_relpath() { # reject absolute paths and .. escapes
    case "$1" in
        /*|*../*|../*|*/..|..|"") return 1 ;;
        *) return 0 ;;
    esac
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" 2>/dev/null | awk '{print $1}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 "$1" 2>/dev/null | awk '{print $NF}'
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c 'import hashlib,sys;print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$1"
    else
        echo ""
    fi
}

# download $1=url $2=outfile $3=max_seconds ; returns non-zero on failure
download() {
    local url="$1" out="$2" maxsec="$3"
    rm -f "$out"
    if command -v curl >/dev/null 2>&1; then
        curl -fL --connect-timeout 5 --max-time "$maxsec" --retry 1 --retry-delay 3 \
            -A "ikuai4-plugins install" -o "$out" "$url" 2>/dev/null
    elif command -v wget >/dev/null 2>&1; then
        # busybox wget: -T is the network timeout; no overall cap available
        wget -q -T 30 -O "$out" "$url" 2>/dev/null
    else
        log "ERROR: neither curl nor wget available, cannot download"
        return 1
    fi
    [ -s "$out" ]
}

# try one source: $1=url $2=sha $3=outfile $4=maxsec $5=label
try_source() {
    local url="$1" sha="$2" out="$3" maxsec="$4" label="$5" got
    log "downloading ($label): $url"
    if ! download "$url" "$out" "$maxsec"; then
        log "download failed ($label): $url"
        rm -f "$out"
        return 1
    fi
    got="$(sha256_of "$out")"
    if [ -z "$got" ]; then
        log "ERROR: no sha256 tool (sha256sum/openssl/python3) to verify download"
        rm -f "$out"
        return 1
    fi
    if [ "$got" != "$sha" ]; then
        log "sha256 mismatch ($label): got $got, want $sha - discarding"
        rm -f "$out"
        return 1
    fi
    log "sha256 ok ($label)"
    return 0
}

# extract item $1 from package file $2 into staging dir $3 (dest paths kept)
extract_item() {
    local idx="$1" pkg="$2" stage="$3"
    local kind="${ITEM_KIND[$idx]}" pair member dest src
    local xdir="$stage/.extract-$idx"
    mkdir -p "$xdir"
    case "$kind" in
        tar.gz)
            local members=()
            local IFS=';'
            for pair in ${ITEM_MAP[$idx]}; do members+=("${pair%%=*}"); done
            unset IFS
            # member-selective extract; fall back to full extract (busybox tar variance)
            if ! tar -xzf "$pkg" -C "$xdir" "${members[@]}" 2>/dev/null; then
                rm -rf "$xdir"; mkdir -p "$xdir"
                tar -xzf "$pkg" -C "$xdir" 2>/dev/null || return 1
            fi
            ;;
        zip)
            if command -v unzip >/dev/null 2>&1; then
                unzip -o -q "$pkg" -d "$xdir" 2>/dev/null || return 1
            elif command -v python3 >/dev/null 2>&1; then
                python3 -c 'import sys,zipfile;zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' \
                    "$pkg" "$xdir" || return 1
            else
                log "ERROR: zip package but neither unzip nor python3 available"
                return 1
            fi
            ;;
        gzip|raw)
            : # handled per-dest below, no archive members
            ;;
        *)
            log "ERROR: unsupported kind '$kind'"
            return 1
            ;;
    esac
    local IFS=';'
    for pair in ${ITEM_MAP[$idx]}; do
        member="${pair%%=*}"; dest="${pair#*=}"
        check_relpath "$dest" || { log "ERROR: bad dest '$dest'"; return 1; }
        mkdir -p "$stage/$(dirname "$dest")"
        case "$kind" in
            gzip) gzip -dc "$pkg" > "$stage/$dest" || return 1 ;;
            raw)  cp -f "$pkg" "$stage/$dest" || return 1 ;;
            *)
                check_relpath "$member" || { log "ERROR: bad member '$member'"; return 1; }
                src="$xdir/$member"
                if [ ! -f "$src" ]; then
                    # fallback: unique file with same basename (archive layout variance)
                    src="$(find "$xdir" -type f -name "$(basename "$member")" 2>/dev/null | head -n 2)"
                    if [ "$(printf '%s\n' "$src" | grep -c .)" != "1" ]; then
                        log "ERROR: member '$member' not found in package"
                        return 1
                    fi
                fi
                cp -f "$src" "$stage/$dest" || return 1
                ;;
        esac
        [ -s "$stage/$dest" ] || { log "ERROR: extracted '$dest' is empty"; return 1; }
    done
    unset IFS
    rm -rf "$xdir"
    return 0
}

# ---- decide what needs downloading -------------------------------------
NEED=()
i=0
while [ "$i" -lt "${#ITEM_URL[@]}" ]; do
    ok=1
    [ -f "$STAMP_DIR/${ITEM_SHA[$i]}" ] || ok=0
    if [ "$ok" = 1 ]; then
        for dest in $(item_dests "$i"); do
            [ -s "$PLUGIN_DIR/$dest" ] || ok=0
        done
    fi
    if [ "$ok" = 1 ]; then
        log "already present, skip: $(basename "${ITEM_URL[$i]}")"
    else
        NEED+=("$i")
    fi
    i=$((i+1))
done
[ "${#NEED[@]}" -gt 0 ] || { log "all binaries already present"; exit 0; }

# ---- download + stage everything (no dest touched yet) ------------------
TMP="$(mktemp -d "$PLUGIN_DIR/.fetch.XXXXXX" 2>/dev/null)" || die "cannot create staging dir in $PLUGIN_DIR"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/stage"
for i in "${NEED[@]}"; do
    url="${ITEM_URL[$i]}"; sha="${ITEM_SHA[$i]}"; base="$(basename "$url")"
    pkg="$TMP/pkg-$i"
    got=0
    if [ -n "$MIRROR_BASE" ]; then
        if try_source "${MIRROR_BASE%/}/$sha/$base" "$sha" "$pkg" 120 "LAN mirror"; then
            got=1
        else
            log "mirror unavailable/mismatch, falling back to upstream (domestic direct download may be slow)"
        fi
    fi
    if [ "$got" = 0 ]; then
        try_source "$url" "$sha" "$pkg" 900 "upstream" || \
            die "download failed for $base - install aborted, nothing changed. Check network/mirror and reinstall."
    fi
    extract_item "$i" "$pkg" "$TMP/stage" || \
        die "extract failed for $base - install aborted, nothing changed."
    rm -f "$pkg"
done

# ---- commit: move staged files into place, then stamp -------------------
for i in "${NEED[@]}"; do
    for dest in $(item_dests "$i"); do
        mkdir -p "$PLUGIN_DIR/$(dirname "$dest")"
        mv -f "$TMP/stage/$dest" "$PLUGIN_DIR/$dest.fetch-new" || die "cannot stage $dest into place"
        mv -f "$PLUGIN_DIR/$dest.fetch-new" "$PLUGIN_DIR/$dest" || die "cannot move $dest into place"
        case "$dest" in
            *.dat) chmod 644 "$PLUGIN_DIR/$dest" ;;
            *)     chmod 755 "$PLUGIN_DIR/$dest" ;;
        esac
        log "installed $dest"
    done
    mkdir -p "$STAMP_DIR"
    printf '%s\n%s\n' "${ITEM_URL[$i]}" "$(date '+%F %T' 2>/dev/null)" > "$STAMP_DIR/${ITEM_SHA[$i]}"
done
log "done: ${#NEED[@]} package(s) downloaded and verified"
exit 0
