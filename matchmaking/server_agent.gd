class_name EdgegapServerAgent
extends Node
## Tracks the players matched to a game server and, optionally, keeps the server full by creating
## backfills for its empty seats. Players matched into a backfill join this server instead of
## starting a new one.
##
## Add the agent to the tree on the game server, then call [method initialize] with the tickets
## already matched to this server. Backfill is disabled until you call [method add_backfills].
## [codeblock]
## var deployment := EdgegapDeploymentEnvironment.from_env()
## var match_env := EdgegapMatchEnvironment.from_env()
## var agent := EdgegapServerAgent.new(MATCHMAKER_URL, MATCHMAKER_TOKEN, match_env.match_profile,
##     {"assignment": deployment.to_deployment_dto()}, 4)
## add_child(agent)
## agent.initialize(match_env.tickets)
## agent.add_backfills()  # optional: enables backfill
## [/codeblock]

const SERVICE := "MM"

## Emitted when no backfill creation is in flight anymore.
signal _creations_settled

## Matchmaker URL, set in the constructor.
var base_url: String
## Matchmaker token. Keep server tokens out of game clients.
var auth_token: String
var profile: String
## [code]{assignment: {request_id, fqdn, public_ip, ports, location}}[/code]
var backfill_attributes: Dictionary
## Seats to fill: assigned players plus open backfills. -1 creates no backfills.
var target_team_size: int

var request_timeout_seconds := 3.0
var polling_backoff_seconds := 1.0
var max_consecutive_polling_errors := 10
## Assigned players that don't call [method player_connected] in time are abandoned.
var connection_grace_period_seconds := 60.0
var log_backfill_updates := true
var log_polling_updates := false

## True between [method add_backfills] and [method abandon_all_backfills]. While false, no backfill is
## created, and seats freed by [method abandon_player] or expired backfills aren't refilled. Read-only.
var backfill_enabled: bool:
	get:
		return _backfill_enabled
	set(_value):
		push_error("Edgegap | EdgegapServerAgent.backfill_enabled is read-only, call add_backfills() or abandon_all_backfills().")

var monitor := EdgegapObservable.new(null, EdgegapMatchmakingEvents.MONITOR)
## Open backfills by ID: [code]{id, profile, tickets, status, assigned_ticket}[/code].
var backfills := EdgegapObservable.new({}, EdgegapMatchmakingEvents.BACKFILL)

## Players assigned to this server, by ticket ID. Replaced on every change. Read-only.
var assignments: Dictionary:
	get:
		return _assignments
	set(_value):
		push_error("Edgegap | EdgegapServerAgent.assignments is read-only.")

## Unix time each assigned player connected, by ticket ID. Replaced on every change. Read-only.
var connected_at: Dictionary:
	get:
		return _connected_at
	set(_value):
		push_error("Edgegap | EdgegapServerAgent.connected_at is read-only.")

var api: EdgegapMatchmakingApi = null

var _assignments: Dictionary = EdgegapObservable.freeze({})
var _connected_at: Dictionary = EdgegapObservable.freeze({})
var _backfill_enabled := false
var _creating_backfills := 0
var _lifetime := EdgegapCancelToken.new()
var _polling: EdgegapCancelToken = null


func _init(url := "", token := "", match_profile := "", attributes: Dictionary = {}, team_size := -1) -> void:
	base_url = url
	auth_token = token
	profile = match_profile
	backfill_attributes = attributes
	target_team_size = team_size
	name = "EdgegapServerAgent"


func _exit_tree() -> void:
	dispose()


## Registers the players already matched to this server (the tickets of
## [member EdgegapMatchEnvironment.tickets]), subscribes the optional callbacks and requests the
## Matchmaker status. Returns false and logs an error when the configuration is incomplete.
func initialize(tickets: Dictionary, on_monitor_update := Callable(), on_backfill_update := Callable()) -> bool:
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
	EdgegapLogger.subscribe_logger(backfills, SERVICE, "Backfill", log_backfill_updates)
	if on_backfill_update.is_valid():
		backfills.subscribe(on_backfill_update)

	for ticket: Dictionary in tickets.values():
		_assign(ticket)
	status()
	return true


## Cancels timers and requests and removes subscribers. Call [method abandon_all_backfills] first
## when the server shuts down, so no player is sent to it.
func dispose() -> void:
	monitor.clear()
	backfills.clear()
	_lifetime.cancel()
	if api != null:
		api.dispose()


func status() -> void:
	var result := await api.get_monitor(_lifetime)
	if result.cancelled:
		return
	if result.ok:
		var healthy := str(result.value.get("status", "")).to_lower() == "healthy"
		monitor._update(result.value, {"code": "healthy" if healthy else "unhealthy"})
	else:
		monitor._error({"code": "monitor_failed", "detail": result.error}, null)


## Marks a player as connected. Returns the player's ticket, or an empty Dictionary when the ticket
## isn't assigned to this server, in which case reject the connection.
func player_connected(ticket_id: String) -> Dictionary:
	var ticket: Variant = _assignments.get(ticket_id)
	if ticket == null:
		return {}
	if not _connected_at.has(ticket_id):
		var updated := _connected_at.duplicate()
		updated[ticket_id] = Time.get_unix_time_from_system()
		_connected_at = EdgegapObservable.freeze(updated)
	return ticket


