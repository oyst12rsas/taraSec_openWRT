# TaraSec WRT hotspot server contract

This document describes the central service expected by the OpenWrt installer. The captive-access/payment entry point is:

```text
https://tarasec.org/wrt
```

General public information about running a TaraSec hotspot lives separately at:

```text
https://tarasec.org/hotspot
```

The OpenWrt router remains an enforcement edge. Pricing, access records and payment-provider integrations live centrally.

## 1. Hotspot registration

The installer attempts:

```text
POST https://tarasec.org/wrt/api/register
```

Form fields:

| Field | Meaning |
| --- | --- |
| `hotspot_id` | Random persistent public identifier generated on the router |
| `fas_key` | Per-hotspot openNDS FAS secret; store secret-side only |
| `version` | TaraSec OpenWrt installer/runtime version |
| `portal` | Portal URL used by this router |

The endpoint should associate the hotspot with its owner before enabling settlements. Initial registration may create a hotspot that the owner claims later.

## 2. Public QR / payment entry

Owner posters and TaraSec UI should create a QR containing:

```text
https://tarasec.org/wrt?h=<hotspot_id>
```

The page should validate the hotspot, load products/prices, determine available payment methods, create a server-side payment attempt, verify the provider callback/status, update the central `access` record, and authorize an openNDS captive session when present.

Never grant access merely because the browser returns from a payment provider.

## 3. openNDS FAS entry

openNDS redirects unauthenticated clients to the same `/wrt` path using FAS security level 4. The server extracts the hotspot ID from gateway name `TaraSec-<hotspot_id>` and looks up the corresponding FAS key.

If central `access` already grants the client access, the FAS may authorize immediately. Otherwise it displays the purchase/payment UI.

For FAS level 4, authorization follows the openNDS authentication protocol using the received `hid` and the pre-shared FAS key.

## 4. Access state

The central database is authoritative. A logical record needs hotspot ID, client identity, product/tariff, status, validity period, payment/provider reference, amount/currency and audit timestamps.

Do not store payment-card credentials on the router or in the access table.

## 5. Payment providers

Payment methods are server-side adapters. Examples can include M-Pesa, GCash and card processors; the OpenWrt package does not hard-code them. Provider callbacks must be verified before access becomes active.

## 6. Router failure model

- Existing owner LAN/Wi-Fi continues working if TaraSec is unavailable.
- Unauthenticated hotspot clients do not receive paid Internet access when central access cannot be verified.
- A central outage must not expose the FAS key in a browser response.
- Re-running the installer preserves hotspot ID and FAS key unless explicitly reset or rotated.
