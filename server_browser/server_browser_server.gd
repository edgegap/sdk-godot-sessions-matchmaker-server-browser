class_name EdgegapServerBrowserServer
extends Node
## Registers a game server as a Server Browser instance and keeps it listed: heartbeats, seat
## reservation confirmations, and slot and metadata updates.
##
## Updates are queued and sent with the next heartbeat ([constant UpdateMode.HEARTBEAT]), or right
## away ([constant UpdateMode.GREEDY]). Queued seat changes are merged per slot, so a burst of
## players joining costs one request. When the service forgets the instance (heartbeat 404), it's
## registered again with the queued updates applied.
## [codeblock]
## var deployment := EdgegapDeploymentEnvironment.from_env()
## var server := EdgegapServerBrowserServer.new(OS.get_environment("SB_BASE_URL"), OS.get_environment("SB_SERVER_TOKEN"))
## add_child(server)
## server.initialize(func(_monitor, _type, _message, event):
##     if event.code == "healthy" and server.instance.current == null:
##         server.discover_instance(EdgegapServerBrowserServer.instance_from_deployment(
##             deployment, {"policy_name": OS.get_environment("SB_SCALING_POLICY_NAME"), "name": deployment.request_id},
##             [{"name": "main", "available_seats": 10}]))
## )
## # when a player connects with their user ID
## server.confirm_reservation(user_id)
## # when a player leaves, free their seat
## server.update_slot("main", 1)
## # before stopping the deployment
## await server.delete_instance()
## [/codeblock]

enum UpdateMode { HEARTBEAT, GREEDY }

const SERVICE := "SB"

var base_url: String
## Server Browser server token. Keep it out of game clients.
var auth_token: String
## Count expired reservations as taken seats when confirming.
var accept_expired_reservations := false
var update_mode := UpdateMode.HEARTBEAT
## Clamped to [member heartbeat_interval_seconds] on [method initialize].
var request_timeout_seconds := 10.0
## Heartbeats are sent every interval × random(0.8, 1.0), so jitter never brings one closer to expiry.
var heartbeat_interval_seconds := 10.0
## Failed heartbeats in a row before the instance is deleted.
var heartbeat_max_consecutive_errors := 10

## Service health: [code]{status}[/code].
var monitor := EdgegapObservable.new(null, EdgegapServerBrowserEvents.MONITOR)
## This server's instance: [code]{request_id, metadata, server, slots: [{name, available_seats,
## reserved_seats, joinable_seats, metadata}], total_available_seats, ...}[/code], or null.
var instance := EdgegapObservable.new(null, EdgegapServerBrowserEvents.INSTANCE)
## Last confirmation response: [code]{unknown_user_ids, slots: [{name, accepted_user_ids,
## expired_user_ids}]}[/code].
var confirmations := EdgegapObservable.new(null, EdgegapServerBrowserEvents.CONFIRMATIONS)

var api: EdgegapServerBrowserApi = null

## User IDs waiting for confirmation, in arrival order (keys of the Dictionary).
var _pending_confirmations: Dictionary = {}
## Queued seat changes: [code]{name, available_seats (delta), metadata}[/code].
var _pending_slot_updates: Array = []
## Queued partial instance metadata.
var _pending_instance_updates: Array = []
var _flushing := false
var _lifetime := EdgegapCancelToken.new()
var _heartbeat: EdgegapCancelToken = EdgegapCancelToken.ended()


func _init(url := "", token := "") -> void:
	base_url = url
	auth_token = token
	name = "EdgegapServerBrowserServer"


func _exit_tree() -> void:
	dispose()


## Builds a [method discover_instance] request from the deployment environment.
## [param slots] are [code]{name, available_seats, metadata?}[/code].
static func instance_from_deployment(deployment: EdgegapDeploymentEnvironment, metadata: Dictionary, slots: Array) -> Dictionary:
	var server := deployment.to_deployment_dto()
	server.erase("request_id")
	return {"request_id": deployment.request_id, "metadata": metadata, "server": server, "slots": slots}


