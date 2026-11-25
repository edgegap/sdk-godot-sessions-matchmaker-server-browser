extends "res://tests/test_case.gd"


func test_cancel_token_cancels_children() -> void:
	var parent := EdgegapCancelToken.new()
	var child := parent.child()
	var grandchild := child.child()
	var sibling := parent.child()
	sibling.cancel()
	check(not parent.is_cancelled(), "cancelling a child leaves the parent")
	check_eq(parent._children.size(), 1, "cancelled child is removed from its parent")
	parent.cancel()
	check(child.is_cancelled() and grandchild.is_cancelled(), "children are cancelled with their parent")
	check(parent.child().is_cancelled(), "a child of a cancelled token starts cancelled")


func test_cancel_token_any() -> void:
	var a := EdgegapCancelToken.new()
	var b := EdgegapCancelToken.new()
	var combined := EdgegapCancelToken.any([a, null, b])
	check(not combined.is_cancelled(), "starts active")
	b.cancel()
	check(combined.is_cancelled(), "cancelled with any source")
	check(EdgegapCancelToken.any([EdgegapCancelToken.ended()]).is_cancelled(), "starts cancelled when a source is")


func test_timers_wait_and_cancel() -> void:
	var token := EdgegapCancelToken.new()
	check(await EdgegapTimers.wait(self, 0.02, token), "elapses")
	get_tree().create_timer(0.02).timeout.connect(token.cancel)
	check(not await EdgegapTimers.wait(self, 5.0, token), "cancelled early")
	check_eq(get_children().filter(func(n: Node) -> bool: return n is Timer).size(), 0, "timers are freed")


func test_jitter_range() -> void:
	for i in 100:
		var value := EdgegapTimers.jitter(10.0)
		if not check(value >= 8.0 and value <= 12.0, "jitter within ±20%%, got %s" % value):
			return
		value = EdgegapTimers.jitter(10.0, 0.8, 1.0)
		if not check(value >= 8.0 and value <= 10.0, "heartbeat jitter never above base, got %s" % value):
			return


func test_observable_replaces_and_freezes_state() -> void:
	var observable := EdgegapObservable.new(null, {"updated": func(e: Dictionary) -> String: return "updated [%s]" % e.status})
	var calls: Array = []
	var unsubscribe := observable.subscribe(func(o: EdgegapObservable, type: int, message: String, event: Dictionary) -> void:
		calls.append([type, message, event.code]))
	var first := {"status": "SEARCHING", "nested": {"a": 1}}
	observable._update(first, {"code": "updated", "status": "SEARCHING"})
	observable._update({"status": "HOST_ASSIGNED"}, {"code": "updated", "status": "HOST_ASSIGNED"})
	check_eq(calls, [[EdgegapObservable.ActionType.UPDATE, "updated [SEARCHING]", "updated"], [EdgegapObservable.ActionType.UPDATE, "updated [HOST_ASSIGNED]", "updated"]])
	check_eq(observable.previous.status, "SEARCHING", "previous")
	check(observable.previous.is_read_only() and observable.previous.nested.is_read_only(), "state is read-only, recursively")
	var copy: Dictionary = observable.current.duplicate(true)
	copy.status = "CHANGED"
	check(not copy.is_read_only(), "duplicates are writable")
	check_eq(observable.current.status, "HOST_ASSIGNED", "copies don't change state")

	observable._error({"code": "failed", "detail": "HTTP 500"}, null)
	check_eq(observable.error, "failed\nHTTP 500", "error message has detail")
	check_eq(observable.current, null, "error can clear state")
	unsubscribe.call()
	observable._notify({"code": "ignored"})
	check_eq(calls.size(), 3, "unsubscribed")


func test_http_retries_server_errors() -> void:
	var attempts := [0]
	mock.route("GET", "flaky", func(_r: Dictionary) -> Dictionary:
		attempts[0] += 1
		return {"status": 503, "body": "busy"} if attempts[0] < 3 else {"status": 200, "body": {"ok": true}})
	var http := EdgegapHttp.new(self, 2.0)
	var retry := EdgegapHttp.Retry.new(3, func() -> float: return 0.01)
	var response := await http.request(EdgegapHttp.GET, mock.url() + "/flaky", "token abc", "", retry)
	check(response.ok, "succeeds after retries: %s" % response)
	check_eq(attempts[0], 3, "attempts")
	check_eq(mock.last("GET", "flaky").headers.get("authorization"), "token abc", "sends the token as-is")


