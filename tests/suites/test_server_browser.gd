extends "res://tests/test_case.gd"

const F := preload("res://addons/edgegap_sdk/server_browser/filter.gd")
const S := preload("res://addons/edgegap_sdk/server_browser/sort.gd")

const SERVER := {
	"fqdn": "abc.pr.edgegap.net",
	"public_ip": "1.2.3.4",
	"ports": {"gameport": {"internal": 7777, "external": 31000, "link": "abc.pr.edgegap.net:31000", "protocol": "UDP"}},
	"location": {"city": "Montreal"},
}


func _instance(seats := 10, metadata := {"name": "abc", "policy_name": "on-demand"}) -> Dictionary:
	return {
		"request_id": "abc", "metadata": metadata, "server": SERVER,
		"slots": [{"name": "main", "available_seats": seats, "reserved_seats": 0, "joinable_seats": seats, "metadata": {"mode": "ffa"}}],
		"total_available_seats": seats,
	}


func test_filter_and_sort_compile() -> void:
	var filter := F.compile([
		F.where("metadata.mode", F.EQ, "it's"),
		F.where("total_joinable_seats", F.GE, 2),
		F.where("metadata.ratio", F.LT, 0.5),
		F.any_of([F.is_in("metadata.location.city", ["Montreal", "Toronto"]), F.all_of([F.where("metadata.is_ranked", F.EQ, false), F.where("metadata.name", F.CONTAINS, "eu")])]),
	])
	check_eq(filter, "metadata.mode eq 'it''s' and total_joinable_seats ge 2 and metadata.ratio lt 0.5 and (metadata.location.city in ('Montreal','Toronto') or (metadata.is_ranked eq false and metadata.name contains 'eu'))", "filter")
	check_eq(S.compile([S.rank("metadata.location.city", ["Montreal", "Toronto"]), S.desc("total_joinable_seats"), S.asc("created_at")]),
		"rank(metadata.location.city, 'Montreal','Toronto'),total_joinable_seats desc,created_at asc", "sort")
	check_eq(F.where("metadata.is_ranked", F.GT, true), null, "booleans only support eq and ne")
	check_eq(F.where("seats", F.CONTAINS, 2), null, "contains is for strings")
	check_eq(F.compile([]), "", "empty filters are rejected")


func _client() -> EdgegapServerBrowserClient:
	mock.route("GET", "monitor", {"body": {"status": "HEALTHY"}})
	var client := EdgegapServerBrowserClient.new(mock.url(), "client-token")
	add_child(client)
	client.initialize()
	return client


func test_client_lists_and_pages() -> void:
	mock.route("GET", "server-instances", func(request: Dictionary) -> Dictionary:
		if request.query.get("cursor") == "page2":
			return {"body": {"items": [{"request_id": "c"}], "pagination": {"page_size": 2, "count": 1, "next_cursor": null}}}
		return {"body": {"items": [{"request_id": "a"}, {"request_id": "b"}], "pagination": {"page_size": 2, "count": 2, "next_cursor": "page2"}}})
	var client := _client()
	var codes := record(client.instances)
	var filter := F.compile([F.where("total_joinable_seats", F.GE, 1)])
	var order := S.compile([S.desc("total_joinable_seats")])
	check((await client.list_instances(filter, order, 2)).ok, "listed")
	var query: Dictionary = mock.last("GET", "server-instances").query
	check_eq(query.get("$filter"), "total_joinable_seats ge 1", "filter query")
	check_eq(query.get("$orderby"), "total_joinable_seats desc", "order query")
	check_eq(query.get("limit"), "2", "limit")

	check((await client.get_next_page()).ok, "next page")
	check_eq(client.instances.current["items"].map(func(i: Dictionary) -> String: return i.request_id), ["a", "b", "c"], "pages are appended")
	check_eq(mock.last("GET", "server-instances").query.get("$filter"), "total_joinable_seats ge 1", "next page keeps the filter")
	check(not (await client.get_next_page()).ok, "no page after the last")
	check_eq(codes, ["list_retrieved", "next_page_retrieved", "last_page_reached"], "events")

	await client.refresh_list()
	check_eq(client.instances.current["items"].size(), 2, "refresh lists the first page again")
	check_eq(codes.slice(3), ["cache_cleared", "list_retrieved"], "refresh events")


