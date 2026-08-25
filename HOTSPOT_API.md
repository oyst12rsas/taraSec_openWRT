# TaraSec Hotspot server contract

This document describes the central service expected by the OpenWrt installer. The public entry point is:

```text
https://tarasec.org/hotspot
```

The OpenWrt router remains an enforcement edge. Pricing, access records and payment-provider integrations live centrally.

## 1. Hotspot registration

The installer attempts:

```text
POST https://tarasec.org/hotspot/api/register
```

Form fields:

| Field | Meaning |
| --- | --- |
| `hotspot_id` | Random persistent public identifier generated on the router |
| `fas_key` | Per-hotspot openNDS FAS secret; store encrypted/secret-side only |
| `version` | TaraSec OpenWrt installer/runtime version |
| `portal` | Portal URL used by this router |

The endpoint should authenticate/associate the hotspot with its owner before enabling settlements. Initial registration may create a pending hotspot that the owner claims later.

A successful request may return any 2xx status. Non-2xx or network failure leaves `registered=0` on the router.

## 2. Public QR / payment entry

Owner posters and TaraSec UI should create a QR containing:

```text
https://tarasec.org/hotspot?h=<hotspot_id>
```

The page should:

1. validate the hotspot ID;
2. load that hotspot's active access products/prices;
3. determine which payment methods are available for the hotspot/customer context;
4. present those methods;
5. create a server-side payment attempt;
6. wait for a trusted provider callback or verified provider status;
7. update the central `access` record;
8. if an openNDS captive session is present, authorize that session.

Never grant access merely because the browser returns from a payment provider.

## 3. openNDS FAS entry

openNDS redirects unauthenticated clients to the same `/hotspot` path using FAS security level 4. The request contains openNDS FAS data such as the hotspot gateway name, client identity/session values and `hid` in the encoded FAS payload.

The server extracts the hotspot ID from gateway name `TaraSec-<hotspot_id>` and looks up the corresponding FAS key.

If central `access` already grants the client access, the FAS may authorize immediately. Otherwise it displays the purchase/payment UI.

For FAS level 4, successful authorization must follow the openNDS level-4 authentication protocol and derive the returned token from `hid` plus the pre-shared FAS key. Implement this from the openNDS FAS specification rather than inventing a router-specific bypass.

## 4. Suggested access state

The central database should be authoritative. A minimal logical record needs:

- hotspot ID
- client identity used for access matching
- product/tariff ID
- status (`pending`, `active`, `expired`, `blocked`, `refunded`)
- valid-from and valid-until
- payment attempt/provider reference
- amount/currency
- timestamps / audit fields

Do not store payment card credentials on the router or in the access table.

## 5. Payment providers

Payment methods are server-side plugins/adapters. Examples can include M-Pesa, GCash and card/payment processors, but the OpenWrt package never hard-codes them.

The portal should ask the central payment layer for currently enabled methods for the hotspot and render only those. Provider webhooks/callbacks must be signature-verified before access is activated.

## 6. Router failure model

- Existing owner LAN/Wi-Fi must continue working if TaraSec is unavailable.
- Unauthenticated hotspot clients must not receive paid Internet access when the central service cannot verify access.
- A central outage must not expose the FAS key in a browser response.
- Re-running the installer must preserve the hotspot ID and FAS key unless an explicit reset/rotation operation is added later.