func test_http_does_not_retry_client_errors() -> void:
	mock.route("POST", "bad", {"status": 400, "body": {"message": "bad request"}})
	var http := EdgegapHttp.new(self, 2.0)
	var response := await http.request(EdgegapHttp.POST, mock.url() + "/bad", "t", "{}", EdgegapHttp.Retry.new(3, func() -> float: return 0.01))
	check_eq(response.status, 400, "status")
	check(response.error.begins_with("HTTP 400:") and response.error.contains("bad request"), "error has status and body: %s" % response.error)
	check_eq(mock.count("POST", "bad"), 1, "no retry")


func test_http_honours_retry_after() -> void:
	var attempts := [0]
	mock.route("GET", "limited", func(_r: Dictionary) -> Dictionary:
		attempts[0] += 1
		return {"status": 429, "headers": {"Retry-After": "0.3"}} if attempts[0] == 1 else {"status": 200, "body": {}})
	var http := EdgegapHttp.new(self, 2.0)
	var started := Time.get_ticks_msec()
	var response := await http.request(EdgegapHttp.GET, mock.url() + "/limited", "t", "", EdgegapHttp.Retry.new(3, func() -> float: return 0.01))
	var elapsed := (Time.get_ticks_msec() - started) / 1000.0
	check(response.ok, "succeeds")
	check(elapsed >= 0.3 and elapsed < 1.5, "waited Retry-After (0.3-0.36s), took %s" % elapsed)
	check_eq(EdgegapHttp.parse_retry_after(" 2 "), 2.0, "seconds")
	check_eq(EdgegapHttp.parse_retry_after("soon"), 0.0, "invalid")
	check(EdgegapHttp.parse_retry_after("Wed, 21 Oct 2015 07:28:00 GMT") == 0.0, "past date")


func test_http_timeout_and_cancel() -> void:
	mock.route("GET", "hang", {"hang": true})
	var http := EdgegapHttp.new(self, 0.2)
	var response := await http.request(EdgegapHttp.GET, mock.url() + "/hang", "t", "", EdgegapHttp.Retry.new(0))
	check_eq(response.status, 0, "timeout is status 0")
	check(response.error.contains("Request timeout"), "timeout message: %s" % response.error)

	var token := EdgegapCancelToken.new()
	get_tree().create_timer(0.05).timeout.connect(token.cancel)
	var cancelled := await EdgegapHttp.new(self, 5.0).request(EdgegapHttp.GET, mock.url() + "/hang", "t", "", null, token)
	check(cancelled.cancelled, "cancelled")
	await get_tree().process_frame
	check_eq(get_children().filter(func(n: Node) -> bool: return n is HTTPRequest).size(), 0, "request nodes are freed")


func test_deployment_environment() -> void:
	var env := {
		"ARBITRIUM_REQUEST_ID": "abc123",
		"ARBITRIUM_PUBLIC_IP": "1.2.3.4",
		"ARBITRIUM_DEPLOYMENT_TAGS": "a,b",
		"ARBITRIUM_DEPLOYMENT_VCPU_UNITS": "1536",
		"ARBITRIUM_DEPLOYMENT_MEMORY_MB": "-5",
		"ARBITRIUM_BEACON_ENABLED": "true",
		"ARBITRIUM_DELETE_URL": "https://api/self-stop",
		"ARBITRIUM_DELETE_TOKEN": "secret",
		"ARBITRIUM_DEPLOYMENT_LOCATION": '{"city":"Montreal","country":"Canada"}',
		"ARBITRIUM_PORTS_MAPPING": '{"ports":{"gameport":{"name":"gameport","internal":7777,"external":31504,"protocol":"UDP"}}}',
	}
	var d := EdgegapDeploymentEnvironment.from_env(env)
	check(d.is_deployment(), "in a deployment")
	check_eq(d.fqdn, "abc123.pr.edgegap.net", "fqdn")
	check_eq(d.tags, PackedStringArray(["a", "b"]), "tags")
	check_eq(d.deployment_vcpu_units, 1536, "uint")
	check_eq(d.deployment_memory_mb, 0, "malformed uint falls back to 0")
	check(d.private_beacon_enabled, "bool")
	check_eq(d.location.city, "Montreal", "location")
	check_eq(d.port_mapping.gameport.link, "abc123.pr.edgegap.net:31504", "link filled in")
	check_eq(typeof(d.port_mapping.gameport.external), TYPE_INT, "ports are ints")
	var dto := d.to_deployment_dto()
	check_eq(dto.ports.gameport.keys(), ["internal", "external", "link", "protocol"], "dto ports keep API fields only")

	var empty := EdgegapDeploymentEnvironment.from_env({})
	check(not empty.is_deployment() and empty.fqdn.is_empty() and empty.port_mapping.is_empty(), "missing variables give empty values")


