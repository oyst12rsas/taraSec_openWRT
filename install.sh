#!/bin/sh
set -eu

# TaraSec OpenWrt hotspot installer
VERSION="0.1.0"
SSID="${TARASEC_SSID:-TaraSec}"
RADIO="${TARASEC_RADIO:-}"
NETWORK_NAME="tarasec"
FIREWALL_ZONE="tarasec"
IPADDR="${TARASEC_IPADDR:-192.168.50.1}"
NETMASK="255.255.255.0"
DHCP_START="50"
DHCP_LIMIT="151"
LEASETIME="12h"

log() { echo "[TaraSec] $*"; }
warn() { echo "[TaraSec WARNING] $*" >&2; }
die() { echo "[TaraSec ERROR] $*" >&2; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

require_openwrt() {
    [ -r /etc/openwrt_release ] || die "This installer must run on OpenWrt."
    have uci || die "uci is required."
    have ubus || die "ubus is required."
}

install_packages() {
    log "Installing required packages if missing..."
    opkg update >/dev/null
    for pkg in opennds; do
        opkg list-installed "$pkg" 2>/dev/null | grep -q "^$pkg " || opkg install "$pkg"
    done
}

network_prefix_conflicts() {
    prefix="$1"
    ubus call network.interface dump 2>/dev/null | grep -q "\"address\": \"$prefix\."
}

choose_subnet() {
    if [ -n "${TARASEC_IPADDR:-}" ]; then
        return
    fi
    for ip in 192.168.50.1 192.168.60.1 192.168.70.1 192.168.80.1 10.42.0.1 10.43.0.1; do
        prefix="${ip%.*}"
        if ! network_prefix_conflicts "$prefix"; then
            IPADDR="$ip"
            return
        fi
    done
    die "Could not find a free TaraSec /24 subnet. Set TARASEC_IPADDR explicitly."
}

choose_radio() {
    if [ -n "$RADIO" ]; then
        uci -q get "wireless.$RADIO" >/dev/null || die "Requested radio '$RADIO' does not exist."
        return
    fi

    # Prefer the first enabled wifi-device. We add a virtual AP and do not replace
    # existing SSIDs on that radio.
    for section in $(uci show wireless 2>/dev/null | sed -n "s/^wireless\.\([^.=]*\)=wifi-device$/\1/p"); do
        disabled="$(uci -q get wireless."$section".disabled || echo 0)"
        [ "$disabled" = "1" ] && continue
        RADIO="$section"
        break
    done

    [ -n "$RADIO" ] || die "No enabled OpenWrt Wi-Fi radio found."
}

configure_network() {
    log "Configuring isolated TaraSec network on $IPADDR/24..."
    uci -q delete network.$NETWORK_NAME || true
    uci set network.$NETWORK_NAME='interface'
    uci set network.$NETWORK_NAME.proto='static'
    uci set network.$NETWORK_NAME.ipaddr="$IPADDR"
    uci set network.$NETWORK_NAME.netmask="$NETMASK"
    uci set network.$NETWORK_NAME.device='br-tarasec'

    uci -q delete network.tarasec_dev || true
    uci set network.tarasec_dev='device'
    uci set network.tarasec_dev.name='br-tarasec'
    uci set network.tarasec_dev.type='bridge'

    uci commit network
}

configure_dhcp() {
    log "Configuring TaraSec DHCP..."
    uci -q delete dhcp.$NETWORK_NAME || true
    uci set dhcp.$NETWORK_NAME='dhcp'
    uci set dhcp.$NETWORK_NAME.interface="$NETWORK_NAME"
    uci set dhcp.$NETWORK_NAME.start="$DHCP_START"
    uci set dhcp.$NETWORK_NAME.limit="$DHCP_LIMIT"
    uci set dhcp.$NETWORK_NAME.leasetime="$LEASETIME"
    uci set dhcp.$NETWORK_NAME.ignore='0'
    uci commit dhcp
}

configure_firewall() {
    log "Configuring isolated firewall zone..."
    uci -q delete firewall.$FIREWALL_ZONE || true
    uci set firewall.$FIREWALL_ZONE='zone'
    uci set firewall.$FIREWALL_ZONE.name="$FIREWALL_ZONE"
    uci add_list firewall.$FIREWALL_ZONE.network="$NETWORK_NAME"
    uci set firewall.$FIREWALL_ZONE.input='REJECT'
    uci set firewall.$FIREWALL_ZONE.output='ACCEPT'
    uci set firewall.$FIREWALL_ZONE.forward='REJECT'

    uci -q delete firewall.tarasec_wan || true
    uci set firewall.tarasec_wan='forwarding'
    uci set firewall.tarasec_wan.src="$FIREWALL_ZONE"
    uci set firewall.tarasec_wan.dest='wan'

    uci -q delete firewall.tarasec_dns || true
    uci set firewall.tarasec_dns='rule'
    uci set firewall.tarasec_dns.name='TaraSec-Allow-DNS'
    uci set firewall.tarasec_dns.src="$FIREWALL_ZONE"
    uci set firewall.tarasec_dns.dest_port='53'
    uci set firewall.tarasec_dns.proto='tcp udp'
    uci set firewall.tarasec_dns.target='ACCEPT'

    uci -q delete firewall.tarasec_dhcp || true
    uci set firewall.tarasec_dhcp='rule'
    uci set firewall.tarasec_dhcp.name='TaraSec-Allow-DHCP'
    uci set firewall.tarasec_dhcp.src="$FIREWALL_ZONE"
    uci set firewall.tarasec_dhcp.dest_port='67-68'
    uci set firewall.tarasec_dhcp.proto='udp'
    uci set firewall.tarasec_dhcp.target='ACCEPT'

    uci commit firewall
}

configure_wifi() {
    log "Adding TaraSec SSID to $RADIO without changing existing SSIDs..."
    uci -q delete wireless.tarasec || true
    uci set wireless.tarasec='wifi-iface'
    uci set wireless.tarasec.device="$RADIO"
    uci set wireless.tarasec.mode='ap'
    uci set wireless.tarasec.network="$NETWORK_NAME"
    uci set wireless.tarasec.ssid="$SSID"
    uci set wireless.tarasec.encryption='none'
    uci set wireless.tarasec.isolate='1'
    uci commit wireless
}

configure_opennds() {
    log "Configuring openNDS captive portal..."
    if uci -q get opennds.@opennds[0] >/dev/null 2>&1; then
        uci set opennds.@opennds[0].gatewayinterface='br-tarasec'
        uci set opennds.@opennds[0].gatewayname='TaraSec'
        uci set opennds.@opennds[0].enabled='1'
        uci commit opennds
    else
        warn "openNDS package is installed but UCI configuration was not found."
    fi
}

restart_services() {
    log "Applying OpenWrt configuration..."
    /etc/init.d/network reload
    /etc/init.d/dnsmasq restart
    /etc/init.d/firewall restart
    wifi reload
    /etc/init.d/opennds enable || true
    /etc/init.d/opennds restart || true
}

register_identity() {
    if have taransvar-id; then
        log "Registering TaraSec identity..."
        taransvar-id init || warn "Identity initialization failed; hotspot remains operational."
        taransvar-id register --platform openwrt --software-version "$VERSION" --capabilities hotspot,opennds,firewall4 || warn "Registry unavailable; registration will be retried later."
    else
        warn "Taransvar ID client is not installed yet; hotspot is locally operational and can register later."
    fi
}

summary() {
    echo
    echo "TaraSec OpenWrt hotspot configured"
    echo "  SSID:      $SSID"
    echo "  Radio:     $RADIO"
    echo "  Interface: br-tarasec"
    echo "  Gateway:   $IPADDR"
    echo "  Security:  open / captive portal"
    echo "  LAN access from hotspot: blocked"
    echo "  WAN access: allowed through OpenWrt firewall"
    echo
}

main() {
    require_openwrt
    install_packages
    choose_subnet
    choose_radio
    configure_network
    configure_dhcp
    configure_firewall
    configure_wifi
    configure_opennds
    restart_services
    register_identity
    summary
}

main "$@"
