# Changelog

## 0.1.0 (unreleased)

First release.

- Matchmaking: `EdgegapGroupAgent` (groups, parties, ready checks, resume after restart), `EdgegapBackfillAgent`, `EdgegapMatchEnvironment` and `EdgegapMatchmakingApi`, following the JavaScript SDK 1.1.0.
- Server Browser: `EdgegapServerBrowserClient`, `EdgegapServerBrowserServer`, filter and sort builders and `EdgegapServerBrowserApi`, following the Unity SDK 3.7.0.
- Beacon latency over UDP echo with TCP fallback, on a background thread. Unanswered beacons are left out.
- `EdgegapDeploymentEnvironment` with `self_stop()`, and `EdgegapConnection` for ENet, TCP and WebSocket addresses.
- HTTP retries with jittered backoff on network errors, `429` and `5xx`, honouring `Retry-After`.
- `EdgegapSdk.VERSION`, and a warning when a newer version is on GitHub, checked once per editor run (`EdgegapSdk.check_for_updates`).