## Frees a player's seat, for example on disconnect. Creates a backfill for it while backfill is enabled.
func abandon_player(ticket_id: String, expired_grace := false) -> bool:
	if not _assignments.has(ticket_id):
		EdgegapLogger.warn("MM | Backfill - ticket abandon failed [%s]" % ticket_id)
		return false
	var remaining := _assignments.duplicate()
	remaining.erase(ticket_id)
	_assignments = EdgegapObservable.freeze(remaining)
	_disconnect(ticket_id)
	EdgegapLogger.info("MM | Backfill - ticket abandoned%s [%s]" % [" (connection grace period expired)" if expired_grace else "", ticket_id])
	_fill_seats()
	return true


## Creates backfills until assigned players plus open backfills reach [member target_team_size].
## Enables backfill and creates backfills until assigned players plus open backfills reach
## [member target_team_size]. Seats freed later are refilled until [method abandon_all_backfills].
func add_backfills() -> void:
	_backfill_enabled = true
	_fill_seats()


func _fill_seats() -> void:
	while _backfill_enabled and not _lifetime.is_cancelled() and _seats_taken() < target_team_size:
		_start_new_backfill()


## Deletes one backfill, then calls [param on_completed].
func abandon_backfill(backfill_id: String, on_completed := Callable()) -> void:
	if not backfills.current.has(backfill_id):
		backfills._notify({"code": "abandon_failed", "backfill_id": backfill_id, "reason": "not_found"}, EdgegapObservable.ActionType.WARN)
		return
	var result := await api.delete_backfill(backfill_id, _lifetime)
	if result.cancelled:
		return
	if result.ok:
		backfills._notify({"code": "abandoned", "backfill_id": backfill_id})
	elif result.status == 404:
		backfills._notify({"code": "abandon_failed", "backfill_id": backfill_id, "reason": "not_found"}, EdgegapObservable.ActionType.WARN)
	else:
		backfills._notify({"code": "abandon_failed", "backfill_id": backfill_id, "reason": "error", "detail": result.error}, EdgegapObservable.ActionType.WARN)
	_remove_backfill(backfill_id, on_completed)


## Disables backfill, stops polling and deletes every backfill, for example when the match starts or the server shuts
## down. Backfills still being created are deleted once created, so none is left behind. Calls
## [param on_completed] and returns once every backfill is deleted:
## [code]await agent.abandon_all_backfills()[/code].
func abandon_all_backfills(on_completed := Callable()) -> void:
	_backfill_enabled = false
	if _polling != null:
		_polling.cancel()
	if _creating_backfills > 0:
		var created := EdgegapLatch.new()
		_creations_settled.connect(created.resolve.bind(true), CONNECT_ONE_SHOT)
		_lifetime.cancelled.connect(created.resolve.bind(false), CONNECT_ONE_SHOT)
		if not await created.wait():
			return
		if _polling != null:
			_polling.cancel()
	var ids: Array = backfills.current.keys()
	var latch := EdgegapLatch.new()
	var remaining := [ids.size()]
	var finished := func() -> void:
		remaining[0] -= 1
		if remaining[0] == 0:
			latch.resolve(true)
	var on_disposed := latch.resolve.bind(false)
	_lifetime.cancelled.connect(on_disposed)
	if ids.is_empty():
		latch.resolve(true)
	for id: String in ids:
		abandon_backfill(id, finished)
	var completed: bool = await latch.wait()
	if _lifetime.cancelled.is_connected(on_disposed):
		_lifetime.cancelled.disconnect(on_disposed)
	if completed and on_completed.is_valid():
		on_completed.call()


## Waits until a player is matched into a backfill, and returns their ticket.
func next_assigned_ticket() -> EdgegapResult:
	var latch := EdgegapLatch.new()
	var subscriber := func(observable: EdgegapObservable, _type: EdgegapObservable.ActionType, _message: String, event: Dictionary) -> void:
		if event.code == "assigned":
			latch.settle(EdgegapResult.success(_assignments.get(event.ticket_id)))
	var on_disposed := func() -> void: latch.resolve(EdgegapResult.cancellation("ServerAgent disposed."))
	backfills.subscribe(subscriber)
	_lifetime.cancelled.connect(on_disposed)
	if _lifetime.is_cancelled():
		on_disposed.call()
	var result: EdgegapResult = await latch.wait()
	backfills.unsubscribe(subscriber)
	if _lifetime.cancelled.is_connected(on_disposed):
		_lifetime.cancelled.disconnect(on_disposed)
	return result


func _seats_taken() -> int:
	return _assignments.size() + backfills.current.size() + _creating_backfills


func _disconnect(ticket_id: String) -> void:
	if not _connected_at.has(ticket_id):
		return
	var updated := _connected_at.duplicate()
	updated.erase(ticket_id)
	_connected_at = EdgegapObservable.freeze(updated)


