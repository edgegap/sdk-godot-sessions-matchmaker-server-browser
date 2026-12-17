# Edgegap SDK for Godot

[![CI](https://github.com/edgegap/sdk-godot-sessions-matchmaker-server-browser/actions/workflows/ci.yml/badge.svg)](https://github.com/edgegap/sdk-godot-sessions-matchmaker-server-browser/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

GDScript SDK for [Edgegap Matchmaking](https://docs.edgegap.com/learn/matchmaking/matchmaker-in-depth) and the [Server Browser](https://docs.edgegap.com/learn/server-browser). Use it in Godot game clients to find matches, browse servers and connect, and in Godot game servers to read deployment and match data, check joining players, optionally fill empty seats with backfills, and stay listed in the Server Browser.

- Pure GDScript, no GDExtension and no dependencies. Works in every export, including Web.
- Retries with jittered backoff on network failures, `429` and `5xx` responses, and honours `Retry-After`.
- Typed events for every state change, so handlers branch on `event.code` instead of parsing messages.
- Signals, callbacks, or `await agent.next_assignment()`, whichever fits your game loop.
- Request and response payloads are the API's JSON as Dictionaries, with snake_case keys unchanged.
- Real beacon latency on native exports: ICMP, with UDP and TCP as configurable alternatives, on a background thread.
- Server Browser client and server agents, with heartbeats, reservation confirmations and batched seat updates.

It follows the design of the [JavaScript SDK](https://github.com/edgegap/sdk-js-sessions-matchmaker-server-browser) (state, events, one cancellation model, retries) and adds what browsers can't do and the [Unity SDK](https://github.com/edgegap/edgegap-unity-matchmaking-sdk) does: [Server Browser](#server-browser) support and [beacon pings](#latency).

## Contents

- [Set up with the API](#set-up-with-the-api)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Matchmaking](#matchmaking)
- [Game servers](#game-servers)
- [Server Browser](#server-browser)
- [Events](#events)
- [Coming from the JavaScript or Unity SDK](#coming-from-the-javascript-or-unity-sdk)
- [Updating](#updating)
- [Contributing](#contributing)
- [License](#license)

## Set up with the API

Create and start the Matchmaker and the Server Browser the examples talk to with [Edgegap API v3](https://docs.edgegap.com/), then paste the printed URL and token into the example's `matchmaker_url` / `matchmaker_token` (or the Server Browser equivalents). Get an API token from the Edgegap dashboard (**Account > API tokens**) and keep it in your environment, never in the project.

```powershell
$env:EDGEGAP_API_TOKEN = "token <your API token>"
./scripts/edgegap-setup.ps1 -Name my-game -App my-game-server -AppVersion 20261217-0900
```

```bash
export EDGEGAP_API_TOKEN="token <your API token>"   # needs curl and jq
./scripts/edgegap-setup.sh --name my-game --app my-game-server --app-version 20261217-0900
```

The script creates a free Matchmaker (`scripts/configs/matchmaker.json`: profile `casual`, two players, beacon latency rule, 30 s ticket expiration, expansion at 20 s) and a free Server Browser (`scripts/configs/server-browser.json`: indices `policy_name` and `name`), reuses them when the name already exists, starts them, and prints the URLs and tokens. Use `--only matchmaker` / `--only server-browser` for one of them, and `--delete` to stop and remove both. Free instances stop after 3 hours: run the script again to start them. Edit the JSON files to change profiles, rules or indices, then delete and re-run (or `PATCH` the instance).

Which token goes where:

| Product | Printed fields | Use as |
|---|---|---|
| Matchmaker | `token` | `EdgegapGroupAgent` token in game clients; `MATCHMAKER_SERVER_TOKEN` on the game server |
| Server Browser | `client_token`, `server_token` | `EdgegapServerBrowserClient` token (`client_token`); `SB_SERVER_TOKEN` on the game server (`server_token`) |

The same calls with `curl` (`$EDGEGAP_API_TOKEN` as above, `jq` for parsing):

```bash
API=https://api.edgegap.com/v3/managed-services
AUTH="Authorization: $EDGEGAP_API_TOKEN"

# 1. create (free tier: "tier": "free", "location": null; current service_version values: GET $API/<product>/templates)
curl -X POST "$API/matchmaking/instances" -H "$AUTH" -H "Content-Type: application/json" -d '{
  "name": "my-game", "description": "Godot SDK examples", "tier": "free", "location": null,
  "service_version": "3.3.3", "config": '"$(cat scripts/configs/matchmaker.json)"' }'
curl -X POST "$API/server-browser/instances" -H "$AUTH" -H "Content-Type: application/json" -d '{
  "name": "my-game", "description": "Godot SDK examples", "tier": "free", "location": null,
  "service_version": "1.3.1", "config": '"$(cat scripts/configs/server-browser.json)"' }'

# 2. start, then read URL + token(s)
curl -X POST "$API/matchmaking/instances/$ID/start" -H "$AUTH"
curl "$API/matchmaking/instances/$ID/access" -H "$AUTH"
```

Replace `__EDGEGAP_APP__` and `__EDGEGAP_APP_VERSION__` in `matchmaker.json` with your Edgegap application and version first (the script does it from `--app` / `--app-version`). Prefer the dashboard? Create the same two services under **Matchmaking** and **Server Browser** and copy their URL and token from the service page.

## Requirements

- **Godot:** 4.3 or later. Tested on 4.7.2.
- **Edgegap:** a [Matchmaker](https://docs.edgegap.com/learn/matchmaking/matchmaker-in-depth) or [Server Browser](https://docs.edgegap.com/learn/server-browser) with its URL and tokens ([create them with the API](#set-up-with-the-api)).
- **Web exports:** an app version whose game port uses `WS` with TLS upgrade enabled, and the page origin in the Matchmaker's `allowed_cors_origins`.

## Installation

This repository is the addon: install it as `addons/edgegap_sdk` in your project. There is nothing to enable: every class is registered with a global `class_name` prefixed with `Edgegap`. The addon is also listed under **Project Settings > Plugins**, where enabling it is optional.

**With git**, from your project's root folder:

```sh
git clone https://github.com/edgegap/sdk-godot-sessions-matchmaker-server-browser.git addons/edgegap_sdk
```

`main` is always the latest release. Add `--branch v<version>` to install a specific release, or use `git submodule add` with the same URL and path if your project is a git repository. The `tests` folder comes along but Godot ignores it (it holds a `.gdignore`), and it's left out of release zips.

**Without git**, download the zip from the [latest release](https://github.com/edgegap/sdk-godot-sessions-matchmaker-server-browser/releases) and extract it into your project's root folder: it contains `addons/edgegap_sdk`.

Examples come with the addon in [`addons/edgegap_sdk/examples`](examples). They declare no `class_name`, so they add no global classes: attach them to nodes in your scenes, copy them into your project, or delete the folder.

The [Edgegap build tool plugin](https://github.com/edgegap/buildtool-godot-plugin) installs into `addons/edgegap`. The SDK uses its own folder, so both can be installed side by side.

If your server export uses an explicit resource allowlist, add `res://addons/edgegap_sdk/*`.

## Quick start

A game client that finds a match and connects to its server:

```gdscript
var agent := EdgegapGroupAgent.new("https://<your-matchmaker>.edgegap.net", "<matchmaker client token>")
add_child(agent)
agent.initialize()

var beacons := await agent.beacons()
var latencies := await agent.measure_beacons_round_trip_time(beacons.value.beacons)

agent.create_group({"profile": "casual", "attributes": {"beacons": latencies}, "is_ready": true}, true)
var result := await agent.next_assignment()
if result.ok:
    var address := EdgegapConnection.get_address(result.value, "gameport")
    var peer := ENetMultiplayerPeer.new()
    peer.create_client(address.ip, address.port)
    multiplayer.multiplayer_peer = peer
```

`profile` and `attributes` must match a profile in your Matchmaker configuration. `gameport` is the port name from your app version. Complete scripts are in [addons/edgegap_sdk/examples](examples), installed with the SDK.

## Matchmaking

### Agents are nodes

Agents extend `Node`: add them to the tree, then call `initialize()` once. Their timers and HTTP requests are child nodes, so freeing an agent cancels everything it was doing. `initialize()` returns `false` and logs an error when the URL or token is missing.

Calls that can fail return an `EdgegapResult` instead of throwing: `ok`, `value`, `error`, `status` (HTTP status, `0` for network errors), `cancelled`, and `event` when an observable event ended the call.

### Finding a match

`EdgegapGroupAgent` creates a group, polls it until the Matchmaker assigns a server, and exposes its state through two observables:

- `agent.monitor` holds the Matchmaker health.
- `agent.group` holds the current group: `group_id`, `member_id`, `ticket_id`, `status` (`SEARCHING`, `TEAM_FOUND`, `MATCH_FOUND`, `HOST_ASSIGNED` or `CANCELLED`), and the `assignment` once a server is ready.

| Method | Description |
| --- | --- |
| `initialize(on_monitor_update?, on_group_update?)` | Checks the configuration, subscribes the callbacks and requests the Matchmaker status. |
| `create_group(request, abandon?)` | Creates a group with this player as its owner, then polls it. |
| `join_group(request, group_id, abandon?)` | Joins an existing group, then polls it. |
| `set_ready(is_ready)` | Marks this player ready. The group searches once every member is ready. |
| `next_assignment()` | Awaitable. Returns the server assignment once the group reaches `HOST_ASSIGNED`. |
| `resume_matchmaking(group, abandon?)` | Resumes polling a group saved earlier. |
| `stop_matchmaking(on_completed?)` | Leaves the group, or deletes it if this player owns it. A group that already found a match can't be left. |
| `beacons()` | Awaitable. Lists Edgegap ping beacons. |
| `measure_beacons_round_trip_time(beacons, requests?)` | Awaitable. Latency per beacon city, ready to send as the `beacons` attribute. |
| `save_group(path?)`, `load_group(path?)` | Save the group to `user://` and load it back, to resume after a restart. |
| `dispose()` | Cancels timers and requests and removes subscribers. Called when the agent leaves the tree. |

Pass `abandon = true` to replace a group the agent already tracks. Without it the call fails with a `conflict` error. After `HOST_ASSIGNED` or `CANCELLED`, polling stops and the group is cleared with a `removed` event after `remove_group_seconds`.

Each call to `create_group`, `join_group`, `resume_matchmaking` or `stop_matchmaking` starts a new matchmaking session and cancels everything still pending from the previous one: polling, requests in flight and the delayed group removal.

`next_assignment()` fails when the group is cancelled or matchmaking fails (`result.event` holds the event), when matchmaking is stopped or restarted (`result.cancelled`), or when none is in progress. It returns after the agent has finished handling the change, so code after `await` can start a new search right away.

#### Playing with friends

```gdscript
# owner
owner_agent.group.subscribe(func(group, _type, _message, event):
    if event.code == "created":
        share_with_friends(group.current.group_id)
)
owner_agent.create_group({"profile": "casual", "attributes": attributes, "is_ready": false}, true)

# each friend, once they have the group ID
friend_agent.join_group({"profile": "casual", "attributes": attributes, "is_ready": false}, group_id, true)

# everyone, when ready
agent.set_ready(true)
```

#### Surviving a restart

```gdscript
agent.initialize(Callable(), func(_group, _type, _message, _event): agent.save_group())

var saved := EdgegapGroupAgent.load_group()
if not saved.is_empty():
    agent.resume_matchmaking(saved)
```

#### Latency

`measure_beacons_round_trip_time` pings each beacon like the Unity and Unreal SDKs do, over ICMP by default: it's the most reliable on mobile networks. Beacons that don't answer are measured with the next protocol: a UDP echo to the beacon's `udp_port`, then TCP connect time on `tcp_port`. It runs on a background thread and keeps the lowest latency of the beacons in each city.

- Godot has no ICMP socket, so ICMP runs the system `ping` command on Windows, macOS, Linux and Android. iOS, where Godot can't run commands, starts with UDP.
- Beacons that never answer are **left out** instead of reported as `0`, which the Matchmaker would read as a perfect ping.
- **Web exports** can't ping, so the result is empty and one warning is logged. Keep Web clients on profiles without a `latencies` rule; they're still placed by IP.
- Choose the protocols and their order with `agent.ping = EdgegapPing.new(timeout_seconds, [EdgegapPing.Protocol.UDP, EdgegapPing.Protocol.TCP])`, or extend `EdgegapPing` and override `measure(host, beacons, requests)` to measure another way.

Reload the beacon list before each matchmaking round: beacons are added and removed in real time.

#### Connecting to the game server

| Helper | Use for |
| --- | --- |
| `EdgegapConnection.get_address(deployment, port_name)` | `{host, ip, port, protocol, link}` for `ENetMultiplayerPeer` or `StreamPeerTCP` |
| `EdgegapConnection.get_url(deployment, port_name, tls?)` | `wss://` URL for `WebSocketMultiplayerPeer`; `ws://` with `tls = false` for local development |

The Matchmaker reports a WS port as `Websocket` whether TLS upgrade is on or not, so `get_url` assumes it is. Browsers block `ws://` from `https://` pages. Game servers can still be starting at `HOST_ASSIGNED`: retry the connection a few times before giving up.

#### Options

| Property | Default | Description |
| --- | --- | --- |
| `request_timeout_seconds` | `3` | Timeout for each request |
| `polling_backoff_seconds` | `1` | Delay between polls, randomized by ±20% |
| `max_consecutive_polling_errors` | `10` | Polling errors in a row before matchmaking stops |
| `remove_group_seconds` | `30` | Delay before a finished group is cleared |
| `log_group_updates` | `true` | Log group changes |
| `log_polling_updates` | `false` | Log every poll |
| `ping` | `EdgegapPing.new()` | Latency measurement |

Set them before `initialize()`.

## Game servers

### Deployment and match data

```gdscript
var deployment := EdgegapDeploymentEnvironment.from_env()
var match_env := EdgegapMatchEnvironment.from_env()
```

`deployment` holds `request_id`, `fqdn`, `public_ip`, `location`, `port_mapping`, `self_stop_url`, `self_stop_token` and the host resources. `match_env` holds `match_profile`, `match_id`, `tickets` (by ticket ID), `groups`, `teams`, `equality` and `intersection`.

Parsing never fails, so the same build runs locally: missing variables are listed in one warning, and malformed values fall back to empty values or `0`. `deployment.is_deployment()` tells whether you're on Edgegap. Both accept a Dictionary of variables instead of the process environment, for tests.

`EdgegapDeploymentEnvironment` and `EdgegapConnection` only need `addons/edgegap_sdk/core` and `edgegap_sdk.gd`: delete the `matchmaking` and `server_browser` folders to use them without Matchmaking or the Server Browser.

To stop the deployment once the match is over:

```gdscript
await deployment.self_stop(self)
```

### Server Agent and backfill

`EdgegapServerAgent` tracks the players matched to a game server and, optionally, keeps it full by creating backfills for empty seats. Players matched into a backfill join this server instead of starting a new one. **Backfill is disabled until you call `add_backfills()`.**

```gdscript
var server := EdgegapServerAgent.new(
    OS.get_environment("MATCHMAKER_URL"), OS.get_environment("MATCHMAKER_SERVER_TOKEN"),
    match_env.match_profile, {"assignment": deployment.to_deployment_dto()}, 4)
add_child(server)
server.initialize(match_env.tickets)
server.add_backfills()  # optional
```

| Method | Description |
| --- | --- |
| `initialize(tickets, on_monitor_update?, on_backfill_update?)` | Registers the players already matched to this server. |
| `add_backfills()` | Enables backfill (`backfill_enabled`) and creates backfills until assigned players plus open backfills reach `target_team_size`. |
| `player_connected(ticket_id)` | Marks a player as connected. Returns their ticket, or `{}` if it isn't assigned to this server: reject that connection. |
| `abandon_player(ticket_id)` | Frees a player's seat, for example on disconnect. Creates a backfill for it while backfill is enabled. |
| `next_assigned_ticket()` | Awaitable. Returns the next ticket matched into a backfill. |
| `abandon_backfill(id, on_completed?)` | Deletes one backfill. |
| `abandon_all_backfills(on_completed?)` | Awaitable. Disables backfill and deletes every backfill, including ones still being created. |

Players that don't call `player_connected` within `connection_grace_period_seconds` (60) are abandoned. Clients send `group.current.ticket_id` when they connect. `assignments` and `connected_at` are replaced on every change, never modified in place.

**Delete every backfill before the server stops** (`await server.abandon_all_backfills()`), or players are sent to a dead server until it expires.

## Server Browser

### Browsing from game clients

```gdscript
const F := preload("res://addons/edgegap_sdk/server_browser/filter.gd")  # EdgegapServerBrowserFilter
const S := preload("res://addons/edgegap_sdk/server_browser/sort.gd")    # EdgegapServerBrowserSort

var browser := EdgegapServerBrowserClient.new("https://<your-server-browser>.edgegap.net", "<client token>")
add_child(browser)
browser.initialize()

await browser.list_instances(
    F.compile([F.where("metadata.mode", F.EQ, "ffa"), F.where("total_joinable_seats", F.GE, 2)]),
    S.compile([S.rank("metadata.location.city", ["Montreal", "Toronto"]), S.desc("total_joinable_seats")]),
)
for instance in browser.instances.current["items"]:
    print(instance.metadata.name)
```

| Method | Description |
| --- | --- |
| `list_instances(filter?, order?, limit?, cursor?)` | Replaces the cached list with the first page. |
| `get_next_page()` | Appends the next page. Fails with `last_page_reached` on the last one. |
| `refresh_list()` | Clears the cache and lists again with the last filter, order and limit. |
| `reserve_seats(request_id, slot_name, user_ids)` | Reserves seats in a slot the player picked. |
| `reserve_seats_auto(policy_name, user_ids)` | Lets the service pick the best slot. `value.server` is where to connect. |
| `get_instance_details(request_id)` | Refreshes one instance in the cache, or prepends it. |

`EdgegapServerBrowserFilter` builds `$filter` expressions: `where(field, operator, value)` with `EQ`, `NE`, `LT`, `LE`, `GT`, `GE` and `CONTAINS` (strings), `is_in(field, values)`, `any_of(filters)`, `all_of(filters)`, joined with `compile(filters)`. Strings are quoted with `'` doubled. `EdgegapServerBrowserSort` builds the order: `asc`, `desc`, `rank(field, values)`, joined with `compile(sorts)`.

### Staying listed from game servers

```gdscript
var server := EdgegapServerBrowserServer.new(OS.get_environment("SB_BASE_URL"), OS.get_environment("SB_SERVER_TOKEN"))
add_child(server)
server.initialize(func(_monitor, _type, _message, event):
    if event.code == "healthy" and server.instance.current == null:
        server.discover_instance(EdgegapServerBrowserServer.instance_from_deployment(
            deployment, {"policy_name": "on-demand", "name": deployment.request_id},
            [{"name": "main", "available_seats": 10}]))
)

server.confirm_reservation(player_id)   # a player connected with a reservation
server.update_slot("main", 1)           # a player left: free a seat
await server.delete_instance()          # before stopping the deployment
```

| Method | Description |
| --- | --- |
| `discover_instance(instance)` | Registers the instance and starts heartbeats. |
| `confirm_reservation(user_id)` | Queues a confirmation. Confirmed seats are taken from their slot automatically. |
| `update_slot(slot_name, seats_delta, metadata?)` | Queues a seat change: positive frees seats, negative takes them. |
| `update_instance(metadata)` | Queues an instance metadata update. |
| `delete_instance()` | Awaitable. Unregisters the instance and stops heartbeats. |

Queued updates are sent with the next heartbeat (`UpdateMode.HEARTBEAT`, default) or right away (`UpdateMode.GREEDY`). Seat changes are merged per slot, so a burst of players costs one request, and failed updates are queued again. Metadata updates are partial: keys that are missing or `null` keep their stored value.

Heartbeats are sent every `heartbeat_interval_seconds × random(0.8, 1.0)`, so jitter never brings one closer to expiry. When the service forgets the instance (heartbeat `404`), it's registered again with the queued updates applied. After `heartbeat_max_consecutive_errors` failures the instance is deleted. `request_timeout_seconds` is clamped to the heartbeat interval.

### Tokens

Matchmaker and Server Browser **client** tokens are meant to ship in game clients. **Server** tokens must never be in a client build: read them from app version environment variables on the server.

### CORS

For Web exports, add every origin that serves your game to `allowed_cors_origins` in your Matchmaker configuration, including the scheme and port, for example `https://my-game.itch.zone` or `http://localhost:8060`.

### Logging

Agents log state changes with an `Edgegap` prefix. Turn group or backfill logs off with `log_group_updates = false` or `log_backfill_updates = false`, per-poll logs on with `log_polling_updates = true`, and every SDK log off with `EdgegapLogger.enabled = false`.

## Events

Every observable emits `changed(observable, type, message, event)`, and `subscribe(callable)` connects to it and returns a Callable that unsubscribes:

- `observable.current` and `observable.previous` hold the new and old state, and `observable.error` the last error message. State is always replaced, never modified in place, and Dictionaries and Arrays are read-only: call `duplicate(true)` for a copy you can change.
- `type` is an `EdgegapObservable.ActionType`: `LOG`, `UPDATE`, `WARN` or `ERROR`.
- `message` is for humans. Branch on `event.code`: messages may change between versions.
- `await agent.group.changed` waits for the next change and returns `[observable, type, message, event]`.

| Observable | Codes |
| --- | --- |
| `monitor` | `healthy`, `unhealthy`, `monitor_failed`, `beacons_failed`; Server Browser server: `timeout_clamped` |
| `EdgegapGroupAgent.group` | `created`, `joined`, `resumed`, `member_updated` (`is_ready`), `updated` (`status`), `abandoned`, `removed`, `conflict`, `not_found`, `create_failed`, `join_failed`, `update_failed`, `member_update_failed`, `abandon_failed` (`reason`), `restart_skipped`, `polling`, `polling_stopped`, `polling_failed` (`reason`) |
| `EdgegapServerAgent.backfills` | `created`, `assigned` (`backfill_id`, `ticket_id`), `removed`, `abandoned`, `capacity_reached`, `create_failed`, `remove_failed`, `abandon_failed`, `polling`, `polling_stopped`, `polling_failed` |
| `EdgegapServerBrowserClient.instances` | `list_retrieved`, `list_failed`, `next_page_retrieved`, `next_page_failed`, `last_page_reached`, `cache_cleared`, `reserved_instance`, `seats_reserved`, `reservation_failed` (`reason`), `details_retrieved`, `details_prepended`, `details_failed` |
| `EdgegapServerBrowserServer.instance` | `discovered`, `discovery_duplicate`, `discovery_failed`, `deleted`, `delete_failed`, `heartbeat_ok`, `heartbeat_failed`, `heartbeat_stopped`, `slot_update_enqueued`, `slot_updated`, `slot_update_failed` (`reason`), `instance_update_enqueued`, `instance_updated`, `instance_update_failed`, `throttled` |
| `EdgegapServerBrowserServer.confirmations` | `enqueued`, `duplicate`, `confirmed`, `confirm_failed` |

Failure events carry the HTTP error in `detail`.

## Coming from the JavaScript or Unity SDK

| JavaScript | Unity | Godot |
| --- | --- | --- |
| `matchmaking.GroupAgent` | `Matchmaking.GroupClient` | `EdgegapGroupAgent` |
| `matchmaking.ServerAgent` | `Matchmaking.ServerAgent` | `EdgegapServerAgent` |
| `MatchEnvironment`, `DeploymentEnvironment` | `MatchEnvironmentDTO`, `DeploymentEnvironmentDTO` | `EdgegapMatchEnvironment`, `EdgegapDeploymentEnvironment` |
| `getConnectionUrl` | — | `EdgegapConnection.get_url`, `get_address` |
| `Ping` (stub, reports 0) | `Ping` (ICMP) | `EdgegapPing` (ICMP, then UDP and TCP) |
| — | `ServerBrowser.ClientAgent`, `ServerAgent` | `EdgegapServerBrowserClient`, `EdgegapServerBrowserServer` |
| — | `FilterCompiler`, `SortCompiler` | `EdgegapServerBrowserFilter`, `EdgegapServerBrowserSort` |
| Promises, `for await` | Coroutines | `await`, signals |
| `AbortController` | — | `EdgegapCancelToken`, freeing the agent |

Behaviour differences:

- Unanswered beacons are left out of latencies instead of sent as `0`.
- Results arrive as `EdgegapResult` instead of thrown errors.
- Backfill is disabled until `add_backfills()`, and seats aren't refilled after `abandon_all_backfills()`.
- `abandon_all_backfills()` also deletes backfills whose creation is still in flight, and is awaitable.
- Server Browser metadata are Dictionaries: a missing or `null` key keeps its stored value, so numbers and booleans can be set back to `0` and `false`.
- Server Browser state is replaced on every change, like the JavaScript SDK, instead of modified in place.
- Deprecated client-side tickets (`/tickets`, `/group-tickets`) aren't included. Use groups.

## Updating

The SDK follows [semantic versioning](https://semver.org): minor and patch releases are backward compatible, and breaking changes only ship in a new major version. `EdgegapSdk.VERSION` holds the installed version, and release notes are in the [changelog](CHANGELOG.md).

When the first agent initializes, the SDK reads the version on this repository's `main` branch and logs a warning if a newer one is out. The check:

- runs only when the game runs from the Godot editor, never in exported games, so players never contact GitHub
- runs once per run, sends nothing but a plain GET for one public file, and stays silent when GitHub can't be reached
- can be turned off with `EdgegapSdk.check_for_updates = false` before initializing an agent

To update, run `git pull` in `addons/edgegap_sdk` (or `git submodule update --remote`), or replace the folder with the one from the [latest release](https://github.com/edgegap/sdk-godot-sessions-matchmaker-server-browser/releases).

## Contributing

Bug reports and pull requests are welcome on [GitHub](https://github.com/edgegap/sdk-godot-sessions-matchmaker-server-browser/issues). Planned work is in the [roadmap](ROADMAP.md).

Tests run headless against a mock HTTP server, with no Edgegap account needed. The repository root is the addon, so tests run in a separate project in `tests`. Set it up once: the setup script copies `tests/project.godot.template` to `tests/project.godot` and links the repository root into `tests/addons/edgegap_sdk` (a junction on Windows, no admin rights needed):

```sh
sh tests/setup.sh                # Windows: powershell -File tests\setup.ps1
godot --headless --path tests --import
godot --headless --path tests -s res://run_tests.gd
godot --headless --path tests -s res://run_tests.gd -- --suite=server_browser --verbose
```

Open `tests/project.godot` in Godot Editor to work on the SDK with its examples. The runner also fails when any script in the addon, examples included, doesn't compile. CI runs it on Godot 4.3 and 4.7.2.

Guidelines:

- Keep the addon free of dependencies and GDExtensions, so it runs in every export.
- Keep request and response payloads identical to the API's JSON.
- Prefix every `class_name` with `Edgegap`.
- Add a test for every behaviour change.

### Releasing

Maintainers release from `main`. Change `VERSION` in [`edgegap_sdk.gd`](edgegap_sdk.gd) only in the release commit, together with the changelog: every developer running the SDK from the editor compares their version with the one on `main`, so a bump that isn't released yet would point them at a release that doesn't exist.

1. Bump `VERSION`, the `version` in `plugin.cfg`, and add the release notes to `CHANGELOG.md` in one commit on `main`. A test checks that both versions match.
2. Tag it `v<VERSION>` and publish a GitHub release with the zip from `git archive --format=zip --prefix=addons/edgegap_sdk/ -o edgegap_sdk-v<VERSION>.zip v<VERSION>`. `.gitattributes` leaves tests and repository files out of it.

## License

[MIT](LICENSE) © Edgegap
