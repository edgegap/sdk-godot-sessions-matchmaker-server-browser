class_name EdgegapGroupAgent
extends Node
## Finds a match for a group of players: creates or joins a group, polls it until the Matchmaker
## assigns a server, and exposes its state through [member monitor] and [member group].
##
## Add the agent to the tree, then call [method initialize] once before anything else. Freeing
## the agent, or calling [method dispose], cancels its timers and requests.
## [codeblock]
## var agent := EdgegapGroupAgent.new(MATCHMAKER_URL, MATCHMAKER_TOKEN)
## add_child(agent)
## agent.initialize()
##
## var beacons := await agent.beacons()
## var latencies := await agent.measure_beacons_round_trip_time(beacons.value.beacons)
## agent.create_group({"profile": "casual", "attributes": {"beacons": latencies}, "is_ready": true}, true)
## var result := await agent.next_assignment()
## if result.ok:
##     var address := EdgegapConnection.get_address(result.value, "gameport")
## [/codeblock]
##
## Each call to [method create_group], [method join_group], [method resume_matchmaking] or
## [method stop_matchmaking] starts a new matchmaking session and cancels everything still pending
## from the previous one: polling, requests in flight and the delayed group removal.

const SERVICE := "MM"
const FINISHED_STATUSES := ["HOST_ASSIGNED", "CANCELLED"]

## Matchmaker URL, set in the constructor.
var base_url: String
## Matchmaker client token. Safe to ship in game clients.
var auth_token: String

var request_timeout_seconds := 3.0
## Delay between polls, randomized by ±20% so clients that start together spread out.
var polling_backoff_seconds := 1.0
## Polling errors in a row before matchmaking stops.
var max_consecutive_polling_errors := 10
## Delay before a finished group is cleared.
var remove_group_seconds := 30.0
var log_group_updates := true
var log_polling_updates := false
## Latency measurement used by [method measure_beacons_round_trip_time].
var ping: EdgegapPing = EdgegapPing.new()

## Matchmaker health: [code]{status, message, healthy_components, unhealthy_components}[/code].
var monitor := EdgegapObservable.new(null, EdgegapMatchmakingEvents.MONITOR)
## The current group, or null: [code]{group_id, member_id, ticket_id, status, is_ready, assignment,
## team_id}[/code]. [code]status[/code] is SEARCHING, TEAM_FOUND, MATCH_FOUND, HOST_ASSIGNED or CANCELLED.
var group := EdgegapObservable.new(null, EdgegapMatchmakingEvents.GROUP)

## [code]true[/code] when this player created the current group. Read-only.
var is_owner: bool:
	get:
		return _owner
	set(_value):
		push_error("Edgegap | EdgegapGroupAgent.is_owner is read-only.")

var api: EdgegapMatchmakingApi = null

var _owner := false
var _lifetime := EdgegapCancelToken.new()
var _session := EdgegapCancelToken.ended()


func _init(url := "", token := "") -> void:
	base_url = url
	auth_token = token
	name = "EdgegapGroupAgent"


func _exit_tree() -> void:
	dispose()


## Checks the configuration, subscribes the optional callbacks and requests the Matchmaker status.
## Subscribers receive [code](observable, type, message, event)[/code]. Returns false and logs an
## error when the URL or token is missing, or the agent isn't in the tree.
func initialize(on_monitor_update := Callable(), on_group_update := Callable()) -> bool:
	if base_url.strip_edges().is_empty():
		EdgegapLogger.error("MM | BaseUrl not declared.")
		return false
	if auth_token.strip_edges().is_empty():
		EdgegapLogger.error("MM | AuthToken not declared.")
		return false
	if not is_inside_tree():
		EdgegapLogger.error("MM | Add the agent to the scene tree before initialize().")
		return false

	api = EdgegapMatchmakingApi.new(self, auth_token, base_url, request_timeout_seconds)
	EdgegapSdk.check_for_updates_once(self)
	EdgegapLogger.subscribe_logger(monitor, SERVICE, "Monitor")
	if on_monitor_update.is_valid():
		monitor.subscribe(on_monitor_update)
	EdgegapLogger.subscribe_logger(group, SERVICE, "Group", log_group_updates)
	if on_group_update.is_valid():
		group.subscribe(on_group_update)
	status()
	return true


## Cancels timers and requests and removes subscribers. The agent can't be used afterwards.
func dispose() -> void:
	monitor.clear()
	group.clear()
	_lifetime.cancel()
	if api != null:
		api.dispose()