func _assign(ticket: Dictionary) -> void:
	var ticket_id := str(ticket.get("id", ""))
	var updated := _assignments.duplicate()
	updated[ticket_id] = {
		"id": ticket_id,
		"created_at": ticket.get("created_at"),
		"player_ip": ticket.get("player_ip"),
		"group_id": ticket.get("group_id"),
		"attributes": ticket.get("attributes"),
	}
	_assignments = EdgegapObservable.freeze(updated.duplicate(true))
	_disconnect(ticket_id)
	_expire_unconnected(ticket_id)


func _expire_unconnected(ticket_id: String) -> void:
	if await EdgegapTimers.wait(self, connection_grace_period_seconds, _lifetime):
		if _assignments.has(ticket_id) and not _connected_at.has(ticket_id):
			abandon_player(ticket_id, true)


func _remove_backfill(backfill_id: String, on_completed := Callable()) -> void:
	if backfills.current.has(backfill_id):
		var remaining: Dictionary = backfills.current.duplicate()
		remaining.erase(backfill_id)
		backfills._update(remaining, {"code": "removed", "backfill_id": backfill_id})
	else:
		backfills._notify({"code": "remove_failed", "backfill_id": backfill_id}, EdgegapObservable.ActionType.WARN)
	if on_completed.is_valid():
		on_completed.call()


func _start_new_backfill() -> void:
	if not _backfill_enabled:
		return
	if _seats_taken() >= target_team_size:
		backfills._error({"code": "capacity_reached"})
		return
	_creating_backfills += 1
	var request := {"profile": profile, "attributes": backfill_attributes, "tickets": _assignments}
	var result := await api.create_backfill(request, _lifetime)
	if result.cancelled:
		return
	_creating_backfills -= 1
	if not result.ok:
		backfills._error({"code": "create_failed", "detail": result.error})
	else:
		var updated: Dictionary = backfills.current.duplicate()
		updated[str(result.value.id)] = result.value
		backfills._update(updated, {"code": "created", "backfill_id": str(result.value.id)})
		_start_polling()
	if _creating_backfills == 0:
		_creations_settled.emit()


func _start_polling() -> void:
	if _polling != null and not _polling.is_cancelled():
		return
	var loop := _lifetime.child()
	loop.cancelled.connect(func() -> void: backfills._notify({"code": "polling_stopped"}))
	_polling = loop
	_poll_backfills(loop)


func _poll_backfills(loop: EdgegapCancelToken) -> void:
	var consecutive_errors := 0
	var failed_ids: Array = []
	while true:
		if not await EdgegapTimers.wait(self, EdgegapTimers.jitter(polling_backoff_seconds), loop):
			return
		if consecutive_errors > max_consecutive_polling_errors:
			for backfill_id: String in failed_ids:
				if backfills.current.has(backfill_id):
					backfills._error({"code": "polling_failed", "backfill_id": backfill_id, "reason": "max_retries"})
			abandon_all_backfills()
			return

		var current: Array = backfills.current.values()
		if current.is_empty():
			loop.cancel()
			return
		if log_polling_updates:
			backfills._notify({"code": "polling", "attempt": consecutive_errors + 1, "max_attempts": max_consecutive_polling_errors})

		var failed: Array = []
		var latch := EdgegapLatch.new()
		var remaining := [current.size()]
		var finished := func() -> void:
			remaining[0] -= 1
			if remaining[0] == 0:
				latch.resolve(true)
		var on_stopped := latch.resolve.bind(false)
		loop.cancelled.connect(on_stopped)
		for backfill: Dictionary in current:
			_poll_backfill(str(backfill.id), failed, finished)
		var completed: bool = await latch.wait()
		if loop.cancelled.is_connected(on_stopped):
			loop.cancelled.disconnect(on_stopped)
		if not completed:
			return
		consecutive_errors = consecutive_errors + 1 if not failed.is_empty() else 0
		failed_ids = failed


func _poll_backfill(backfill_id: String, failed: Array, finished: Callable) -> void:
	var result := await api.get_backfill(backfill_id, _lifetime)
	if result.cancelled:
		return
	if result.ok:
		var backfill: Dictionary = result.value
		if backfill.get("status") == "ASSIGNED" and backfill.get("assigned_ticket") is Dictionary:
			var ticket: Dictionary = backfill.assigned_ticket
			_assign(ticket)
			var updated: Dictionary = backfills.current.duplicate()
			updated[backfill_id] = backfill
			backfills._update(updated, {"code": "assigned", "backfill_id": backfill_id, "ticket_id": str(ticket.id)})
			_remove_backfill(backfill_id)
		finished.call()
		return

	failed.append(backfill_id)
	if result.status == 404:
		backfills._notify({"code": "polling_failed", "backfill_id": backfill_id, "reason": "not_found"}, EdgegapObservable.ActionType.WARN)
		_remove_backfill(backfill_id, _start_new_backfill)
	elif result.status != 429 and result.status < 500:
		backfills._error({"code": "polling_failed", "backfill_id": backfill_id, "reason": "error", "detail": result.error})
		abandon_backfill(backfill_id, _start_new_backfill)
	finished.call()
