#!/bin/sh
# socat EXEC handler: one HTTP request per connection.
#   POST /mcp    JSON-RPC 2.0 MCP (initialize / ping / tools/list / tools/call)
#   GET  /status simple HTTP status JSON
# Auth (all endpoints): Authorization: Bearer <token> | X-API-Token: <token>
#                      | ?token=<token>   (token = OPT in config, required)
# Refresh framework paths on every request: env inherited from the socat
# listener may predate an update/migration, and a stale PLUGIN_DIR would
# keep serving the old handler/lib. Prefer the current install dir when
# it really contains ikuaimcp; fall back to inherited env (tests).
[ -f /etc/mnt/plugins/configs/config.sh ] && . /etc/mnt/plugins/configs/config.sh
if [ -n "$EXT_PLUGIN_INSTALL_DIR" ] && [ -f "$EXT_PLUGIN_INSTALL_DIR/ikuaimcp/script/lib.sh" ]; then
    PLUGIN_DIR="$EXT_PLUGIN_INSTALL_DIR/ikuaimcp"
fi
PLUGIN_DIR=${PLUGIN_DIR:-$EXT_PLUGIN_INSTALL_DIR/ikuaimcp}
if [ -n "$EXT_PLUGIN_CONFIG_DIR" ] && [ -d "$EXT_PLUGIN_CONFIG_DIR/ikuaimcp" ]; then
    CONFIG_DIR="$EXT_PLUGIN_CONFIG_DIR/ikuaimcp"
fi
CONFIG_DIR=${CONFIG_DIR:-$EXT_PLUGIN_CONFIG_DIR/ikuaimcp}
if [ -n "$EXT_PLUGIN_LOG_DIR" ] && [ -d "$EXT_PLUGIN_LOG_DIR/ikuaimcp" ]; then
    LOG_DIR="$EXT_PLUGIN_LOG_DIR/ikuaimcp"
fi
LOG_DIR=${LOG_DIR:-$EXT_PLUGIN_LOG_DIR/ikuaimcp}
[ -f "$CONFIG_DIR/config.sh" ] && . "$CONFIG_DIR/config.sh" 2>/dev/null
PORT=${PORT:-18088}; WRITE=${WRITE:-no}
. "$PLUGIN_DIR/script/lib.sh"

respond() { # STATUS CONTENT_TYPE BODY
    local len=$(printf %s "$3" | wc -c)
    printf 'HTTP/1.1 %s\r\nContent-Type: %s\r\nContent-Length: %s\r\nMcp-Session-Id: ikuaimcp-stateless\r\nConnection: close\r\n\r\n%s' \
        "$1" "$2" "$len" "$3"
}
respond_json() { respond "$1" "application/json" "$2"; }
rpc_result() { # ID RESULT_JSON
    respond_json "200 OK" "{\"jsonrpc\":\"2.0\",\"id\":$1,\"result\":$2}"
}
rpc_error() { # ID CODE MESSAGE
    respond_json "200 OK" "{\"jsonrpc\":\"2.0\",\"id\":$1,\"error\":{\"code\":$2,\"message\":$(jstr "$3")}}"
}

