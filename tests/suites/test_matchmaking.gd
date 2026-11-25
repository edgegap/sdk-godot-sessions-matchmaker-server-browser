extends "res://tests/test_case.gd"

const ASSIGNMENT := {
	"fqdn": "abc.pr.edgegap.net",
	"public_ip": "1.2.3.4",
	"ports": {"gameport": {"internal": 7777, "external": 31000, "link": "abc.pr.edgegap.net:31000", "protocol": "UDP"}},
	"location": {"city": "Montreal"},
}


func _member(status: Variant, assignment: Variant = null) -> Dictionary:
	return {"member_id": "m1", "group_id": "g1", "is_ready": true, "status": status, "ticket_id": "t1", "assignment": assignment, "team_id": null}


func _group_agent() -> EdgegapGroupAgent:
	mock.route("GET", "monitor", {"body": {"status": "HEALTHY", "message": "", "healthy_components": 3, "unhealthy_components": 0}})
	var agent := EdgegapGroupAgent.new(mock.url(), "client-token")
	agent.polling_backoff_seconds = 0.03
	agent.remove_group_seconds = 0.2
	agent.request_timeout_seconds = 1.0
	add_child(agent)
	agent.initialize()
	return agent


## Member polls return SEARCHING twice, then HOST_ASSIGNED.
func _route_matchmaking(polls_before_assignment := 2) -> void:
	var polls := [0]
	mock.route("POST", "groups", {"status": 201, "body": _member("SEARCHING")})
	mock.route("GET", "groups/g1/members/m1", func(_r: Dictionary) -> Dictionary:
		polls[0] += 1
		return {"body": _member("HOST_ASSIGNED", ASSIGNMENT) if polls[0] > polls_before_assignment else _member("SEARCHING")})
	mock.route("DELETE", "groups/g1", {"status": 204, "body": ""})


func test_monitor_status() -> void:
	var agent := _group_agent()
	check(await wait_until(func() -> bool: return agent.monitor.current != null), "monitor received")
	check_eq(agent.monitor.current.status, "HEALTHY", "status")


func test_create_group_until_assigned() -> void:
	_route_matchmaking()
	var agent := _group_agent()
	var codes := record(agent.group)
	agent.create_group({"profile": "casual", "attributes": {"beacons": {"Montreal": 12.5}}, "is_ready": true})
	var result := await agent.next_assignment()
	check(result.ok, "assigned: %s" % result)
	check_eq(result.value.fqdn, "abc.pr.edgegap.net", "assignment")
	check(agent.is_owner, "owner of a created group")
	check_eq(codes, ["created", "updated"], "events")
	check_eq(mock.last("POST", "groups").json, {"profile": "casual", "attributes": {"beacons": {"Montreal": 12.5}}, "is_ready": true}, "request body is the API payload")
	check_eq(mock.last("POST", "groups").headers.get("authorization"), "client-token", "token")

	check(await wait_until(func() -> bool: return agent.group.current == null, 1.0), "finished group is removed")
	check_eq(codes, ["created", "updated", "removed"], "removed after remove_group_seconds")
	var polls: int = mock.count("GET", "groups/g1/members/m1")
	await wait_seconds(0.15)
	check_eq(mock.count("GET", "groups/g1/members/m1"), polls, "polling stopped after HOST_ASSIGNED")


func test_conflict_without_abandon() -> void:
	_route_matchmaking(1000)
	var agent := _group_agent()
	agent.create_group({"profile": "casual", "attributes": {}, "is_ready": true})
	check(await wait_until(func() -> bool: return agent.group.current != null), "created")
	var codes := record(agent.group)
	agent.create_group({"profile": "casual", "attributes": {}, "is_ready": true})
	check_eq(codes, ["conflict"], "conflict")
	check_eq(mock.count("POST", "groups"), 1, "no second group")

	agent.create_group({"profile": "casual", "attributes": {}, "is_ready": true}, true)
	check(await wait_until(func() -> bool: return codes.has("created")), "abandon replaces the group")
	check_eq(codes.slice(0, 3), ["conflict", "abandoned", "created"], "abandoned, then created")
	check_eq(mock.count("DELETE", "groups/g1"), 1, "owner deletes the group")


