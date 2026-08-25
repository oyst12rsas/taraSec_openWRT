#!/bin/sh
set -eu

# TaraSec OpenWrt hotspot installer
VERSION="0.2.0"
SSID="${TARASEC_SSID:-TaraSec}"
RADIO="${TARASEC_RADIO:-}"
NETWORK_NAME="tarasec"
FIREWALL_ZONE="tarasec"
IPADDR="${TARASEC_IPADDR:-192.168.50.1}"
NETMASK="255.255.255.0"
DHCP_START="50"
DHCP_LIMIT="151"
LEASETIME="12h"
PORTAL_FQDN="${TARASEC_PORTAL_FQDN:-tarasec.org}"
PORTAL_PATH="${TARASEC_PORTAL_PATH:-/hotspot}"
PORTAL_URL="https://${PORTAL_FQDN}${PORTAL_PATH}"
REGISTER_URL="${TARASEC_REGISTER_URL:-${PORTAL_URL}/api/register}"
FAS_SECURE_LEVEL="${TARASEC_FAS_SECURE_LEVEL:-4}"
HOTSPOT_ID=""
FAS_KEY=""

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
    for pkg in opennds ca-bundle; do
        opkg list-installed "$pkg" 2>/dev/null | grep -q "^$pkg " || opkg install "$pkg"
    done
}

random_hex() {
    bytes="$1"
    if have hexdump; then
        dd if=/dev/urandom bs="$bytes" count=1 2>/dev/null | hexdump -v -e '/1 "%02x"'
    elif have od; then
        dd if=/dev/urandom bs="$bytes" count=1 2>/dev/null | od -An -tx1 | tr -d ' \n'
    else
        die "Need hexdump or od to generate a hotspot secret."
    fi
}

load_or_create_identity() {
    if uci -q get tarasec_hotspot.main >/dev/null 2>&1; then
        HOTSPOT_ID="$(uci -q get tarasec_hotspot.main.hotspot_id || true)"
        FAS_KEY="$(uci -q get tarasec_hotspot.main.fas_key || true)"
    fi

    [ -n "$HOTSPOT_ID" ] || HOTSPOT_ID="ts-$(random_hex 8)"
    [ -n "$FAS_KEY" ] || FAS_KEY="$(random_hex 32)"

    uci -q delete tarasec_hotspot.main || true
    uci set tarasec_hotspot.main='hotspot'
    uci set tarasec_hotspot.main.hotspot_id="$HOTSPOT_ID"
    uci set tarasec_hotspot.main.portal_url="$PORTAL_URL"
    uci set tarasec_hotspot.main.payment_url="${PORTAL_URL}?h=${HOTSPOT_ID}"
    uci set tarasec_hotspot.main.register_url="$REGISTER_URL"
    uci set tarasec_hotspot.main.fas_key="$FAS_KEY"
    uci set tarasec_hotspot.main.software_version="$VERSION"
    uci commit tarasec_hotspot
    chmod 600 /etc/config/tarasec_hotspot 2>/dev/null || true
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
    log "Configuring openNDS to use ${PORTAL_URL} as remote FAS..."
    uci -q get opennds.@opennds[0] >/dev/null 2>&1 || die "openNDS UCI configuration was not found."

    uci set opennds.@opennds[0].gatewayinterface='br-tarasec'
    uci set opennds.@opennds[0].gatewayname="TaraSec-${HOTSPOT_ID}"
    uci set opennds.@opennds[0].enabled='1'
    uci set opennds.@opennds[0].fasport='443'
    uci set opennds.@opennds[0].fasremotefqdn="$PORTAL_FQDN"
    uci set opennds.@opennds[0].faspath="$PORTAL_PATH"
    uci set opennds.@opennds[0].fas_secure_enabled="$FAS_SECURE_LEVEL"
    uci set opennds.@opennds[0].faskey="$FAS_KEY"
    uci commit opennds
}

install_helper() {
    cat > /usr/bin/tarasec-hotspot-info <<'EOF'
#!/bin/sh
HOTSPOT_ID="$(uci -q get tarasec_hotspot.main.hotspot_id)"
PORTAL_URL="$(uci -q get tarasec_hotspot.main.portal_url)"
PAYMENT_URL="$(uci -q get tarasec_hotspot.main.payment_url)"
echo "TaraSec hotspot: $HOTSPOT_ID"
echo "Portal:          $PORTAL_URL"
echo "QR/payment URL:  $PAYMENT_URL"
echo
echo "Use the QR/payment URL for printed signs and owner posters."
EOF
    chmod 755 /usr/bin/tarasec-hotspot-info
}

http_post_registration() {
    body="hotspot_id=${HOTSPOT_ID}&fas_key=${FAS_KEY}&version=${VERSION}&portal=${PORTAL_URL}"
    if have uclient-fetch; then
        uclient-fetch -q -O - --post-data="$body" "$REGISTER_URL" >/dev/null 2>&1
    elif have wget; then
        wget -qO- --post-data="$body" "$REGISTER_URL" >/dev/null 2>&1
    elif have curl; then
        curl -fsS --data "$body" "$REGISTER_URL" >/dev/null 2>&1
    else
        return 1
    fi
}

register_hotspot() {
    log "Registering hotspot with TaraSec payment service..."
    if http_post_registration; then
        uci set tarasec_hotspot.main.registered='1'
        uci commit tarasec_hotspot
        log "Hotspot registration accepted."
    else
        uci set tarasec_hotspot.main.registered='0'
        uci commit tarasec_hotspot
        warn "Central registration is not available yet. Local hotspot configuration is complete, but paid authorization requires the TaraSec /hotspot service to accept this hotspot."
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
        taransvar-id register --platform openwrt --software-version "$VERSION" --capabilities hotspot,opennds,remote-fas,payments || warn "Registry unavailable; registration will be retried later."
    fi
}

summary() {
    PAYMENT_URL="${PORTAL_URL}?h=${HOTSPOT_ID}"
    echo
    echo "TaraSec OpenWrt hotspot configured"
    echo "  SSID:          $SSID"
    echo "  Radio:         $RADIO"
    echo "  Interface:     br-tarasec"
    echo "  Gateway:       $IPADDR"
    echo "  Hotspot ID:    $HOTSPOT_ID"
    echo "  Portal/FAS:    $PORTAL_URL"
    echo "  QR/payment:    $PAYMENT_URL"
    echo "  FAS security:  level $FAS_SECURE_LEVEL / HTTPS"
    echo "  LAN access:    blocked"
    echo
    echo "Run 'tarasec-hotspot-info' at any time to show the poster/QR URL."
    echo
}

main() {
    require_openwrt
    install_packages
    load_or_create_identity
    choose_subnet
    choose_radio
    configure_network
    configure_dhcp
    configure_firewall
    configure_wifi
    configure_opennds
    install_helper
    restart_services
    register_hotspot
    register_identity
    summary
}

main "$@"
