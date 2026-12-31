#!/bin/sh
PLUGIN_NAME="ikuaimcp"
[ -f /etc/mnt/plugins/configs/config.sh ] && . /etc/mnt/plugins/configs/config.sh
[ -x "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh" ] && "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh" stop </dev/null >/dev/null 2>&1
rm -rf "/usr/ikuai/www/plugins/$PLUGIN_NAME"
rm -f "/usr/ikuai/function/plugin_$PLUGIN_NAME" "/usr/ikuai/script/plugin_$PLUGIN_NAME.sh"
rm -rf "$EXT_PLUGIN_CONFIG_DIR/$PLUGIN_NAME" "$EXT_PLUGIN_LOG_DIR/$PLUGIN_NAME"
rm -f "$EXT_PLUGIN_IPK_DIR/$PLUGIN_NAME.ipk"
rm -rf "$EXT_PLUGIN_INSTALL_DIR/$PLUGIN_NAME"
exit 0