func initialize(on_monitor_update := Callable(), on_instance_update := Callable(), on_confirmations_update := Callable()) -> bool:
	if base_url.strip_edges().is_empty():
		EdgegapLogger.error("SB | BaseUrl not declared.")
		return false
	if auth_token.strip_edges().is_empty():
		EdgegapLogger.error("SB | AuthToken not declared.")
		return false
	if not is_inside_tree():
		EdgegapLogger.error("SB | Add the agent to the scene tree before initialize().")
		return false

	var clamped := heartbeat_interval_seconds < request_timeout_seconds
	if clamped:
		request_timeout_seconds = heartbeat_interval_seconds
	api = EdgegapServerBrowserApi.new(self, auth_token, base_url, request_timeout_seconds)
	EdgegapSdk.check_for_updates_once(self)

	EdgegapLogger.subscribe_logger(monitor, SERVICE, "Monitor")
	if on_monitor_update.is_valid():
		monitor.subscribe(on_monitor_update)
	if clamped:
		monitor._notify({"code": "timeout_clamped", "request_timeout_seconds": request_timeout_seconds}, EdgegapObservable.ActionType.WARN)
	EdgegapLogger.subscribe_logger(instance, SERVICE, "Instance")
	if on_instance_update.is_valid():
		instance.subscribe(on_instance_update)
	EdgegapLogger.subscribe_logger(confirmations, SERVICE, "Confirmations")
	if on_confirmations_update.is_valid():
		confirmations.subscribe(on_confirmations_update)
	status()
	return true


## Stops heartbeats, cancels requests and removes subscribers. Call [method delete_instance] first
## when the server shuts down, so players aren't sent to it.
func dispose() -> void:
	monitor.clear()
	instance.clear()
	confirmations.clear()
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


## Registers [param server_instance] (see [method instance_from_deployment]) and starts heartbeats.
func discover_instance(server_instance: Dictionary) -> EdgegapResult:
	return await _discover(server_instance, Callable())


## Unregisters the instance and stops heartbeats. Await it before stopping the deployment.
func delete_instance() -> EdgegapResult:
	_heartbeat.cancel()
	var current: Variant = instance.current
	if current == null:
		instance._update(null, {"code": "deleted"})
		return EdgegapResult.success()
	var result := await api.delete_server_instance(current.request_id, _lifetime)
	if result.cancelled:
		return result
	if result.ok:
		instance._update(null, {"code": "deleted"})
	elif result.status == 404:
		instance._update(null, {"code": "delete_failed", "reason": "not_found"})
	else:
		instance._error({"code": "delete_failed", "reason": "error", "detail": result.error}, null)
	return result


## Queues a confirmation for a player that connected with a reservation. Confirmed seats are taken
## from their slot automatically.
func confirm_reservation(user_id: String) -> void:
	if _pending_confirmations.has(user_id):
		confirmations._notify({"code": "duplicate", "user_id": user_id}, EdgegapObservable.ActionType.WARN)
		return
	_pending_confirmations[user_id] = true
	confirmations._notify({"code": "enqueued", "user_id": user_id})
	if update_mode == UpdateMode.GREEDY:
		_flush_confirmations()


## Queues a seat change for [param slot_name]: positive [param seats_delta] frees seats (a player
## left), negative takes them. Keys of [param metadata] that aren't null replace the slot's.
## Returns false when the slot doesn't exist or doesn't have enough seats.
func update_slot(slot_name: String, seats_delta: int, metadata: Variant = null) -> bool:
	var slot := _find_slot(slot_name)
	if slot.is_empty():
		instance._error({"code": "slot_update_failed", "slot": slot_name, "reason": "not_found"})
		return false
	if int(slot.get("available_seats", 0)) + seats_delta < 0:
		instance._error({"code": "slot_update_failed", "slot": slot_name, "reason": "not_enough_seats"})
		return false
	_pending_slot_updates.append({"name": slot_name, "available_seats": seats_delta, "metadata": metadata})
	instance._notify({"code": "slot_update_enqueued", "slot": slot_name})
	if update_mode == UpdateMode.GREEDY:
		_flush_confirmations()
	return true