func test_self_stop() -> void:
	mock.route("DELETE", "self-stop/abc", {"status": 200, "body": {}})
	var d := EdgegapDeploymentEnvironment.from_env({"ARBITRIUM_REQUEST_ID": "abc", "ARBITRIUM_DELETE_URL": mock.url() + "/self-stop/abc", "ARBITRIUM_DELETE_TOKEN": "tok"})
	var result := await d.self_stop(self)
	check(result.ok, "stops: %s" % result)
	check_eq(mock.last("DELETE", "self-stop/abc").headers.get("authorization"), "tok", "uses the delete token")
	check(not (await EdgegapDeploymentEnvironment.from_env({}).self_stop(self)).ok, "fails outside a deployment")


func test_match_environment() -> void:
	var m := EdgegapMatchEnvironment.from_env({
		"MM_MATCH_PROFILE": "casual",
		"MM_MATCH_ID": "match-1",
		"MM_TICKET_IDS": '["t1","t2"]',
		"MM_TICKET_t1": '{"id":"t1","group_id":"g1","attributes":{"beacons":{}}}',
		"MM_TICKET_t2": '{"id":"t2","group_id":"g1"}',
		"MM_TICKET_broken": "{",
		"MM_GROUPS": '{"g1":["t1","t2"]}',
		"MM_EQUALITY": '{"mode":"ffa"}',
	})
	check_eq(m.match_profile, "casual", "profile")
	check_eq(m.ticket_ids, PackedStringArray(["t1", "t2"]), "ticket ids")
	check_eq(m.tickets.keys().size(), 2, "tickets, malformed skipped")
	check_eq(m.tickets.t1.group_id, "g1", "ticket")
	check_eq(m.groups.g1, ["t1", "t2"], "groups")
	check_eq(m.equality.mode, "ffa", "equality")
	check_eq(m.teams, {}, "missing is empty")


func test_connection_urls() -> void:
	var deployment := {
		"fqdn": "abc.pr.edgegap.net",
		"public_ip": "1.2.3.4",
		"ports": {
			"web": {"external": 30000.0, "link": "abc.pr.edgegap.net:30000", "protocol": "Websocket"},
			"secure": {"external": 30001, "link": "abc.pr.edgegap.net:30001", "protocol": "WSS"},
			"game": {"external": 30002.0, "link": "abc.pr.edgegap.net:30002", "protocol": "UDP"},
		},
	}
	check_eq(EdgegapConnection.get_url(deployment, "web"), "wss://abc.pr.edgegap.net:30000", "WS defaults to TLS")
	check_eq(EdgegapConnection.get_url(deployment, "web", false), "ws://abc.pr.edgegap.net:30000", "tls false")
	check_eq(EdgegapConnection.get_url(deployment, "secure", false), "wss://abc.pr.edgegap.net:30001", "WSS is always TLS")
	check_eq(EdgegapConnection.get_url(deployment, "game"), "", "UDP has no URL")
	check_eq(EdgegapConnection.get_url(deployment, "missing"), "", "missing port")
	var address := EdgegapConnection.get_address(deployment, "game")
	check_eq(address, {"host": "abc.pr.edgegap.net", "ip": "1.2.3.4", "port": 30002, "protocol": "UDP", "link": "abc.pr.edgegap.net:30002"}, "address")