tools_list_json() {
    cat <<'JSON'
{"tools":[
{"name":"system_status","description":"Router system status: CPU usage/cores, load, memory, uptime, hostname, kernel (read-only)","inputSchema":{"type":"object","properties":{}},"annotations":{"readOnlyHint":true}},
{"name":"online_devices","description":"Online devices from ARP table, neighbour table and DHCP leases (read-only)","inputSchema":{"type":"object","properties":{}},"annotations":{"readOnlyHint":true}},
{"name":"log_tail","description":"Tail of system log, or of a plugin log when plugin is given (read-only)","inputSchema":{"type":"object","properties":{"lines":{"type":"integer","minimum":1,"maximum":500,"default":100},"plugin":{"type":"string","description":"plugin name, e.g. lucky; omit for system log"}}},"annotations":{"readOnlyHint":true}},
{"name":"wan_status","description":"WAN/LAN interface status: state, IPv4, MAC, rx/tx bytes, default gateway (read-only)","inputSchema":{"type":"object","properties":{}},"annotations":{"readOnlyHint":true}},
{"name":"plugin_list","description":"Installed iKuaiPatch plugins with version, running state and autostart flag (read-only)","inputSchema":{"type":"object","properties":{}},"annotations":{"readOnlyHint":true}},
{"name":"plugin_health","description":"Long-run health inspection of installed plugins: pidfile processes (+children), RSS/CPU ticks/fds/threads, process age, listening ports per pid, log size/age and error-like lines in tail, observed restart count (pid-set changes between polls, reset on reboot), anomalies (autostart_not_running/pidfile_dead/log_errors/high_rss/high_fds/log_huge/restarted_observed/young_pid). Args: plugin, log_lines, err_warn, rss_warn_mb (read-only)","inputSchema":{"type":"object","properties":{"plugin":{"type":"string","description":"plugin name; omit for all installed"},"log_lines":{"type":"integer","minimum":1,"maximum":500,"default":200},"err_warn":{"type":"integer","minimum":1,"default":3},"rss_warn_mb":{"type":"integer","minimum":16,"default":512}}},"annotations":{"readOnlyHint":true}},
{"name":"route_table","description":"IPv4/IPv6 routing tables (read-only)","inputSchema":{"type":"object","properties":{}},"annotations":{"readOnlyHint":true}},
{"name":"dhcp_leases","description":"DHCP leases from dnsmasq lease file: mac/ip/hostname/expiry (read-only)","inputSchema":{"type":"object","properties":{"limit":{"type":"integer","minimum":1,"maximum":500,"default":200}}},"annotations":{"readOnlyHint":true}},
{"name":"arp_table","description":"ARP table plus neighbour table, optionally filtered by device (read-only)","inputSchema":{"type":"object","properties":{"device":{"type":"string","description":"interface name, e.g. lan1; omit for all"}}},"annotations":{"readOnlyHint":true}},
{"name":"iface_traffic","description":"Per-interface traffic counters (bytes/packets/errors/dropped); sample_seconds 1-5 also measures bytes/sec rate (read-only)","inputSchema":{"type":"object","properties":{"device":{"type":"string","description":"interface name; omit for all"},"sample_seconds":{"type":"integer","minimum":0,"maximum":5,"default":0}}},"annotations":{"readOnlyHint":true}},
{"name":"dns_status","description":"DNS status: resolv.conf nameservers/search, port 53 listeners, DNS daemon processes, hosts entries (read-only)","inputSchema":{"type":"object","properties":{}},"annotations":{"readOnlyHint":true}},
{"name":"firewall_rules","description":"iptables/ip6tables rules of one table via -S (read-only, capped)","inputSchema":{"type":"object","properties":{"table":{"type":"string","enum":["filter","nat","mangle","raw"],"default":"filter"},"family":{"type":"string","enum":["v4","v6","both"],"default":"both"},"limit":{"type":"integer","minimum":1,"maximum":500,"default":200}}},"annotations":{"readOnlyHint":true}},
{"name":"dhcp_status","description":"DHCP service status: dnsmasq pid, UDP/67 listeners, dhcp-range/host/option config lines, lease total (read-only)","inputSchema":{"type":"object","properties":{}},"annotations":{"readOnlyHint":true}},
{"name":"stream_rules","description":"Policy routing / stream splitting (分流): ip rule v4/v6, routes in all tables, mangle MARK rules (read-only)","inputSchema":{"type":"object","properties":{"limit":{"type":"integer","minimum":1,"maximum":500,"default":100}}},"annotations":{"readOnlyHint":true}},
{"name":"qos_status","description":"QoS / traffic control (流控): tc qdisc list and classes on the default-route device (read-only)","inputSchema":{"type":"object","properties":{"limit":{"type":"integer","minimum":1,"maximum":500,"default":100}}},"annotations":{"readOnlyHint":true}},
{"name":"conntrack_status","description":"Connection tracking count/max and protocol mix from nf_conntrack (read-only)","inputSchema":{"type":"object","properties":{}},"annotations":{"readOnlyHint":true}},
{"name":"listening_ports","description":"Listening TCP/UDP ports via ss/netstat (read-only)","inputSchema":{"type":"object","properties":{"protocol":{"type":"string","enum":["tcp","udp","all"],"default":"all"},"limit":{"type":"integer","minimum":1,"maximum":500,"default":200}}},"annotations":{"readOnlyHint":true}},
{"name":"systool_get","description":"Control-panel system-tool settings effective values from systool.conf via iksystool get: fix_version, cloud/fwupdate toggles, plugin_autoupdate, web_whitelist, plugins_disabled, SSH enabled/block-WAN/banned IPs/running/listen, audit, auto_check_updates (read-only)","inputSchema":{"type":"object","properties":{}},"annotations":{"readOnlyHint":true}},
{"name":"plugin_start","description":"Start a plugin by name. Write operation: needs write switch ON in plugin page and confirm=true","inputSchema":{"type":"object","properties":{"name":{"type":"string"},"confirm":{"type":"boolean"}},"required":["name","confirm"]},"annotations":{"readOnlyHint":false,"destructiveHint":true}},
{"name":"plugin_restart","description":"Restart a plugin by name. Write operation: needs write switch ON in plugin page and confirm=true","inputSchema":{"type":"object","properties":{"name":{"type":"string"},"confirm":{"type":"boolean"}},"required":["name","confirm"]},"annotations":{"readOnlyHint":false,"destructiveHint":true}},
{"name":"plugin_stop","description":"Stop a plugin by name. Write operation: needs write switch ON in plugin page and confirm=true","inputSchema":{"type":"object","properties":{"name":{"type":"string"},"confirm":{"type":"boolean"}},"required":["name","confirm"]},"annotations":{"readOnlyHint":false,"destructiveHint":true}},
{"name":"plugin_call","description":"Call a plugin backend action (same functions its web page uses, e.g. wireguard show/add_peer/add_peer_pubkey/del_peer/selftest/set_config). Args: name, action, param (flat object, values [A-Za-z0-9._:/,=+-] only), confirm. Refuses ikuaimcp itself and lifecycle actions (use plugin_start/stop/restart). Write operation: needs write switch ON and confirm=true; audit logs name+action only","inputSchema":{"type":"object","properties":{"name":{"type":"string"},"action":{"type":"string"},"param":{"type":"object"},"confirm":{"type":"boolean"}},"required":["name","action","confirm"]},"annotations":{"readOnlyHint":false,"destructiveHint":true}},
{"name":"clear_arp_cache","description":"Flush neighbour/ARP cache of one interface (entries relearn automatically). Write operation: needs write switch ON and confirm=true","inputSchema":{"type":"object","properties":{"device":{"type":"string","description":"interface name, e.g. lan1"},"confirm":{"type":"boolean"}},"required":["device","confirm"]},"annotations":{"readOnlyHint":false,"destructiveHint":true}},
{"name":"plugin_install","description":"Install a plugin from a plugin source (default fnOS mirror http://192.168.2.3:18080): fetch plugins.json, download ipk, verify tar/metadata, backup+swap, run install.sh, restart if was running. Args: name (default ikuaimcp), source, version, build, dry_run. Write operation: needs write switch ON and confirm=true","inputSchema":{"type":"object","properties":{"name":{"type":"string"},"source":{"type":"string"},"version":{"type":"string"},"build":{"type":"string"},"dry_run":{"type":"boolean"},"confirm":{"type":"boolean"}},"required":["confirm"]},"annotations":{"readOnlyHint":false,"destructiveHint":true}},
{"name":"plugin_update","description":"Update an installed plugin to the source latest (or given version/build); ikuaimcp can update itself, new code serves next request and a detached restart follows. Args: name (default ikuaimcp), source, version, build, dry_run. Write operation: needs write switch ON and confirm=true","inputSchema":{"type":"object","properties":{"name":{"type":"string"},"source":{"type":"string"},"version":{"type":"string"},"build":{"type":"string"},"dry_run":{"type":"boolean"},"confirm":{"type":"boolean"}},"required":["confirm"]},"annotations":{"readOnlyHint":false,"destructiveHint":true}},
{"name":"plugin_uninstall","description":"Uninstall a plugin: stop it, run its uninstall.sh, remove install/config/log dirs (keep_config=true preserves config; dry_run only reports). Refuses ikuaimcp itself. Write operation: needs write switch ON and confirm=true","inputSchema":{"type":"object","properties":{"name":{"type":"string"},"keep_config":{"type":"boolean"},"dry_run":{"type":"boolean"},"confirm":{"type":"boolean"}},"required":["name","confirm"]},"annotations":{"readOnlyHint":false,"destructiveHint":true}},
{"name":"system_reboot","description":"Reboot router after 5s. Write operation: needs write switch ON and confirm=true","inputSchema":{"type":"object","properties":{"confirm":{"type":"boolean"}},"required":["confirm"]},"annotations":{"readOnlyHint":false,"destructiveHint":true}},
{"name":"firmware_upgrade","description":"Download firmware BIN from mirror (default http://192.168.2.3:18080/firmware/, fix from version.json), verify MD5, then run official upgrade (upgrade.sh autoupgrade -> sysupgrade) and reboot after 5s. Args: variant nocloud|cloudtoggle (required unless url), fix, mirror, url, md5, dry_run (download+verify only), reboot (default true). Write operation: needs write switch ON and confirm=true; router will reboot and disconnect","inputSchema":{"type":"object","properties":{"variant":{"type":"string","enum":["nocloud","cloudtoggle"]},"fix":{"type":"integer","minimum":1},"mirror":{"type":"string"},"url":{"type":"string"},"md5":{"type":"string"},"dry_run":{"type":"boolean"},"reboot":{"type":"boolean","default":true},"confirm":{"type":"boolean"}},"required":["confirm"]},"annotations":{"readOnlyHint":false,"destructiveHint":true}}
]}
JSON
}