func test_stop_matchmaking_rejects_next_assignment() -> void:
	_route_matchmaking(1000)
	var agent := _group_agent()
	agent.create_group({"profile": "casual", "attributes": {}, "is_ready": true})
	check(await wait_until(func() -> bool: return agent.group.current != null), "created")
	get_tree().create_timer(0.1).timeout.connect(agent.stop_matchmaking)
	var result := await agent.next_assignment()
	check(not result.ok and result.cancelled, "stopping cancels the wait: %s" % result)
	check(await wait_until(func() -> bool: return agent.group.current == null), "group abandoned")
	var polls: int = mock.count("GET", "groups/g1/members/m1")
	await wait_seconds(0.15)
	check_eq(mock.count("GET", "groups/g1/members/m1"), polls, "polling stopped")
	check(not (await agent.next_assignment()).ok, "no matchmaking in progress")


func test_stop_after_match_found_keeps_polling() -> void:
	_route_matchmaking(4)
	mock.route("DELETE", "groups/g1", {"status": 409, "body": {"message": "match found"}})
	var agent := _group_agent()
	var codes := record(agent.group)
	agent.create_group({"profile": "casual", "attributes": {}, "is_ready": true})
	check(await wait_until(func() -> bool: return agent.group.current != null), "created")
	agent.stop_matchmaking()
	var result := await agent.next_assignment()
	check(result.ok, "still assigned after a refused abandon: %s" % result)
	check(codes.has("abandon_failed"), "abandon_failed (match_found): %s" % [codes])


func test_join_group_not_found() -> void:
	mock.route("POST", "groups/missing/members", {"status": 404, "body": {"message": "not found"}})
	var agent := _group_agent()
	agent.join_group({"profile": "casual", "attributes": {}, "is_ready": false}, "missing")
	var result := await agent.next_assignment()
	check(not result.ok and result.event.get("code") == "not_found", "fails with not_found: %s" % result)
	check(not agent.is_owner, "members aren't owners")


func test_set_ready_and_member_leaves() -> void:
	mock.route("POST", "groups/g1/members", {"status": 201, "body": _member("SEARCHING")})
	mock.route("GET", "groups/g1/members/m1", {"body": _member("SEARCHING")})
	mock.route("PATCH", "groups/g1/members/m1", {"body": _member("SEARCHING")})
	mock.route("DELETE", "groups/g1/members/m1", {"status": 204, "body": ""})
	var agent := _group_agent()
	var codes := record(agent.group)
	agent.join_group({"profile": "casual", "attributes": {}, "is_ready": false}, "g1")
	check(await wait_until(func() -> bool: return codes.has("joined")), "joined")
	agent.set_ready(true)
	check(await wait_until(func() -> bool: return codes.has("member_updated")), "member updated")
	check_eq(mock.last("PATCH", "groups/g1/members/m1").json, {"is_ready": true}, "ready body")
	agent.stop_matchmaking()
	check(await wait_until(func() -> bool: return codes.has("abandoned")), "member left")
	check_eq(mock.count("DELETE", "groups/g1"), 0, "members don't delete the group")


func test_polling_retries_server_errors_then_fails() -> void:
	mock.route("POST", "groups", {"status": 201, "body": _member("SEARCHING")})
	mock.route("GET", "groups/g1/members/m1", {"status": 500, "body": "down"})
	mock.route("DELETE", "groups/g1", {"status": 204, "body": ""})
	var agent := _group_agent()
	agent.max_consecutive_polling_errors = 2
	agent.request_timeout_seconds = 0.5
	agent.create_group({"profile": "casual", "attributes": {}, "is_ready": true})
	agent.api.http.timeout_seconds = 0.5
	var result := await agent.next_assignment()
	check(not result.ok and result.event.get("reason") == "max_retries", "polling_failed max_retries: %s" % result)


func test_polling_stops_on_client_error() -> void:
	mock.route("POST", "groups", {"status": 201, "body": _member("SEARCHING")})
	mock.route("GET", "groups/g1/members/m1", {"status": 403, "body": "forbidden"})
	mock.route("DELETE", "groups/g1", {"status": 204, "body": ""})
	var agent := _group_agent()
	agent.create_group({"profile": "casual", "attributes": {}, "is_ready": true})
	var result := await agent.next_assignment()
	check(not result.ok and result.event.get("reason") == "error", "polling_failed error: %s" % result)
	check_eq(mock.count("GET", "groups/g1/members/m1"), 1, "no retry on 403")
	check(await wait_until(func() -> bool: return mock.count("DELETE", "groups/g1") == 1), "group abandoned")