## Requests the Matchmaker health into [member monitor].
func status() -> void:
	var result := await api.get_monitor(_lifetime)
	if result.cancelled:
		return
	if result.ok:
		var healthy := str(result.value.get("status", "")).to_lower() == "healthy"
		monitor._update(result.value, {"code": "healthy" if healthy else "unhealthy"})
	else:
		monitor._error({"code": "monitor_failed", "detail": result.error}, null)


## Lists Edgegap ping beacons: [code]value = {count, beacons}[/code].
func beacons() -> EdgegapResult:
	var result := await api.get_beacons(_lifetime)
	if not result.ok and not result.cancelled:
		monitor._error({"code": "beacons_failed", "detail": result.error})
	return result


## Measures each beacon with [member ping] and returns the latency per city, ready to send as the
## [code]beacons[/code] attribute. Beacons that don't answer are left out.
func measure_beacons_round_trip_time(beacon_list: Array, requests := 3) -> Dictionary:
	return await ping.measure(self, beacon_list, requests)


## Waits for the session started by the last [method create_group], [method join_group] or
## [method resume_matchmaking], and returns the server assignment once the group reaches
## HOST_ASSIGNED. Fails when the group is cancelled or matchmaking fails ([code]event[/code] holds
## the triggering event), when matchmaking is stopped or restarted, or when none is in progress.
func next_assignment() -> EdgegapResult:
	var session := _session
	if session.is_cancelled():
		return EdgegapResult.failure("No matchmaking in progress.")

	var latch := EdgegapLatch.new()
	var subscriber := func(observable: EdgegapObservable, type: EdgegapObservable.ActionType, message: String, event: Dictionary) -> void:
		var group_status: Variant = event.get("status") if event.code == "updated" else null
		if group_status == "HOST_ASSIGNED":
			latch.settle(EdgegapResult.success(observable.current.assignment))
		elif group_status == "CANCELLED" or (type == EdgegapObservable.ActionType.ERROR and event.code != "conflict"):
			latch.settle(EdgegapResult.failure(message, 0, event))
	var on_stopped := func() -> void: latch.resolve(EdgegapResult.cancellation("Matchmaking stopped."))
	group.subscribe(subscriber)
	session.cancelled.connect(on_stopped)

	var result: EdgegapResult = await latch.wait()
	group.unsubscribe(subscriber)
	if session.cancelled.is_connected(on_stopped):
		session.cancelled.disconnect(on_stopped)
	return result


## Resumes polling a group saved earlier, for example with [method save_group] before a restart.
## The group's owner is restored from the [code]is_owner[/code] key [method save_group] writes, so
## [method stop_matchmaking] still deletes the group; without it, the player resumes as a member.
func resume_matchmaking(saved_group: Dictionary, abandon := false) -> void:
	if group.current != null and not abandon:
		group._error({"code": "conflict"})
		return
	var resumed := saved_group.duplicate(true)
	var was_owner: bool = resumed.get("is_owner", false) == true
	resumed.erase("is_owner")
	stop_matchmaking(func() -> void:
		_owner = was_owner
		group._update(resumed, {"code": "resumed"})
		_poll(_session, false)
	)


## Creates a group with this player as its owner, then polls it. [param request] is
## [code]{profile, attributes, is_ready}[/code] matching a profile of the Matchmaker. Pass
## [param abandon] true to replace a group the agent already tracks; otherwise this fails with a
## [code]conflict[/code] error.
func create_group(request: Dictionary, abandon := false) -> void:
	if group.current != null and not abandon:
		group._error({"code": "conflict"})
		return
	stop_matchmaking(func() -> void:
		var session := _session
		var result := await api.create_group(request, session)
		if result.cancelled or session.is_cancelled():
			return
		if not result.ok:
			group._error({"code": "create_failed", "detail": result.error})
			return
		group._update(result.value, {"code": "created"})
		_owner = true
		_poll(session, true)
	)


## Joins the group [param group_id], then polls it.
func join_group(request: Dictionary, group_id: String, abandon := false) -> void:
	if group.current != null and not abandon:
		group._error({"code": "conflict"})
		return
	stop_matchmaking(func() -> void:
		var session := _session
		var result := await api.create_group_member(request, group_id, session)
		if result.cancelled or session.is_cancelled():
			return
		if not result.ok:
			group._error({"code": "not_found" if result.status == 404 else "join_failed", "detail": result.error})
			return
		group._update(result.value, {"code": "joined"})
		_owner = false
		_poll(session, true)
	)