## Queues an instance metadata update. Keys that aren't null replace the stored ones.
func update_instance(metadata: Dictionary) -> void:
	_pending_instance_updates.append(metadata.duplicate(true))
	instance._notify({"code": "instance_update_enqueued"})
	if update_mode == UpdateMode.GREEDY:
		_flush_confirmations()


## Number of queued confirmations, slot updates and instance updates.
func pending_count() -> int:
	return _pending_confirmations.size() + _pending_slot_updates.size() + _pending_instance_updates.size()


func _discover(server_instance: Dictionary, on_failed: Callable) -> EdgegapResult:
	var result := await api.create_server_instance(_instance_request(server_instance), _lifetime)
	if result.cancelled:
		return result
	if result.ok:
		instance._update(result.value, {"code": "discovered"})
		_heartbeat.cancel()
		_heartbeat = _lifetime.child()
		_heartbeat_loop(_heartbeat)
	else:
		if result.status == 409:
			instance._error({"code": "discovery_duplicate"})
		else:
			instance._error({"code": "discovery_failed", "detail": result.error})
		if on_failed.is_valid():
			on_failed.call()
	return result


func _heartbeat_loop(token: EdgegapCancelToken) -> void:
	var consecutive_errors := 0
	while true:
		if not await EdgegapTimers.wait(self, heartbeat_interval_seconds * randf_range(0.8, 1.0), token):
			return
		if consecutive_errors > heartbeat_max_consecutive_errors:
			instance._notify({"code": "heartbeat_stopped"}, EdgegapObservable.ActionType.WARN)
			delete_instance()
			return
		var current: Variant = instance.current
		if current == null:
			return
		var result := await api.keep_alive_server_instance(current.request_id, token)
		if result.cancelled or token.is_cancelled():
			return
		if result.ok:
			consecutive_errors = 0
			instance._notify({"code": "heartbeat_ok"})
			if not _flushing:
				_flush_confirmations()
		elif result.status == 404:
			token.cancel()
			_rediscover()
			return
		else:
			instance._notify(
				{"code": "heartbeat_failed", "attempt": consecutive_errors, "max_attempts": heartbeat_max_consecutive_errors, "detail": result.error},
				EdgegapObservable.ActionType.WARN
			)
			consecutive_errors += 1


## Registers an expired instance again with the queued updates applied, so the service doesn't get
## stale seat counts. The updates are queued again when it fails.
func _rediscover() -> void:
	var current: Variant = instance.current
	if current == null:
		return
	var slot_updates := _pending_slot_updates
	var instance_updates := _pending_instance_updates
	_pending_slot_updates = []
	_pending_instance_updates = []

	var metadata: Variant = current.get("metadata")
	for update: Dictionary in instance_updates:
		metadata = EdgegapServerBrowserEvents.merge_metadata(metadata, update)
	var slots: Array = current.get("slots", []).duplicate(true) if current.get("slots") is Array else []
	for update: Dictionary in slot_updates:
		var index := _slot_index(slots, update.name)
		if index < 0:
			instance._error({"code": "slot_update_failed", "slot": update.name, "reason": "not_found"})
			continue
		var slot: Dictionary = slots[index]
		slot.available_seats = maxi(0, int(slot.get("available_seats", 0)) + int(update.available_seats))
		if update.get("metadata") != null:
			slot.metadata = EdgegapServerBrowserEvents.merge_metadata(slot.get("metadata"), update.metadata)

	var rediscovered: Dictionary = current.duplicate(true)
	rediscovered.metadata = metadata
	rediscovered.slots = slots
	_discover(rediscovered, func() -> void:
		_pending_slot_updates = slot_updates + _pending_slot_updates
		_pending_instance_updates = instance_updates + _pending_instance_updates
	)


