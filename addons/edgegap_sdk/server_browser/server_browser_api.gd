class_name EdgegapServerBrowserApi
extends EdgegapApiClient
## Server Browser REST API. Every method returns an [EdgegapResult] with the parsed JSON payload.
##
## Prefer [EdgegapServerBrowserClient] and [EdgegapServerBrowserServer], which add state, queues
## and heartbeats.

const PATH_MONITOR := "monitor"
const PATH_BEACONS := "locations/beacons"
const PATH_SERVER_INSTANCES := "server-instances"
const PATH_KEEP_ALIVE := "keep-alive"
const PATH_SLOTS := "slots"
const PATH_RESERVATIONS := "reservations"
const PATH_CONFIRM := "confirm"
## OData query parameters of [method list_server_instances].
const QUERY_FILTER := "$filter"
const QUERY_ORDER := "$orderby"
const MAX_LIMIT := 100


func _init(host: Node, token: String, url: String, request_timeout_seconds := 0.0) -> void:
	super(host, token, url, request_timeout_seconds, "Server Browser")


## [code]{status}[/code]
func get_monitor(cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.GET, PATH_MONITOR, null, "monitor", cancel)


func get_beacons(cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.GET, PATH_BEACONS, null, "beacons", cancel)


## Registers a server instance: [code]{request_id, metadata, server, slots: [{name,
## available_seats, metadata}]}[/code]. Returns the instance with seat totals.
func create_server_instance(instance: Dictionary, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.POST, PATH_SERVER_INSTANCES, instance, "server instance", cancel)


## Lists instances matching [param filter] (see [EdgegapServerBrowserFilter]) sorted by
## [param order] (see [EdgegapServerBrowserSort]). Returns [code]{items, pagination: {page_size,
## count, next_cursor}}[/code]; pass [code]next_cursor[/code] as [param cursor] for the next page.
func list_server_instances(filter := "", order := "", limit := 20, cursor := "", cancel: EdgegapCancelToken = null) -> EdgegapResult:
	var query := PackedStringArray([
		"%s=%s" % [QUERY_FILTER, filter.uri_encode()],
		"%s=%s" % [QUERY_ORDER, order.uri_encode()],
		"limit=%d" % clampi(limit, 1, MAX_LIMIT),
	])
	if not cursor.is_empty():
		query.append("cursor=%s" % cursor.uri_encode())
	return await send_json(EdgegapHttp.GET, "%s?%s" % [PATH_SERVER_INSTANCES, "&".join(query)], null, "server instance list", cancel)


func get_server_instance(request_id: String, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.GET, _instance_path(request_id), null, "server instance", cancel)


## Replaces the instance metadata.
func update_server_instance(request_id: String, metadata: Dictionary, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.PATCH, _instance_path(request_id), {"metadata": metadata}, "server instance update response", cancel)


## Sets a slot's [code]available_seats[/code], and its metadata when [param metadata] isn't null.
func update_slot(request_id: String, slot_name: String, available_seats: int, metadata: Variant = null, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	var body := {"available_seats": maxi(available_seats, 0)}
	if metadata != null:
		body.metadata = metadata
	var path := "%s/%s/%s" % [_instance_path(request_id), PATH_SLOTS, segment(slot_name)]
	return await send_json(EdgegapHttp.PATCH, path, body, "slot update response", cancel)


func delete_server_instance(request_id: String, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.DELETE, _instance_path(request_id), null, "server instance", cancel, false)


## Extends the instance's lifetime. Returns [code]{expires_at}[/code].
func keep_alive_server_instance(request_id: String, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.POST, "%s/%s" % [_instance_path(request_id), PATH_KEEP_ALIVE], null, "keepalive", cancel)


## Reserves seats for [param user_ids] in the best slot of a scaling policy. Returns
## [code]{request_id, server, slot: {name}, users}[/code]. Fails with 409 when no slot is free.
func reserve_seats_auto(policy_name: String, user_ids: Array, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	var body := {"policy_name": policy_name, "users": _users(user_ids)}
	return await send_json(EdgegapHttp.POST, "%s/%s" % [PATH_SERVER_INSTANCES, PATH_RESERVATIONS], body, "seat reservations", cancel)


## Reserves seats for [param user_ids] in one slot. Returns [code]{users}[/code].
func reserve_seats(request_id: String, slot_name: String, user_ids: Array, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	var path := "%s/%s/%s/%s" % [_instance_path(request_id), PATH_SLOTS, segment(slot_name), PATH_RESERVATIONS]
	return await send_json(EdgegapHttp.POST, path, {"users": _users(user_ids)}, "seat reservations", cancel)


## Confirms players that connected with a reservation. Returns [code]{unknown_user_ids, slots:
## [{name, accepted_user_ids, expired_user_ids}]}[/code].
func confirm_reservations(request_id: String, user_ids: Array, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	var path := "%s/%s/%s" % [_instance_path(request_id), PATH_RESERVATIONS, PATH_CONFIRM]
	return await send_json(EdgegapHttp.POST, path, {"user_ids": user_ids}, "reservation confirmations", cancel)


static func _instance_path(request_id: String) -> String:
	return "%s/%s" % [PATH_SERVER_INSTANCES, segment(request_id)]


static func _users(user_ids: Array) -> Array:
	return user_ids.map(func(id: Variant) -> Dictionary: return {"user_id": str(id)})