## Marks this player ready or not ready. The group searches once every member is ready.
func set_ready(is_ready: bool) -> void:
	var current: Variant = group.current
	if current == null:
		group._error({"code": "not_found"})
		return
	var result := await api.update_group_member(current.group_id, current.member_id, is_ready, _session)
	if result.cancelled:
		return
	if result.ok:
		group._update(result.value, {"code": "member_updated", "is_ready": is_ready})
	elif result.status == 404:
		group._error({"code": "not_found", "detail": result.error})
	elif result.status == 409:
		group._notify({"code": "member_update_failed"}, EdgegapObservable.ActionType.WARN)
	else:
		group._error({"code": "update_failed", "detail": result.error})


## Leaves the group, or deletes it if this player owns it, then calls [param on_completed]. A group
## that already found a match can't be left.
func stop_matchmaking(on_completed := Callable()) -> void:
	_session.cancel()
	_session = _lifetime.child()
	var session := _session
	var complete := func() -> void:
		if on_completed.is_valid():
			on_completed.call()
		else:
			session.cancel()

	var current: Variant = group.current
	if current == null or current.get("group_id") == null:
		complete.call()
		return

	var result: EdgegapResult
	if _owner:
		result = await api.delete_group(current.group_id, session)
	else:
		result = await api.delete_group_member(current.group_id, current.member_id, session)
	if result.cancelled:
		return
	if result.ok:
		group._update(null, {"code": "abandoned"})
		complete.call()
		return

	if result.status == 409:
		group._notify({"code": "abandon_failed", "reason": "match_found"}, EdgegapObservable.ActionType.WARN)
		if on_completed.is_valid():
			group._notify({"code": "restart_skipped"}, EdgegapObservable.ActionType.WARN)
		_poll(session, false)
		return

	if result.status == 404:
		group._update(null, {"code": "abandon_failed", "reason": "not_found"})
	else:
		group._error({"code": "abandon_failed", "reason": "error", "detail": result.error}, null)
	complete.call()


## Saves the current group to [param path], with [code]is_owner[/code] set when this player owns it,
## to [method resume_matchmaking] after a restart. Deletes the file when there's no group. Returns
## false when the file can't be written.
func save_group(path := "user://edgegap_group.json") -> bool:
	if group.current == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return true
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		EdgegapLogger.warn("MM | Couldn't save group to %s (%s)" % [path, error_string(FileAccess.get_open_error())])
		return false
	var saved: Dictionary = group.current.duplicate(true)
	saved["is_owner"] = _owner
	file.store_string(JSON.stringify(saved))
	return true


## Returns the group saved with [method save_group], or an empty Dictionary.
static func load_group(path := "user://edgegap_group.json") -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return saved if saved is Dictionary and saved.has("group_id") and saved.has("member_id") else {}


func _start_polling(session: EdgegapCancelToken) -> EdgegapCancelToken:
	var loop := session.child()
	if log_polling_updates:
		loop.cancelled.connect(func() -> void: group._notify({"code": "polling_stopped"}))
	return loop


func _poll(session: EdgegapCancelToken, delay_first: bool) -> void:
	var loop := _start_polling(session)
	var consecutive_errors := 0
	var delay := delay_first
	while true:
		if delay and not await EdgegapTimers.wait(self, EdgegapTimers.jitter(polling_backoff_seconds), loop):
			return
		delay = true
		if loop.is_cancelled():
			return
		if log_polling_updates:
			group._notify({"code": "polling", "attempt": consecutive_errors + 1, "max_attempts": max_consecutive_polling_errors})

		var current: Variant = group.current
		if current == null:
			loop.cancel()
			return
		var result := await api.get_group_member(current.group_id, current.member_id, loop)
		if result.cancelled or loop.is_cancelled():
			return

		if result.ok:
			consecutive_errors = 0
			var polled: Dictionary = result.value
			if group.current == null or polled.get("status") == group.current.get("status"):
				continue
			group._update(polled, {"code": "updated", "status": polled.get("status")})
			if not polled.get("status") in FINISHED_STATUSES:
				continue
			loop.cancel()
			_expire_group(session)
			return

		if consecutive_errors + 1 > max_consecutive_polling_errors:
			group._error({"code": "polling_failed", "reason": "max_retries", "detail": result.error})
			stop_matchmaking()
			return
		if result.status == 429 or result.status >= 500:
			consecutive_errors += 1
			continue
		group._error({"code": "polling_failed", "reason": "error", "detail": result.error})
		stop_matchmaking()
		return


func _expire_group(session: EdgegapCancelToken) -> void:
	if await EdgegapTimers.wait(self, remove_group_seconds, session):
		group._update(null, {"code": "removed"})
		session.cancel()