func _flush_confirmations() -> void:
	if _pending_confirmations.is_empty():
		if not _pending_slot_updates.is_empty():
			_flush_slot_updates()
		elif not _pending_instance_updates.is_empty():
			_flush_instance_updates()
		return
	var current: Variant = instance.current
	if current == null:
		return

	var staged: Array = _pending_confirmations.keys()
	_pending_confirmations.clear()
	var result := await api.confirm_reservations(current.request_id, staged, _lifetime)
	if result.cancelled:
		return
	if not result.ok:
		for user_id: String in staged:
			_pending_confirmations[user_id] = true
		confirmations._error({"code": "confirm_failed", "detail": result.error})
		return

	confirmations._update(result.value, {"code": "confirmed"})
	var slots: Variant = result.value.get("slots")
	for slot: Variant in slots if slots is Array else []:
		if not slot is Dictionary:
			continue
		var allocated: int = _size(slot.get("accepted_user_ids"))
		if accept_expired_reservations:
			allocated += _size(slot.get("expired_user_ids"))
		if allocated > 0:
			_pending_slot_updates.append({"name": str(slot.name), "available_seats": -allocated, "metadata": null})
			instance._notify({"code": "slot_update_enqueued", "slot": str(slot.name)})
	_flush_slot_updates()


func _flush_slot_updates() -> void:
	if _flushing:
		instance._notify({"code": "throttled", "operation": "slot"}, EdgegapObservable.ActionType.WARN)
		return
	_flushing = true

	var merged := {}
	var deltas := {}
	while not _pending_slot_updates.is_empty():
		var update: Dictionary = _pending_slot_updates.pop_front()
		if not merged.has(update.name):
			var slot := _find_slot(update.name)
			if slot.is_empty():
				instance._error({"code": "slot_update_failed", "slot": update.name, "reason": "not_found"})
				continue
			merged[update.name] = {"available_seats": int(slot.get("available_seats", 0)), "metadata": slot.get("metadata")}
			deltas[update.name] = 0
		deltas[update.name] += int(update.available_seats)
		merged[update.name].available_seats += int(update.available_seats)
		if update.get("metadata") != null:
			merged[update.name].metadata = EdgegapServerBrowserEvents.merge_metadata(merged[update.name].metadata, update.metadata)

	var current: Variant = instance.current
	if merged.is_empty() or current == null:
		_flush_instance_updates(true)
		return

	var latch := EdgegapLatch.new()
	var remaining := [merged.size()]
	var on_disposed := latch.resolve.bind(false)
	_lifetime.cancelled.connect(on_disposed)
	for slot_name: String in merged:
		_send_slot_update(current.request_id, slot_name, merged[slot_name], deltas[slot_name], func() -> void:
			remaining[0] -= 1
			if remaining[0] == 0:
				latch.resolve(true)
		)
	var completed: bool = await latch.wait()
	if _lifetime.cancelled.is_connected(on_disposed):
		_lifetime.cancelled.disconnect(on_disposed)
	if completed:
		_flush_instance_updates(true)


func _send_slot_update(request_id: String, slot_name: String, update: Dictionary, delta: int, finished: Callable) -> void:
	var result := await api.update_slot(request_id, slot_name, update.available_seats, update.metadata, _lifetime)
	if result.cancelled:
		return
	if result.ok:
		var current: Variant = instance.current
		if current != null:
			var updated: Dictionary = current.duplicate()
			var slots: Array = updated.get("slots", []).duplicate() if updated.get("slots") is Array else []
			var index := _slot_index(slots, slot_name)
			if index >= 0:
				slots[index] = result.value
			updated.slots = slots
			instance._update(updated, {"code": "slot_updated", "slot": slot_name})
	else:
		instance._error({"code": "slot_update_failed", "slot": slot_name, "reason": "error", "detail": result.error})
		_pending_slot_updates.append({"name": slot_name, "available_seats": delta, "metadata": update.metadata})
	finished.call()