func test_client_reservations_and_details() -> void:
	mock.route("POST", "server-instances/reservations", {"status": 201, "body": {"request_id": "abc", "server": SERVER, "slot": {"name": "main"}, "users": [{"user_id": "p1"}]}})
	mock.route("POST", "server-instances/full/slots/main/reservations", {"status": 409, "body": {"message": "full"}})
	mock.route("GET", "server-instances/abc", {"body": _instance()})
	var client := _client()
	var codes := record(client.instances)

	var reservation := await client.reserve_seats_auto("on-demand", ["p1"])
	check(reservation.ok, "auto reservation: %s" % reservation)
	check_eq(mock.last("POST", "server-instances/reservations").json, {"policy_name": "on-demand", "users": [{"user_id": "p1"}]}, "auto reservation body")
	check_eq(client.instances.current["items"][0].request_id, "abc", "reserved instance is cached")
	check_eq(EdgegapConnection.get_address(reservation.value.server, "gameport").port, 31000, "connect to the reserved server")

	var full := await client.reserve_seats("full", "main", ["p2"])
	check(not full.ok and full.status == 409, "full slot")
	check(client.instances.error.contains("reached capacity"), "capacity message: %s" % client.instances.error)

	check((await client.get_instance_details("abc")).ok, "details")
	check_eq(client.instances.current["items"].size(), 1, "cached instance is replaced, not duplicated")
	check_eq(client.instances.current["items"][0].total_available_seats, 10, "details stored")
	check_eq(codes, ["reserved_instance", "seats_reserved", "reservation_failed", "details_retrieved"], "events")


func _server(mode := EdgegapServerBrowserServer.UpdateMode.HEARTBEAT) -> EdgegapServerBrowserServer:
	mock.route("GET", "monitor", {"body": {"status": "HEALTHY"}})
	var server := EdgegapServerBrowserServer.new(mock.url(), "server-token")
	server.heartbeat_interval_seconds = 0.1
	server.request_timeout_seconds = 5.0
	server.update_mode = mode
	add_child(server)
	server.initialize()
	return server


func _route_server_instance(seats := [10]) -> void:
	mock.route("POST", "server-instances", func(request: Dictionary) -> Dictionary:
		var created: Dictionary = request.json.duplicate(true)
		created.slots[0].reserved_seats = 0
		created.slots[0].joinable_seats = created.slots[0].available_seats
		return {"status": 201, "body": created})
	mock.route("POST", "server-instances/abc/keep-alive", {"body": {"expires_at": "2026-01-01T00:00:00Z"}})
	mock.route("GET", "server-instances/abc", func(_r: Dictionary) -> Dictionary: return {"body": _instance(seats[0])})
	mock.route("PATCH", "server-instances/abc/slots/main", func(request: Dictionary) -> Dictionary:
		seats[0] = int(request.json.available_seats)
		return {"body": {"name": "main", "available_seats": seats[0], "reserved_seats": 0, "joinable_seats": seats[0], "metadata": request.json.get("metadata", {})}})
	mock.route("POST", "server-instances/abc/reservations/confirm", func(request: Dictionary) -> Dictionary:
		return {"body": {"unknown_user_ids": [], "slots": [{"name": "main", "accepted_user_ids": request.json.user_ids, "expired_user_ids": []}]}})
	mock.route("DELETE", "server-instances/abc", {"status": 204, "body": ""})


func test_instance_from_deployment() -> void:
	var deployment := EdgegapDeploymentEnvironment.from_env({
		"ARBITRIUM_REQUEST_ID": "abc", "ARBITRIUM_PUBLIC_IP": "1.2.3.4",
		"ARBITRIUM_PORTS_MAPPING": '{"ports":{"gameport":{"name":"GamePort","internal":7777,"external":31000,"protocol":"UDP"}}}',
	})
	var request := EdgegapServerBrowserServer._instance_request(
		EdgegapServerBrowserServer.instance_from_deployment(deployment, {"name": "abc"}, [{"name": "main", "available_seats": 10}])
	)
	check_eq(request.keys(), ["request_id", "metadata", "server", "slots"], "only fields the create endpoint accepts")
	check_eq(request.server.ports.gameport, {"internal": 7777, "external": 31000, "link": "abc.pr.edgegap.net:31000", "protocol": "UDP"}, "port without extra keys")
	check_eq(request.slots, [{"name": "main", "available_seats": 10, "metadata": {}}], "slots")