call_tool() { # NAME ARGS_JSON -> prints tool JSON, rc!=0 means tool error
    case "$1" in
        system_status)    tool_system_status ;;
        online_devices)   tool_online_devices ;;
        log_tail)         tool_log_tail "$2" ;;
        wan_status)       tool_wan_status ;;
        plugin_list)      tool_plugin_list ;;
        plugin_health)    tool_plugin_health "$2" ;;
        route_table)      tool_route_table ;;
        dhcp_leases)      tool_dhcp_leases "$2" ;;
        arp_table)        tool_arp_table "$2" ;;
        iface_traffic)    tool_iface_traffic "$2" ;;
        dns_status)       tool_dns_status ;;
        firewall_rules)   tool_firewall_rules "$2" ;;
        dhcp_status)      tool_dhcp_status ;;
        stream_rules)     tool_stream_rules "$2" ;;
        qos_status)       tool_qos_status "$2" ;;
        conntrack_status) tool_conntrack_status ;;
        listening_ports)  tool_listening_ports "$2" ;;
        systool_get)      tool_systool_get ;;
        plugin_start)     tool_plugin_control start "$2" ;;
        plugin_restart)   tool_plugin_control restart "$2" ;;
        plugin_stop)      tool_plugin_control stop "$2" ;;
        plugin_call)      tool_plugin_call "$2" ;;
        clear_arp_cache)  tool_clear_arp_cache "$2" ;;
        plugin_install)   tool_plugin_install install "$2" ;;
        plugin_update)    tool_plugin_install update "$2" ;;
        plugin_uninstall) tool_plugin_uninstall "$2" ;;
        firmware_upgrade) tool_firmware_upgrade "$2" ;;
        system_reboot)    tool_system_reboot "$2" ;;
        *) printf '{"error":"unknown tool: %s"}' "$(jesc "$1")"; return 1 ;;
    esac
}

