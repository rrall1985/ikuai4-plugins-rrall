#!/bin/bash
# Local simulation test for shared/fetch-binary.sh (no router, no upstream):
# serves small fixture packages from a localhost HTTP server acting as both
# the LAN mirror cache and the "upstream" URL, and checks:
#   1. mirror hit            2. mirror 404 -> upstream fallback
#   3. mirror sha mismatch -> upstream fallback
#   4. sha mismatch everywhere -> non-zero exit, rollback (no dest/stamp/
#      staging left, pre-existing old binary preserved)
#   5. stamp skip on re-run  6. tar.gz + gzip + raw kinds in one manifest
# Usage: bash tests/fetch-binary-test.sh
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
FETCH="$REPO/shared/fetch-binary.sh"
WORK="$(mktemp -d)"
PASS=0; FAIL=0
cleanup() { [ -n "${SRV_PID:-}" ] && kill "$SRV_PID" 2>/dev/null; rm -rf "$WORK"; }
trap cleanup EXIT

ok()   { PASS=$((PASS+1)); echo "ok   - $1"; }
bad()  { FAIL=$((FAIL+1)); echo "FAIL - $1"; }
check(){ if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# ---- fixtures ------------------------------------------------------------
mkdir -p "$WORK/src/pkg/sub" "$WORK/www/mirror" "$WORK/www/upstream"
printf 'fake-core-binary-v1\n' > "$WORK/src/pkg/sub/core"
printf 'fake-geo-data\n'       > "$WORK/src/pkg/geo.dat"
tar -czf "$WORK/www/upstream/core.tar.gz" -C "$WORK/src" pkg/sub/core
gzip -c "$WORK/src/pkg/sub/core" > "$WORK/www/upstream/core.gz"
cp "$WORK/src/pkg/geo.dat" "$WORK/www/upstream/geo.dat"
SHA_TAR="$(sha256sum "$WORK/www/upstream/core.tar.gz" | awk '{print $1}')"
SHA_GZ="$(sha256sum "$WORK/www/upstream/core.gz" | awk '{print $1}')"
SHA_GEO="$(sha256sum "$WORK/www/upstream/geo.dat" | awk '{print $1}')"
# mirror cache layout: mirror/<sha256>/<basename>
mkdir -p "$WORK/www/mirror/$SHA_TAR" "$WORK/www/mirror/$SHA_GZ" "$WORK/www/mirror/$SHA_GEO"
cp "$WORK/www/upstream/core.tar.gz" "$WORK/www/mirror/$SHA_TAR/"
cp "$WORK/www/upstream/core.gz"     "$WORK/www/mirror/$SHA_GZ/"
cp "$WORK/www/upstream/geo.dat"     "$WORK/www/mirror/$SHA_GEO/"

python3 - "$WORK/www" "$WORK/port" <<'PY' &
import http.server, os, sys
os.chdir(sys.argv[1])
srv = http.server.HTTPServer(("127.0.0.1", 0), http.server.SimpleHTTPRequestHandler)
open(sys.argv[2], "w").write(str(srv.server_address[1]))
srv.serve_forever()
PY
SRV_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$WORK/port" ] && break; sleep 0.3; done
PORT="$(cat "$WORK/port")"
BASE="http://127.0.0.1:$PORT"
echo "fixture server: $BASE (workdir $WORK)"

manifest() { # $1=file $2=upstream-base
    cat > "$1" <<EOF
fetch_one '$2/core.tar.gz' '$SHA_TAR' 'tar.gz' 'pkg/sub/core=bin/core'
fetch_one '$2/core.gz' '$SHA_GZ' 'gzip' '=bin/core2'
fetch_one '$2/geo.dat' '$SHA_GEO' 'raw' '=bin/geo.dat'
EOF
}
run_fetch() { # $1=plugin_dir $2=manifest $3=mirror_base
    IKUAI_PLUGIN_MIRROR="$3" LOG_DIR="$1/log" bash "$FETCH" "$1" "$2" >"$1.out" 2>&1
    echo $?
}

# ---- 1. mirror hit, upstream unreachable ---------------------------------
P="$WORK/p1"; mkdir -p "$P"; manifest "$WORK/m1.sh" "http://127.0.0.1:1/upstream"
rc="$(run_fetch "$P" "$WORK/m1.sh" "$BASE/mirror")"
check "1 mirror hit exit 0"            "[ '$rc' = 0 ]"
check "1 tar.gz member installed"      "grep -q fake-core-binary-v1 '$P/bin/core'"
check "1 gzip installed"               "grep -q fake-core-binary-v1 '$P/bin/core2'"
check "1 raw installed"                "grep -q fake-geo-data '$P/bin/geo.dat'"
check "1 binaries executable"          "[ -x '$P/bin/core' ] && [ -x '$P/bin/core2' ]"
check "1 stamps written"               "[ -f '$P/.downloaded/$SHA_TAR' ] && [ -f '$P/.downloaded/$SHA_GEO' ]"
check "1 no staging left"              "[ -z \"\$(ls -d '$P'/.fetch.* 2>/dev/null)\" ]"

# ---- 5. stamp skip: re-run with no reachable source ----------------------
rc="$(run_fetch "$P" "$WORK/m1.sh" "http://127.0.0.1:1/mirror")"
check "5 stamp skip exit 0 offline"    "[ '$rc' = 0 ]"
check "5 stamp skip logged"            "grep -q 'already present' '$P.out'"

# ---- 2. mirror 404 -> upstream fallback ----------------------------------
P="$WORK/p2"; mkdir -p "$P"; manifest "$WORK/m2.sh" "$BASE/upstream"
rc="$(run_fetch "$P" "$WORK/m2.sh" "$BASE/no-such-mirror")"
check "2 mirror 404 fallback exit 0"   "[ '$rc' = 0 ]"
check "2 fallback installed"           "grep -q fake-core-binary-v1 '$P/bin/core'"
check "2 fallback logged"              "grep -q 'falling back to upstream' '$P.out'"

# ---- 3. mirror sha mismatch -> upstream fallback -------------------------
printf 'corrupted' > "$WORK/www/mirror/$SHA_TAR/core.tar.gz"
P="$WORK/p3"; mkdir -p "$P"
rc="$(run_fetch "$P" "$WORK/m2.sh" "$BASE/mirror")"
check "3 mirror sha mismatch fallback" "[ '$rc' = 0 ] && grep -q fake-core-binary-v1 '$P/bin/core'"
check "3 mismatch logged"              "grep -q 'sha256 mismatch (LAN mirror)' '$P.out'"
cp "$WORK/www/upstream/core.tar.gz" "$WORK/www/mirror/$SHA_TAR/"  # restore

# ---- 4. sha mismatch everywhere -> rollback ------------------------------
# manifest pins a sha that neither source matches; old binary must survive
P="$WORK/p4"; mkdir -p "$P/bin"; printf 'OLD-BINARY\n' > "$P/bin/core"
BAD_SHA="$(printf 'x%.0s' $(seq 64))"
cat > "$WORK/m4.sh" <<EOF
fetch_one '$BASE/upstream/core.tar.gz' '$BAD_SHA' 'tar.gz' 'pkg/sub/core=bin/core'
fetch_one '$BASE/upstream/geo.dat' '$SHA_GEO' 'raw' '=bin/geo.dat'
EOF
rc="$(run_fetch "$P" "$WORK/m4.sh" "$BASE/mirror")"
check "4 sha mismatch exit non-zero"   "[ '$rc' != 0 ]"
check "4 old binary preserved"         "grep -q OLD-BINARY '$P/bin/core'"
check "4 no partial second file"       "[ ! -e '$P/bin/geo.dat' ]"
check "4 no stamps"                    "[ ! -d '$P/.downloaded' ] || [ -z \"\$(ls -A '$P/.downloaded' 2>/dev/null)\" ]"
check "4 no staging left"              "[ -z \"\$(ls -d '$P'/.fetch.* 2>/dev/null)\" ]"
check "4 error reported"               "grep -q 'ERROR' '$P.out'"

# ---- 4b. download failure everywhere -> rollback, fresh install ----------
P="$WORK/p5"; mkdir -p "$P"
manifest "$WORK/m5.sh" "http://127.0.0.1:1/upstream"
rc="$(run_fetch "$P" "$WORK/m5.sh" "http://127.0.0.1:1/mirror")"
check "4b unreachable exit non-zero"   "[ '$rc' != 0 ]"
check "4b no dest files"               "[ ! -e '$P/bin/core' ] && [ ! -e '$P/bin/geo.dat' ]"
check "4b no staging left"             "[ -z \"\$(ls -d '$P'/.fetch.* 2>/dev/null)\" ]"

echo "----------------------------------------"
echo "pass=$PASS fail=$FAIL"
[ "$FAIL" = 0 ]
