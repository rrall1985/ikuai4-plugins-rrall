#!/bin/bash
PLUGIN_NAME="ttyd"
. /etc/mnt/plugins/configs/config.sh 2>/dev/null
[ -x /usr/ikuai/script/plugin_ttyd.sh ] && /usr/ikuai/script/plugin_ttyd.sh stop </dev/null >/dev/null 2>&1
rm -rf "/usr/ikuai/www/plugins/$PLUGIN_NAME"
rm -f /usr/ikuai/function/plugin_ttyd /usr/ikuai/script/plugin_ttyd.sh
rm -rf "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME" "$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
rm -f "$EXT_PLUGIN_IPK_DIR/$PLUGIN_NAME.ipk"
rm -rf "$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
exit 0