func test_save_and_resume_group() -> void:
	_route_matchmaking(0)
	var path := "user://edgegap_test_group.json"
	var agent := _group_agent()
	agent.resume_matchmaking(_member("SEARCHING"))
	check(await wait_until(func() -> bool: return agent.group.current != null), "resumed")
	check(agent.save_group(path), "saved")
	var saved := EdgegapGroupAgent.load_group(path)
	check_eq(saved.get("group_id"), "g1", "loaded")
	var result := await agent.next_assignment()
	check(result.ok, "resumed group polled until assigned: %s" % result)
	await wait_until(func() -> bool: return agent.group.current == null)
	agent.save_group(path)
	check(not FileAccess.file_exists(path), "saving no group deletes the file")


func test_resumed_owner_still_deletes_group() -> void:
	_route_matchmaking(1000)
	mock.route("DELETE", "groups/g1/members/m1", {"status": 409, "body": ""})
	var path := "user://edgegap_test_owner.json"
	var agent := _group_agent()
	agent.create_group({"profile": "casual", "attributes": {}, "is_ready": true})
	check(await wait_until(func() -> bool: return agent.group.current != null), "created")
	check(agent.save_group(path), "saved")
	agent.dispose()
	agent.queue_free()

	var saved := EdgegapGroupAgent.load_group(path)
	check_eq(saved.get("is_owner"), true, "ownership saved")
	var resumed := _group_agent()
	resumed.resume_matchmaking(saved)
	check(await wait_until(func() -> bool: return resumed.group.current != null), "resumed")
	check(resumed.is_owner, "ownership restored")
	check(not resumed.group.current.has("is_owner"), "is_owner kept out of the group")
	resumed.stop_matchmaking()
	check(await wait_until(func() -> bool: return resumed.group.current == null), "stopped")
	check_eq(mock.count("DELETE", "groups/g1"), 1, "resumed owner deletes the group")
	check_eq(mock.count("DELETE", "groups/g1/members/m1"), 0, "doesn't leave as a member")
	resumed.save_group(path)


func test_resumed_group_without_owner_flag_is_member() -> void:
	_route_matchmaking(1000)
	mock.route("DELETE", "groups/g1/members/m1", {"status": 204, "body": ""})
	var agent := _group_agent()
	agent.resume_matchmaking(_member("SEARCHING"))
	check(await wait_until(func() -> bool: return agent.group.current != null), "resumed")
	check(not agent.is_owner, "member by default")
	agent.stop_matchmaking()
	check(await wait_until(func() -> bool: return agent.group.current == null), "left")
	check_eq(mock.count("DELETE", "groups/g1/members/m1"), 1, "member leaves")


func test_dispose_cancels_everything() -> void:
	_route_matchmaking(1000)
	var agent := _group_agent()
	agent.create_group({"profile": "casual", "attributes": {}, "is_ready": true})
	check(await wait_until(func() -> bool: return agent.group.current != null), "created")
	var waiting := agent.next_assignment
	var results: Array = []
	(func() -> void: results.append(await waiting.call())).call()
	agent.queue_free()
	check(await wait_until(func() -> bool: return not results.is_empty()), "waiters resolve when the agent is freed")
	check(results[0].cancelled, "cancelled")
	var polls: int = mock.count("GET", "groups/g1/members/m1")
	await wait_seconds(0.15)
	check_eq(mock.count("GET", "groups/g1/members/m1"), polls, "no polling after free")


func _server_agent(team_size: int, tickets: Dictionary) -> EdgegapServerAgent:
	mock.route("GET", "monitor", {"body": {"status": "HEALTHY"}})
	var agent := EdgegapServerAgent.new(mock.url(), "server-token", "casual", {"assignment": {"request_id": "abc"}}, team_size)
	agent.polling_backoff_seconds = 0.03
	agent.connection_grace_period_seconds = 5.0
	add_child(agent)
	agent.initialize(tickets)
	return agent


