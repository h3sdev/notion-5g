#!/bin/bash
# install.sh - installs or updates the outbound VPN (vpncli.sh + web page) on a running Notion 5G over SSH.
#
#   NOTION_PASS=... firmware-mods/vpncli/tools/install.sh       install / update
#   NOTION_PASS=... firmware-mods/vpncli/tools/install.sh --remove
#
# Profiles, credentials and the on/off switch are set in the web UI (Router > Advanced Settings > Outbound VPN)
# and stored in uci vpncli + /data/vpncli/profiles; an existing /system/etc/config/vpncli is never overwritten.
# Uses the firmware's /usr/sbin/openvpn (or the tunlite one in /data/tunvpn) and wg/wireguard-go (or bin/). See ../DESIGN.md.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
RSH="$REPO/scripts/rsh.sh"
. "$REPO/firmware-mods/lib/webui.sh"
D=/data/vpncli
CRON="* * * * * $D/vpncli.sh check"

if [ "${1:-}" = "--remove" ]; then
	"$RSH" "[ -x $D/vpncli.sh ] && sh $D/vpncli.sh stop; grep -vF '$D/vpncli.sh' /etc/crontabs/root > /tmp/cr.new; cat /tmp/cr.new > /etc/crontabs/root; rm -f /tmp/cr.new; /etc/init.d/cron restart
uci -q delete firewall.vpncli; uci commit firewall
rm -rf $D $WWW/vpncli.cgi $WWW/html/router/vpncli.html $WWW/js/panel/router/vpncli.js /system/etc/config/vpncli"
	webui_remove mVpnOut js/panel/router/vpncli.js mVpnOut lt_VPNC_
	echo removed
	exit 0
fi

R="$HERE/rootfs/system/etc"
"$RSH" "mkdir -p $D && chmod 700 $D"
webui_put "$HERE/device/vpncli.sh" $D/vpncli.sh 755
# WireGuard: firmware without wg / wireguard-go (before the OEM package) gets our builds in $D (bin/, see DESIGN.md)
for b in wg wireguard-go; do
	"$RSH" "[ -x /usr/sbin/$b ] || [ -x /usr/bin/$b ] || cmp -s /dev/stdin $D/$b" < "$HERE/bin/$b" ||
		"$RSH" "cat > $D/$b.tmp && chmod 755 $D/$b.tmp && mv $D/$b.tmp $D/$b" < "$HERE/bin/$b"
done
webui_put "$R/www/vpncli.cgi" $WWW/vpncli.cgi 755
webui_put "$R/www/html/router/vpncli.html" $WWW/html/router/vpncli.html 644
webui_put "$R/www/js/panel/router/vpncli.js" $WWW/js/panel/router/vpncli.js 644
"$RSH" "[ -f /system/etc/config/vpncli ] || cat > /system/etc/config/vpncli" < "$R/config/vpncli"
# below "Captive portal" (or "Management VPN"/"VPN" when the portal is not installed)
WEBUI_ANCHOR=mCaptivePortal webui_add mVpnOut objVpnOut js/panel/router/vpncli.js "$HERE/i18n" mVpnOut lt_VPNC_
# fw3 include: puts the kill switch back after every firewall reload (each 4G/5G change). Appended, so it runs
# after the ocgw include when the portal is already installed.
"$RSH" "uci -q get firewall.vpncli >/dev/null || { uci set firewall.vpncli=include; uci set firewall.vpncli.type=script
uci set firewall.vpncli.path=$D/vpncli.sh; uci set firewall.vpncli.reload=1; uci set firewall.vpncli.family=any; uci commit firewall; }
grep -qF '$D/vpncli.sh check' /etc/crontabs/root || echo '$CRON' >> /etc/crontabs/root; /etc/init.d/cron restart
sh $D/vpncli.sh restart; sleep 3; sh $D/vpncli.sh status"