# ---- read request ----
IFS=' ' read -r METHOD REQPATH _VER || exit 0
REQPATH=$(printf %s "$REQPATH" | tr -d '\r')
CLEN=0; AUTH=""; XTOKEN=""
while IFS= read -r line; do
    line=$(printf %s "$line" | tr -d '\r')
    [ -z "$line" ] && break
    hname=$(printf %s "${line%%:*}" | tr 'A-Z' 'a-z')
    hval=$(printf %s "${line#*:}" | sed 's/^[[:space:]]*//')
    case "$hname" in
        content-length) CLEN=$hval ;;
        authorization)  AUTH=$hval ;;
        x-api-token)    XTOKEN=$hval ;;
    esac
done
case "$CLEN" in ''|*[!0-9]*) CLEN=0;; esac
if [ "$CLEN" -gt 65536 ]; then
    respond_json "413 Payload Too Large" '{"ok":false,"error":"request body too large"}'
    exit 0
fi
BODY=""
[ "$CLEN" -gt 0 ] && BODY=$(head -c "$CLEN")

ROUTE=${REQPATH%%\?*}; QUERY=${REQPATH#*\?}
[ "$QUERY" = "$REQPATH" ] && QUERY=""
QTOKEN=$(printf %s "$QUERY" | tr '&' '\n' | sed -n 's/^token=//p' | head -n1)
TOKEN=""
case "$AUTH" in [Bb]earer\ *) TOKEN=${AUTH#* };; esac
[ -n "$TOKEN" ] || TOKEN=$XTOKEN
[ -n "$TOKEN" ] || TOKEN=$QTOKEN

if [ -z "$OPT" ] || [ "$TOKEN" != "$OPT" ]; then
    respond_json "401 Unauthorized" '{"ok":false,"error":"unauthorized: valid token required (Authorization: Bearer <token>)"}'
    exit 0
fi

case "$METHOD $ROUTE" in
    "GET /"|"GET /status")
        respond_json "200 OK" "{\"ok\":true,\"service\":\"ikuaimcp\",\"version\":\"$IKUAIMCP_VERSION\",\"mcp_endpoint\":\"/mcp\",\"write_ops\":$(jbool "$WRITE"),\"system\":$(tool_system_status)}"
        ;;
    "GET /mcp")
        respond_json "405 Method Not Allowed" '{"ok":false,"error":"no SSE stream; POST JSON-RPC to /mcp, or GET /status"}'
        ;;
    "POST /"|"POST /mcp")
        case "$BODY" in
            '{'*) ;;
            *) rpc_error null -32700 "parse error: body must be a JSON-RPC object"; exit 0 ;;
        esac
        RPC_METHOD=$(jget_str "$BODY" method)
        ID=$(jget_id "$BODY")
        PARAMS=$(after_key "$BODY" params)
        case "$RPC_METHOD" in
            initialize)
                PVER=$(jget_str "$PARAMS" protocolVersion)
                [ -n "$PVER" ] || PVER="2024-11-05"
                rpc_result "$ID" "{\"protocolVersion\":$(jstr "$PVER"),\"capabilities\":{\"tools\":{}},\"serverInfo\":{\"name\":\"ikuaimcp\",\"version\":\"$IKUAIMCP_VERSION\"},\"instructions\":\"iKuai router MCP (LAN only). Read-only tools by default; write tools need the plugin write switch ON plus confirm=true.\"}"
                ;;
            notifications/*)
                respond "202 Accepted" "application/json" ""
                ;;
            ping)
                rpc_result "$ID" "{}"
                ;;
            tools/list)
                rpc_result "$ID" "$(tools_list_json)"
                ;;
            tools/call)
                TNAME=$(jget_str "$PARAMS" name)
                ARGS=$(after_key "$PARAMS" arguments)
                [ -n "$ARGS" ] || ARGS="{}"
                if [ -z "$TNAME" ]; then
                    rpc_error "$ID" -32602 "invalid params: params.name required"
                    exit 0
                fi
                OUT=$(call_tool "$TNAME" "$ARGS"); RC=$?
                [ -n "$OUT" ] || OUT='{"error":"empty tool result"}'
                ISERR=false; [ $RC -ne 0 ] && ISERR=true
                rpc_result "$ID" "{\"content\":[{\"type\":\"text\",\"text\":$(jstr "$OUT")}],\"structuredContent\":$OUT,\"isError\":$ISERR}"
                ;;
            "")
                rpc_error "$ID" -32600 "invalid request: method required"
                ;;
            *)
                rpc_error "$ID" -32601 "method not found: $RPC_METHOD"
                ;;
        esac
        ;;
    *)
        respond_json "404 Not Found" '{"ok":false,"error":"not found: use GET /status or POST /mcp"}'
        ;;
esac
exit 0