func test_ping_udp_echo_and_tcp_fallback() -> void:
	var echo := PacketPeerUDP.new()
	check_eq(echo.bind(0, "127.0.0.1"), OK, "echo binds")
	var tcp := TCPServer.new()
	check_eq(tcp.listen(0, "127.0.0.1"), OK, "tcp listens")
	var unused := PacketPeerUDP.new()
	unused.bind(0, "127.0.0.1")
	var dead_udp := unused.get_local_port()
	unused.close()

	var echoing := [true]
	var echo_loop := func() -> void:
		while echoing[0]:
			while echo.get_available_packet_count() > 0:
				var packet := echo.get_packet()
				echo.set_dest_address(echo.get_packet_ip(), echo.get_packet_port())
				echo.put_packet(packet)
			while tcp.is_connection_available():
				tcp.take_connection().disconnect_from_host()
			await get_tree().process_frame
	echo_loop.call()

	var beacons := [
		{"public_ip": "127.0.0.1", "udp_port": echo.get_local_port(), "tcp_port": 1, "location": {"city": "Udp City"}},
		{"public_ip": "127.0.0.1", "udp_port": dead_udp, "tcp_port": tcp.get_local_port(), "location": {"city": "Tcp City"}},
		{"public_ip": "127.0.0.1", "udp_port": dead_udp, "tcp_port": 1, "location": {"city": "Dead City"}},
		{"public_ip": "not-an-ip", "udp_port": 1, "tcp_port": 1, "location": null},
	]
	var latencies := await EdgegapPing.new(0.3, [EdgegapPing.Protocol.UDP, EdgegapPing.Protocol.TCP]).measure(self, beacons, 2)
	echoing[0] = false
	echo.close()
	tcp.stop()
	check(latencies.has("Udp City"), "UDP echo measured: %s" % latencies)
	check(latencies.has("Tcp City"), "TCP fallback measured: %s" % latencies)
	check(not latencies.has("Dead City"), "unanswered beacons are left out, not 0")
	check_eq(latencies.size(), 2, "only answering beacons")
	for city: String in latencies:
		check(latencies[city] >= 0.0 and latencies[city] < 300.0, "%s latency %s" % [city, latencies[city]])


func test_ping_icmp_by_default() -> void:
	check_eq(EdgegapPing.new().protocols, [EdgegapPing.Protocol.ICMP, EdgegapPing.Protocol.UDP, EdgegapPing.Protocol.TCP], "ICMP first, then UDP and TCP")
	if not EdgegapPing.icmp_supported():
		return
	var beacons := [
		{"public_ip": "127.0.0.1", "udp_port": 1, "tcp_port": 1, "location": {"city": "Loopback"}},
		{"public_ip": "192.0.2.1", "udp_port": 1, "tcp_port": 1, "location": {"city": "Test Net"}},
	]
	var latencies := await EdgegapPing.new(0.5, [EdgegapPing.Protocol.ICMP]).measure(self, beacons, 2)
	check(latencies.has("Loopback"), "system ping measured loopback: %s" % latencies)
	check(not latencies.has("Test Net"), "unanswered ICMP is left out: %s" % latencies)


func test_parse_icmp_reply() -> void:
	check_eq(EdgegapPing.parse_icmp_reply("Pinging 1.2.3.4 with 32 bytes of data:
Reply from 1.2.3.4: bytes=32 time=23ms TTL=117
"), 23.0, "Windows")
	check_eq(EdgegapPing.parse_icmp_reply("Antwort von 1.2.3.4: Bytes=32 Zeit=7ms TTL=57"), 7.0, "Windows, German")
	check_eq(EdgegapPing.parse_icmp_reply("Reply from 127.0.0.1: bytes=32 time<1ms TTL=128"), 1.0, "Windows, under 1 ms")
	check_eq(EdgegapPing.parse_icmp_reply("64 bytes from 1.2.3.4: icmp_seq=1 ttl=57 time=12.4 ms"), 12.4, "Linux, Android")
	check_eq(EdgegapPing.parse_icmp_reply("64 bytes from 1.2.3.4: icmp_seq=0 ttl=57 time=8.512 ms"), 8.512, "macOS")
	check_eq(EdgegapPing.parse_icmp_reply("Request timed out."), -1.0, "timeout")
	check_eq(EdgegapPing.parse_icmp_reply("Reply from 10.0.0.1: Destination host unreachable."), -1.0, "unreachable")
	check_eq(EdgegapPing.parse_icmp_reply("1 packets transmitted, 0 received, 100% packet loss, time 0ms"), -1.0, "summary lines aren't replies")


func test_beacon_variables_optional_unless_enabled() -> void:
	var all := {}
	for key: String in EdgegapDeploymentEnvironment.VARIABLES:
		all[key] = "1"
	var without_beacons := all.duplicate()
	for key: String in EdgegapDeploymentEnvironment.BEACON_VARIABLES + ["ARBITRIUM_BEACON_ENABLED"]:
		without_beacons.erase(key)
	check_eq(EdgegapDeploymentEnvironment.missing_variables(without_beacons), [], "beacon variables optional without private beacons")
	var enabled := without_beacons.duplicate()
	enabled["ARBITRIUM_BEACON_ENABLED"] = "true"
	check_eq(EdgegapDeploymentEnvironment.missing_variables(enabled), EdgegapDeploymentEnvironment.BEACON_VARIABLES, "required with private beacons")
	without_beacons.erase("ARBITRIUM_REQUEST_ID")
	check_eq(EdgegapDeploymentEnvironment.missing_variables(without_beacons), ["ARBITRIUM_REQUEST_ID"], "other variables still reported")