func test_server_heartbeat_confirmations_and_slots() -> void:
	var seats := [10]
	_route_server_instance(seats)
	var server := _server()
	var codes := record(server.instance)
	var result := await server.discover_instance(_instance())
	check(result.ok, "discovered: %s" % result)
	var create_keys: Array = mock.last("POST", "server-instances").json.keys()
	create_keys.sort()
	check_eq(create_keys, ["metadata", "request_id", "server", "slots"], "create body has only accepted fields")

	server.confirm_reservation("p1")
	server.confirm_reservation("p2")
	server.confirm_reservation("p2")
	check_eq(server.pending_count(), 2, "duplicates are ignored")
	check(await wait_until(func() -> bool: return seats[0] == 8), "confirmed seats are taken with the next heartbeat")
	check_eq(mock.last("POST", "server-instances/abc/reservations/confirm").json, {"user_ids": ["p1", "p2"]}, "confirm body")
	check_eq(mock.count("PATCH", "server-instances/abc/slots/main"), 1, "one slot update for both players")
	check(await wait_until(func() -> bool: return server.instance.current.slots[0].available_seats == 8), "instance state updated")

	check(server.update_slot("main", 1, {"mode": "tdm"}), "free a seat")
	check(not server.update_slot("missing", 1), "unknown slot")
	check(not server.update_slot("main", -100), "not enough seats")
	check(await wait_until(func() -> bool: return seats[0] == 9), "freed seat sent")
	check_eq(mock.last("PATCH", "server-instances/abc/slots/main").json, {"available_seats": 9.0, "metadata": {"mode": "tdm"}}, "slot body merges metadata")

	server.update_instance({"name": "renamed", "policy_name": null})
	mock.route("PATCH", "server-instances/abc", func(request: Dictionary) -> Dictionary: return {"body": _instance(seats[0], request.json.metadata)})
	check(await wait_until(func() -> bool: return mock.count("PATCH", "server-instances/abc") == 1), "instance metadata sent")
	check_eq(mock.last("PATCH", "server-instances/abc").json, {"metadata": {"name": "renamed", "policy_name": "on-demand"}}, "null keys keep stored values")
	check(codes.has("heartbeat_ok") and codes.has("slot_updated") and codes.has("instance_updated"), "events: %s" % [codes])

	var deleted := await server.delete_instance()
	check(deleted.ok and server.instance.current == null, "deleted")
	var heartbeats: int = mock.count("POST", "server-instances/abc/keep-alive")
	await wait_seconds(0.3)
	check_eq(mock.count("POST", "server-instances/abc/keep-alive"), heartbeats, "no heartbeat after delete")


func test_server_rediscovers_with_pending_updates() -> void:
	var seats := [10]
	_route_server_instance(seats)
	var server := _server()
	server.heartbeat_interval_seconds = 0.3
	await server.discover_instance(_instance())
	mock.route("POST", "server-instances/abc/keep-alive", {"status": 404, "body": {"message": "expired"}})
	server.update_slot("main", -3)
	check(await wait_until(func() -> bool: return mock.count("POST", "server-instances") == 2), "rediscovered after a 404 heartbeat")
	check_eq(mock.last("POST", "server-instances").json.slots[0].available_seats, 7, "pending seat changes applied")
	check_eq(server.pending_count(), 0, "applied updates leave the queue")


func test_server_greedy_mode() -> void:
	var seats := [10]
	_route_server_instance(seats)
	var server := _server(EdgegapServerBrowserServer.UpdateMode.GREEDY)
	server.heartbeat_interval_seconds = 60.0
	await server.discover_instance(_instance())
	server.confirm_reservation("p1")
	check(await wait_until(func() -> bool: return seats[0] == 9, 1.0), "greedy mode sends right away")
	check_eq(mock.count("POST", "server-instances/abc/keep-alive"), 0, "without waiting for a heartbeat")


func test_server_heartbeat_failures_delete_instance() -> void:
	_route_server_instance()
	mock.route("POST", "server-instances/abc/keep-alive", {"status": 400, "body": "bad"})
	var server := _server()
	server.heartbeat_interval_seconds = 0.05
	server.heartbeat_max_consecutive_errors = 2
	await server.discover_instance(_instance())
	check(await wait_until(func() -> bool: return server.instance.current == null), "deleted after repeated heartbeat failures")
	check_eq(mock.count("DELETE", "server-instances/abc"), 1, "deleted on the service")
