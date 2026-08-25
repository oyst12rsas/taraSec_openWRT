# TaraSec OpenWrt Hotspot

Turn an existing OpenWrt router into a TaraSec hotspot without replacing the owner's normal LAN/Wi-Fi.

The installer uses OpenWrt-native configuration:

- UCI `network` for an isolated `tarasec` interface
- UCI `dhcp`/dnsmasq for client addressing
- UCI `firewall`/firewall4 for an isolated TaraSec zone and WAN forwarding
- UCI `wireless` for an additional `TaraSec` SSID
- openNDS for captive-portal handling
- Taransvar ID for global node registration/heartbeat when the identity client is installed

## Install

Copy or download `install.sh` onto the OpenWrt router and run:

```sh
sh install.sh
```

The normal path is non-interactive. It selects an enabled radio automatically, keeps existing Wi-Fi networks intact, chooses a private subnet that does not conflict with existing interfaces, and creates an isolated hotspot network.

Optional overrides:

```sh
TARASEC_RADIO=radio1 TARASEC_SSID='TaraSec' sh install.sh
```

## Safety principles

- do not replace the existing LAN
- do not alter WAN addressing
- do not flush firewall rules
- do not disable existing SSIDs
- TaraSec clients may reach WAN but not the owner's LAN by default
- rerunning the installer updates TaraSec-owned UCI sections rather than duplicating them
- registration failure never prevents local hotspot operation