## PATCHes queued instance metadata, or refreshes the instance with a GET when there's none.
## [param continuing] is true when called after the slot updates of the same flush.
func _flush_instance_updates(continuing := false) -> void:
	if not continuing:
		if _flushing:
			instance._notify({"code": "throttled", "operation": "instance"}, EdgegapObservable.ActionType.WARN)
			return
		_flushing = true

	var current: Variant = instance.current
	if current == null:
		_flushing = false
		return

	if _pending_instance_updates.is_empty():
		var result := await api.get_server_instance(current.request_id, _lifetime)
		if result.cancelled:
			return
		if result.ok:
			instance._update(result.value, {"code": "instance_updated"})
		else:
			instance._error({"code": "instance_update_failed", "detail": result.error})
			if _pending_instance_updates.is_empty() and instance.current != null:
				_pending_instance_updates.append(instance.current.get("metadata", {}).duplicate(true))
		_flushing = false
		return

	var merged: Variant = current.get("metadata")
	while not _pending_instance_updates.is_empty():
		merged = EdgegapServerBrowserEvents.merge_metadata(merged, _pending_instance_updates.pop_front())
	var patched := await api.update_server_instance(current.request_id, merged, _lifetime)
	if patched.cancelled:
		return
	if patched.ok:
		var response: Dictionary = patched.value.duplicate()
		# PATCH doesn't return slots
		if instance.current != null:
			response.slots = instance.current.get("slots", [])
		instance._update(response, {"code": "instance_updated"})
	else:
		instance._error({"code": "instance_update_failed", "detail": patched.error})
		_pending_instance_updates.append(merged)
	_flushing = false


func _find_slot(slot_name: String) -> Dictionary:
	var current: Variant = instance.current
	var slots: Variant = current.get("slots") if current is Dictionary else null
	if not slots is Array:
		return {}
	var index := _slot_index(slots, slot_name)
	return slots[index] if index >= 0 else {}


static func _slot_index(slots: Array, slot_name: String) -> int:
	for i in slots.size():
		if slots[i] is Dictionary and slots[i].get("name") == slot_name:
			return i
	return -1


static func _size(value: Variant) -> int:
	return value.size() if value is Array else 0


## Keeps the fields the create endpoint accepts.
static func _instance_request(source: Dictionary) -> Dictionary:
	var server: Dictionary = source.get("server", {}) if source.get("server") is Dictionary else {}
	var ports := {}
	var source_ports: Variant = server.get("ports")
	if source_ports is Dictionary:
		for port_name: String in source_ports:
			var port: Dictionary = source_ports[port_name]
			ports[port_name] = {
				"internal": int(port.get("internal", 0)),
				"external": int(port.get("external", 0)),
				"link": str(port.get("link", "")),
				"protocol": str(port.get("protocol", "")),
			}
	var slots := []
	for slot: Variant in source.get("slots", []) if source.get("slots") is Array else []:
		if slot is Dictionary:
			slots.append({
				"name": str(slot.get("name", "")),
				"available_seats": maxi(0, int(slot.get("available_seats", 0))),
				"metadata": slot.get("metadata") if slot.get("metadata") is Dictionary else {},
			})
	return {
		"request_id": str(source.get("request_id", "")),
		"metadata": source.get("metadata") if source.get("metadata") is Dictionary else {},
		"server": {
			"fqdn": str(server.get("fqdn", "")),
			"public_ip": str(server.get("public_ip", "")),
			"ports": ports,
			"location": server.get("location") if server.get("location") is Dictionary else {},
		},
		"slots": slots,
	}
