class_name EdgegapServerBrowserClient
extends Node
## Lists, filters, sorts and pages Server Browser instances, and reserves seats on them, from a
## game client.
## [codeblock]
## var browser := EdgegapServerBrowserClient.new(SB_URL, SB_CLIENT_TOKEN)
## add_child(browser)
## browser.initialize()
## browser.instances.subscribe(func(obs, _type, _message, event):
##     if event.code in ["list_retrieved", "next_page_retrieved"]:
##         show_servers(obs.current["items"])
## )
## browser.list_instances(EdgegapServerBrowserFilter.compile([EdgegapServerBrowserFilter.where("total_joinable_seats", "ge", 1)]))
##
## # quick join: let the service pick the best slot
## var reservation := await browser.reserve_seats_auto("my-scaling-policy", [player_id])
## if reservation.ok:
##     var address := EdgegapConnection.get_address(reservation.value.server, "gameport")
## [/codeblock]

const SERVICE := "SB"

var base_url: String
## Server Browser client token.
var auth_token: String
var request_timeout_seconds := 3.0

## Service health: [code]{status}[/code].
var monitor := EdgegapObservable.new(null, EdgegapServerBrowserEvents.MONITOR)
## The cached list: [code]{items: [instance], pagination: {page_size, count, next_cursor}}[/code].
var instances := EdgegapObservable.new(null, EdgegapServerBrowserEvents.INSTANCES)

var api: EdgegapServerBrowserApi = null

var _filter := ""
var _order := ""
var _limit := 20
var _lifetime := EdgegapCancelToken.new()


func _init(url := "", token := "") -> void:
	base_url = url
	auth_token = token
	name = "EdgegapServerBrowserClient"


func _exit_tree() -> void:
	dispose()


func initialize(on_monitor_update := Callable(), on_instances_update := Callable()) -> bool:
	if base_url.strip_edges().is_empty():
		EdgegapLogger.error("SB | BaseUrl not declared.")
		return false
	if auth_token.strip_edges().is_empty():
		EdgegapLogger.error("SB | AuthToken not declared.")
		return false
	if not is_inside_tree():
		EdgegapLogger.error("SB | Add the agent to the scene tree before initialize().")
		return false

	api = EdgegapServerBrowserApi.new(self, auth_token, base_url, request_timeout_seconds)
	EdgegapSdk.check_for_updates_once(self)
	EdgegapLogger.subscribe_logger(monitor, SERVICE, "Monitor")
	if on_monitor_update.is_valid():
		monitor.subscribe(on_monitor_update)
	EdgegapLogger.subscribe_logger(instances, SERVICE, "Instances")
	if on_instances_update.is_valid():
		instances.subscribe(on_instances_update)
	status()
	return true


func dispose() -> void:
	monitor.clear()
	instances.clear()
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


## Replaces the cached list with the first page of instances matching [param filter], sorted by
## [param order]. The filter, order and limit are kept for [method get_next_page] and
## [method refresh_list].
func list_instances(filter := "", order := "", limit := 20, cursor := "") -> EdgegapResult:
	_filter = filter
	_order = order
	_limit = limit
	var result := await api.list_server_instances(filter, order, limit, cursor, _lifetime)
	if result.cancelled:
		return result
	if result.ok:
		instances._update(_normalize_list(result.value), {"code": "list_retrieved"})
	else:
		instances._error({"code": "list_failed", "detail": result.error}, null)
	return result


## Appends the next page to the cached list. Fails with [code]last_page_reached[/code] on the last page.
func get_next_page() -> EdgegapResult:
	var current: Variant = instances.current
	var pagination: Variant = current.get("pagination") if current is Dictionary else null
	var cursor: Variant = pagination.get("next_cursor") if pagination is Dictionary else null
	if cursor == null or str(cursor).is_empty():
		instances._error({"code": "last_page_reached"})
		return EdgegapResult.failure(instances.error)

	var result := await api.list_server_instances(_filter, _order, _limit, str(cursor), _lifetime)
	if result.cancelled:
		return result
	if result.ok:
		var page := _normalize_list(result.value)
		var cached: Variant = instances.current
		if cached is Dictionary:
			page["items"] = cached.get("items", []) + page["items"]
		instances._update(page, {"code": "next_page_retrieved"})
	else:
		instances._error({"code": "next_page_failed", "detail": result.error}, null)
	return result


## Clears the cache and lists the first page again with the last filter, order and limit.
func refresh_list(cursor := "") -> EdgegapResult:
	instances._update(null, {"code": "cache_cleared"})
	return await list_instances(_filter, _order, _limit, cursor)


## Reserves seats for [param user_ids] in the best slot of [param policy_name], picked by the
## service. On success the cached list holds just the reserved instance, and [code]value[/code] is
## [code]{request_id, server, slot: {name}, users}[/code]: connect to [code]value.server[/code].
func reserve_seats_auto(policy_name: String, user_ids: Array) -> EdgegapResult:
	var result := await api.reserve_seats_auto(policy_name, user_ids, _lifetime)
	if result.cancelled:
		return result
	if not result.ok:
		_reservation_failed(result)
		return result
	var reservation: Dictionary = result.value
	var slot: Variant = reservation.get("slot")
	instances._update(
		{
			"items": [{
				"request_id": reservation.get("request_id"),
				"server": reservation.get("server"),
				"slots": [{"name": slot.get("name") if slot is Dictionary else null}],
			}],
			"pagination": {"page_size": 0, "count": 0, "next_cursor": null},
		},
		{"code": "reserved_instance"}
	)
	instances._notify({"code": "seats_reserved"})
	return result


## Reserves seats for [param user_ids] in one slot of the instance [param request_id].
func reserve_seats(request_id: String, slot_name: String, user_ids: Array) -> EdgegapResult:
	var result := await api.reserve_seats(request_id, slot_name, user_ids, _lifetime)
	if result.cancelled:
		return result
	if result.ok:
		instances._notify({"code": "seats_reserved"})
	else:
		_reservation_failed(result)
	return result


## Refreshes one instance in the cached list, or prepends it when it isn't cached.
func get_instance_details(request_id: String) -> EdgegapResult:
	var result := await api.get_server_instance(request_id, _lifetime)
	if result.cancelled:
		return result
	if not result.ok:
		instances._error({"code": "details_failed", "detail": result.error})
		return result

	var cached: Variant = instances.current
	var items: Array = cached.get("items", []).duplicate() if cached is Dictionary else []
	var index := -1
	for i in items.size():
		if items[i] is Dictionary and items[i].get("request_id") == request_id:
			index = i
			break
	var event := "details_retrieved"
	if index < 0:
		items.push_front(result.value)
		event = "details_prepended"
	else:
		items[index] = result.value
	var updated := {"items": items, "pagination": cached.get("pagination") if cached is Dictionary else {"page_size": 0, "count": 0, "next_cursor": null}}
	instances._update(updated, {"code": event})
	return result


func _reservation_failed(result: EdgegapResult) -> void:
	match result.status:
		404:
			instances._error({"code": "reservation_failed", "reason": "not_found"})
		409:
			instances._error({"code": "reservation_failed", "reason": "capacity_reached"})
		_:
			instances._error({"code": "reservation_failed", "reason": "error", "detail": result.error})


static func _normalize_list(value: Variant) -> Dictionary:
	var list: Dictionary = value.duplicate() if value is Dictionary else {}
	if not list.get("items") is Array:
		list["items"] = []
	if not list.get("pagination") is Dictionary:
		list["pagination"] = {"page_size": 0, "count": 0, "next_cursor": null}
	return list
