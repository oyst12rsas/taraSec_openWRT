# TaraSec OpenWrt Hotspot

Turn an existing OpenWrt router into a TaraSec hotspot without replacing the owner's normal LAN/Wi-Fi.

The router is intentionally thin. openNDS controls captive access while the central TaraSec WRT service at `https://tarasec.org/wrt` owns access rules, available payment methods, payment confirmation, expiry and accounting.

General information for hotspot owners and organisations is published separately at `https://tarasec.org/hotspot`.

## What the installer does

- creates an isolated `tarasec` network and bridge
- adds a separate open `TaraSec` SSID without removing existing SSIDs
- enables DHCP for hotspot clients
- blocks hotspot-to-LAN access and forwards authenticated clients to WAN
- installs and configures openNDS
- configures remote HTTPS FAS at `tarasec.org/wrt`
- creates a persistent random TaraSec hotspot ID and FAS secret
- attempts to register the hotspot with the central WRT access service
- exposes the hotspot payment/QR URL through `tarasec-hotspot-info`

A poster QR should point to:

```text
https://tarasec.org/wrt?h=<hotspot_id>
```

The query parameter identifies the hotspot. The captive-browser flow uses the same `/wrt` endpoint and openNDS adds its secure FAS session data automatically.

## Install

Copy or download `install.sh` onto an OpenWrt router and run:

```sh
sh install.sh
```

Useful overrides:

```sh
TARASEC_RADIO=radio1 \
TARASEC_SSID='TaraSec' \
sh install.sh
```

The normal path is non-interactive. It selects an enabled radio automatically, keeps existing Wi-Fi networks intact, chooses a private subnet that does not conflict with existing interfaces, and creates an isolated hotspot network.

## Show hotspot / QR information

After installation:

```sh
tarasec-hotspot-info
```

Example:

```text
TaraSec hotspot: ts-a1b2c3d4e5f60708
Portal:          https://tarasec.org/wrt
QR/payment URL:  https://tarasec.org/wrt?h=ts-a1b2c3d4e5f60708
```

The QR itself can be generated centrally for posters, receipts or the hotspot-owner app. Keeping QR rendering off the router saves flash and RAM on small OpenWrt devices.

## Payment architecture

The OpenWrt router does **not** contain M-Pesa, GCash, card or other payment-provider logic. The WRT portal asks the central TaraSec service which payment methods are available for that hotspot/location and displays those methods to the user.

When payment succeeds, the central service updates the TaraSec access record and completes the openNDS FAS authorization. This means adding or changing payment providers does not require reflashing deployed routers.

See [`HOTSPOT_API.md`](HOTSPOT_API.md) for the server contract.

## Security

openNDS is configured for remote FAS over HTTPS using security level 4 and a per-hotspot secret. The secret is stored in `/etc/config/tarasec_hotspot` with mode 0600 and must be known by the central FAS before that hotspot can authorize paid clients.

Do not fall back to openNDS FAS security level 0 for production.

## Safety principles

- do not replace the existing LAN
- do not alter WAN addressing
- do not flush firewall rules
- do not disable existing SSIDs
- TaraSec clients may reach WAN but not the owner's LAN by default
- rerunning the installer preserves the same hotspot ID and FAS secret
- registration failure never damages the owner's existing network
- paid authorization remains closed until the central TaraSec service recognizes the hotspot