func test_backfill_fills_seats_and_assigns() -> void:
	var created := [0]
	var assigned_polls := [0]
	# later routes take priority, so the catch-all goes first
	mock.route("GET", "backfills/b[0-9]+", {"body": {"status": "SEARCHING"}})
	mock.route("DELETE", "backfills/b[0-9]+", {"status": 204, "body": ""})
	mock.route("POST", "backfills", func(_r: Dictionary) -> Dictionary:
		created[0] += 1
		return {"status": 201, "body": {"id": "b%d" % created[0], "profile": "casual", "tickets": {}, "status": "SEARCHING"}})
	mock.route("GET", "backfills/b1", func(_r: Dictionary) -> Dictionary:
		assigned_polls[0] += 1
		if assigned_polls[0] < 2:
			return {"body": {"id": "b1", "status": "SEARCHING"}}
		return {"body": {"id": "b1", "status": "ASSIGNED", "assigned_ticket": {"id": "t9", "group_id": "g9", "player_ip": "5.6.7.8", "attributes": {}, "team_id": "x"}}})

	var agent := _server_agent(3, {"t1": {"id": "t1", "group_id": "g1", "player_ip": "1.1.1.1", "attributes": {}}})
	var codes := record(agent.backfills)
	agent.add_backfills()
	check(await wait_until(func() -> bool: return agent.backfills.current.size() == 2), "2 backfills for 2 empty seats")
	check_eq(mock.last("POST", "backfills").json.tickets.keys(), ["t1"], "backfill carries the assigned tickets")
	check_eq(mock.last("POST", "backfills").json.attributes, {"assignment": {"request_id": "abc"}}, "assignment attribute")

	var ticket := await agent.next_assigned_ticket()
	check(ticket.ok and ticket.value.id == "t9", "next assigned ticket: %s" % ticket)
	check(agent.assignments.has("t9"), "assigned ticket is a seat")
	check(not agent.assignments.t9.has("team_id"), "assignments drop team_id")
	check_eq(agent.player_connected("t9").get("id"), "t9", "player connected")
	check_eq(agent.player_connected("nobody"), {}, "unknown tickets are rejected")
	check(codes.has("assigned") and codes.has("removed"), "assigned, then removed: %s" % [codes])

	check(agent.abandon_player("t1"), "abandon a player")
	check(await wait_until(func() -> bool: return created[0] == 3), "a backfill replaces the abandoned player")
	await agent.abandon_all_backfills()
	check_eq(agent.backfills.current, {}, "every backfill deleted")
	check(mock.count("DELETE", "backfills/b[0-9]+") >= 2, "deleted on the matchmaker")


func test_backfill_grace_period() -> void:
	mock.route("POST", "backfills", {"status": 201, "body": {"id": "b1", "status": "SEARCHING"}})
	mock.route("GET", "backfills/b1", {"body": {"id": "b1", "status": "SEARCHING"}})
	var agent := EdgegapServerAgent.new(mock.url(), "server-token", "casual", {}, -1)
	agent.connection_grace_period_seconds = 0.1
	add_child(agent)
	agent.initialize({"t1": {"id": "t1"}, "t2": {"id": "t2"}})
	agent.player_connected("t1")
	await wait_seconds(0.25)
	check_eq(agent.assignments.keys(), ["t1"], "players that never connected lose their seat")


func test_backfill_is_disabled_by_default() -> void:
	mock.route("POST", "backfills", {"status": 201, "body": {"id": "b1", "status": "SEARCHING"}})
	mock.route("GET", "backfills/b1", {"body": {"id": "b1", "status": "SEARCHING"}})
	mock.route("DELETE", "backfills/b1", {"status": 204, "body": ""})
	var agent := _server_agent(3, {"t1": {"id": "t1"}, "t2": {"id": "t2"}})
	check(not agent.backfill_enabled, "disabled by default")
	check_eq(agent.player_connected("t1").get("id"), "t1", "match tickets are tracked without backfill")
	check(agent.abandon_player("t2"), "abandon a player")
	await wait_seconds(0.1)
	check_eq(mock.count("POST", "backfills"), 0, "no backfill while disabled")

	agent.add_backfills()
	check(agent.backfill_enabled, "add_backfills enables backfill")
	check(await wait_until(func() -> bool: return mock.count("POST", "backfills") >= 1), "backfill created once enabled")
	await agent.abandon_all_backfills()
	check(not agent.backfill_enabled, "abandon_all_backfills disables backfill")
	var posts: int = mock.count("POST", "backfills")
	check(agent.abandon_player("t1"), "abandon after stopping")
	await wait_seconds(0.1)
	check_eq(mock.count("POST", "backfills"), posts, "seats aren't refilled after abandon_all_backfills")
