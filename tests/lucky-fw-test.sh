#!/bin/bash
# Lucky firewall jump watchdog unit test with stub iptables/ip6tables.
# Verifies: chain+jump pre-created, jump re-asserted after system drops
# it, fw_jump_ok reporting, jump withdrawn on remove (chain kept).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/state"
for t in iptables ip6tables; do
cat > "$TMP/bin/$t" <<'STUB'
#!/bin/bash
# state: $FW_STATE/<tool>.chain exists flag, <tool>.jump count
tool="$(basename "$0")"
chain_f="$FW_STATE/$tool.chain"
jump_f="$FW_STATE/$tool.jump"
case "$1" in
  -S) [ "$2" = "LUCKY" ] && { [ -f "$chain_f" ] && { echo "-N LUCKY"; exit 0; } || exit 1; }
      echo "-P INPUT ACCEPT"; exit 0;;
  -N) touch "$chain_f"; exit 0;;
  -C) [ "$(cat "$jump_f" 2>/dev/null || echo 0)" -gt 0 ] && exit 0 || exit 1;;
  -I) echo $(( $(cat "$jump_f" 2>/dev/null || echo 0) + 1 )) > "$jump_f"; exit 0;;
  -D) n=$(( $(cat "$jump_f" 2>/dev/null || echo 0) - 1 )); [ "$n" -lt 0 ] && n=0; echo "$n" > "$jump_f"; exit 0;;
esac
exit 0
STUB
chmod +x "$TMP/bin/$t"
done
export FW_STATE="$TMP/state"
export PATH="$TMP/bin:$PATH"

# source service.sh for its functions (top-level only sets vars)
EXT_PLUGIN_INSTALL_DIR="$TMP" EXT_PLUGIN_CONFIG_DIR="$TMP" EXT_PLUGIN_LOG_DIR="$TMP"
. "$ROOT/plugins/lucky/script/service.sh"
LOG_DIR="$TMP"; FW_PID_FILE="$TMP/fw.pid"; PID_FILE="$TMP/lucky.pid"

fail=0
chk() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }

fw_ensure
chk "v4 chain created" '[ -f "$FW_STATE/iptables.chain" ]'
chk "v6 chain created" '[ -f "$FW_STATE/ip6tables.chain" ]'
chk "v4 jump inserted" '[ "$(cat "$FW_STATE/iptables.jump")" = 1 ]'
chk "v6 jump inserted" '[ "$(cat "$FW_STATE/ip6tables.jump")" = 1 ]'
chk "fw_jump_ok" 'fw_jump_ok'

fw_ensure
chk "ensure idempotent (no dup jump)" '[ "$(cat "$FW_STATE/iptables.jump")" = 1 ]'

# simulate iKuai INPUT rebuild dropping the v4 jump
echo 0 > "$FW_STATE/iptables.jump"
chk "fw_jump_ok detects drop" '! fw_jump_ok'
fw_ensure
chk "jump re-asserted" '[ "$(cat "$FW_STATE/iptables.jump")" = 1 ] && fw_jump_ok'

fw_remove
chk "jump withdrawn v4" '[ "$(cat "$FW_STATE/iptables.jump")" = 0 ]'
chk "jump withdrawn v6" '[ "$(cat "$FW_STATE/ip6tables.jump")" = 0 ]'
chk "chain kept after remove" '[ -f "$FW_STATE/iptables.chain" ]'

# --- 1.1.5 shim: strip "[fastid: N] " prefix, preserve exit code ---
# real tool stub that mimics iKuai v4 -S output
mkdir -p "$TMP/realbin"
cat > "$TMP/realbin/iptables" <<'STUB'
#!/bin/bash
echo "[fastid: 0] -P INPUT ACCEPT"
echo "[fastid: 0] -A INPUT -j LUCKY"
echo "[fastid:12] -A LUCKY -p tcp -m tcp --dport 28081 -j ACCEPT"
echo "-N LUCKY"
[ "$1" = "-C" ] && exit 3
exit 0
STUB
chmod +x "$TMP/realbin/iptables"
CONFIG_DIR="$TMP"; SHIM_DIR="$TMP/shim"
PATH="$TMP/realbin:$PATH" fw_shim_install
chk "shim installed" '[ -x "$SHIM_DIR/iptables" ]'
out="$("$SHIM_DIR/iptables" -S INPUT)"
chk "fastid prefix stripped" 'echo "$out" | grep -qx -- "-A INPUT -j LUCKY"'
chk "fastid no-space variant stripped" 'echo "$out" | grep -qx -- "-A LUCKY -p tcp -m tcp --dport 28081 -j ACCEPT"'
chk "unprefixed line kept" 'echo "$out" | grep -qx -- "-N LUCKY"'
chk "no fastid left" '! echo "$out" | grep -q fastid'
"$SHIM_DIR/iptables" -C INPUT -j LUCKY >/dev/null; rc=$?
chk "exit code preserved" '[ "$rc" = 3 ]'

exit $fail
