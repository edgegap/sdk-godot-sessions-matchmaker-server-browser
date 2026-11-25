# Changelog

## 0.1.2 (2026-11-25)

- `EdgegapDeploymentEnvironment` no longer warns about the private beacon variables (`ARBITRIUM_BEACON_ENABLED`, `ARBITRIUM_HOST_BEACON_*`) on deployments without private beacons, where Edgegap doesn't set them. They're required only when `ARBITRIUM_BEACON_ENABLED` is `true`. New `missing_variables()` and `BEACON_VARIABLES`.

## 0.1.1 (2026-11-25)

- Matchmaking: `EdgegapGroupAgent.save_group` now saves whether the player owns the group (`is_owner`), and `resume_matchmaking` restores it. Before, a group owner resumed after a restart was treated as a member, so `stop_matchmaking` couldn't delete the group and reported "abandon failed (match found)".

## 0.1.0 (2026-11-24)

First release.

- Matchmaking: `EdgegapGroupAgent` (groups, parties, ready checks, resume after restart), `EdgegapServerAgent` (backfill optional, disabled by default), `EdgegapMatchEnvironment` and `EdgegapMatchmakingApi`, following the JavaScript SDK 1.1.0.
- Server Browser: `EdgegapServerBrowserClient`, `EdgegapServerBrowserServer`, filter and sort builders and `EdgegapServerBrowserApi`, following the Unity SDK 3.7.0.
- Beacon latency over ICMP (system `ping`), with UDP echo and TCP connect as configurable alternatives, on a background thread. Unanswered beacons are left out.
- Examples in `addons/edgegap_sdk/examples`, installed with the SDK: finding a match, picking a hub (region picker), playing with friends, resuming after a restart, custom ticket attributes, connecting over ENet, netfox or WebSockets, game servers with match variables or the Server Agent (optional backfill), and Server Browser client, filter and sort, and server.
- `EdgegapDeploymentEnvironment` with `self_stop()`, and `EdgegapConnection` for ENet, TCP and WebSocket addresses.
- HTTP retries with jittered backoff on network errors, `429` and `5xx`, honouring `Retry-After`.
- `plugin.cfg`, listing the SDK under Project Settings > Plugins.
- `EdgegapSdk.VERSION`, and a warning when a newer version is on GitHub, checked once per editor run (`EdgegapSdk.check_for_updates`).
