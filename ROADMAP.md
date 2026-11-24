# Roadmap

Planned and considered work for the Edgegap SDK for Godot. Nothing here is a commitment or has a date.

## Before 1.0

- [ ] **Integration tests** against a real Matchmaker and Server Browser, skipped without credentials, like the JavaScript SDK's.
- [ ] **Verify `$orderby`.** The Server Browser OpenAPI spec 1.1.0 names the sort parameter `$orderby`, which this SDK sends. The Unity SDK 3.7.0 sends `$order`. Confirm against the live service.
- [ ] **Godot Asset Library** listing, and a release workflow that zips `addons/edgegap_sdk` on version tags.
- [ ] **Samples:** Find Match button, group-up lobby, region picker, backfill server, and Server Browser auto-assign and custom search scenes.

## Latency

- [ ] Use HTTP beacon pings on Web exports once beacons answer HTTP (see the JavaScript SDK roadmap), instead of leaving latencies out.
- [ ] Optional region picker helper: group beacons into regions and disable those above a threshold.

## Game servers

- [ ] **Graceful shutdown helper:** on SIGTERM or `NOTIFICATION_WM_CLOSE_REQUEST`, close backfills and Server Browser instances before quitting.
- [ ] **Ticket check helper** for `MultiplayerAPI` peers: map peer IDs to ticket IDs and kick unknown ones.

## API

- [ ] Connection retry helper for the first seconds after `HOST_ASSIGNED`, while the server starts.
- [ ] Typed DTO wrappers, if Dictionaries prove error-prone.
