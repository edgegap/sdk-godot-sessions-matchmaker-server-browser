class_name EdgegapPing
extends RefCounted
## Measures round-trip time to Edgegap ping beacons: UDP echo, with TCP connect time as fallback.
##
## Browsers can only ping beacons from the JavaScript SDK's stub, which reports 0 for every beacon.
## Native Godot exports open real sockets, so this measures each beacon like the Unity and Unreal
## SDKs do. It runs on a background thread and never blocks the game loop.
##
## Beacons that never answer are left out of the result instead of reported as 0, which the
## Matchmaker would read as a perfect ping. On Web exports, which can't open UDP or TCP sockets,
## the result is empty and one warning is logged.
##
## Extend this class and override [method measure] to measure latency another way.

## Seconds to wait for each sample.
var timeout_seconds := 1.0
## Try TCP connect time for beacons that never answered over UDP.
var tcp_fallback := true

static var _warned_web := false


func _init(sample_timeout_seconds := 1.0, use_tcp_fallback := true) -> void:
	timeout_seconds = sample_timeout_seconds
	tcp_fallback = use_tcp_fallback


## Returns the round-trip time per beacon city in milliseconds, rounded to 0.1, keeping the
## lowest of the beacons in each city: ready to send as the [code]beacons[/code] ticket attribute.
## [param beacons] are beacon Dictionaries as listed by the APIs, [code]{public_ip, udp_port,
## tcp_port, location: {city}}[/code]. [param host] is any node inside the tree.
func measure(host: Node, beacons: Array, requests := 3) -> Dictionary:
	if beacons.is_empty():
		return {}
	if OS.has_feature("web"):
		if not _warned_web:
			_warned_web = true
			EdgegapLogger.warn("Ping | Web exports can't open UDP or TCP sockets, so beacons can't be pinged. Leaving latencies out.")
		return {}

	var targets := []
	for beacon: Variant in beacons:
		if beacon is Dictionary:
			var beacon_location: Variant = beacon.get("location")
			targets.append({
				"ip": str(beacon.get("public_ip", "")),
				"udp_port": int(beacon.get("udp_port", 0)),
				"tcp_port": int(beacon.get("tcp_port", 0)),
				"city": str(beacon_location.get("city", "")) if beacon_location is Dictionary else "",
			})

	var averages: Array
	if OS.get_thread_caller_id() == OS.get_main_thread_id() and is_instance_valid(host) and host.is_inside_tree():
		var thread := Thread.new()
		thread.start(_measure_blocking.bind(targets, maxi(requests, 1)))
		while thread.is_alive():
			await host.get_tree().process_frame
		averages = thread.wait_to_finish()
	else:
		averages = _measure_blocking(targets, maxi(requests, 1))

	var latencies := {}
	var failed := PackedStringArray()
	for i in targets.size():
		var city: String = targets[i].city
		var ms: float = averages[i]
		if ms < 0.0 or city.is_empty():
			failed.append("%s (%s)" % [city, targets[i].ip])
			continue
		ms = snappedf(ms, 0.1)
		latencies[city] = minf(latencies.get(city, ms), ms)
	if not failed.is_empty():
		EdgegapLogger.warn("Ping | No answer from beacons %s, leaving them out." % ", ".join(failed))
	return latencies


## Measures every target in parallel, [param samples] times. Returns the average round-trip time
## of each target in ms, or -1 when it never answered. Blocks the calling thread.
func _measure_blocking(targets: Array, samples: int) -> Array:
	var averages := _sample_udp(targets, samples)
	if tcp_fallback:
		var retry := []
		for i in targets.size():
			if averages[i] < 0.0:
				retry.append(i)
		if not retry.is_empty():
			var tcp := _sample_tcp(retry.map(func(i: int) -> Dictionary: return targets[i]), samples)
			for j in retry.size():
				averages[retry[j]] = tcp[j]
	return averages


func _sample_udp(targets: Array, samples: int) -> Array:
	var rng := RandomNumberGenerator.new()
	var peers := []
	for target: Dictionary in targets:
		var peer := PacketPeerUDP.new()
		var ok: bool = target.ip.is_valid_ip_address() and target.udp_port > 0 and peer.connect_to_host(target.ip, target.udp_port) == OK
		peers.append(peer if ok else null)

	var sums := []
	var counts := []
	sums.resize(targets.size())
	sums.fill(0.0)
	counts.resize(targets.size())
	counts.fill(0)

	for _sample in samples:
		var payloads := {}
		var sent_at := {}
		for i in peers.size():
			if peers[i] == null:
				continue
			var payload := ("EG%08x" % rng.randi()).to_ascii_buffer()
			sent_at[i] = Time.get_ticks_usec()
			if peers[i].put_packet(payload) == OK:
				payloads[i] = payload

		var deadline := Time.get_ticks_usec() + int(timeout_seconds * 1_000_000.0)
		while not payloads.is_empty() and Time.get_ticks_usec() < deadline:
			for i: int in payloads.keys():
				var peer: PacketPeerUDP = peers[i]
				while peer.get_available_packet_count() > 0:
					var packet := peer.get_packet()
					if packet == payloads[i]:
						sums[i] += (Time.get_ticks_usec() - sent_at[i]) / 1000.0
						counts[i] += 1
						payloads.erase(i)
						break
			OS.delay_usec(200)

	for peer: Variant in peers:
		if peer != null:
			peer.close()
	return _averages(sums, counts)


func _sample_tcp(targets: Array, samples: int) -> Array:
	var sums := []
	var counts := []
	sums.resize(targets.size())
	sums.fill(0.0)
	counts.resize(targets.size())
	counts.fill(0)

	for _sample in samples:
		var pending := {}
		var started := {}
		for i in targets.size():
			var target: Dictionary = targets[i]
			if not target.ip.is_valid_ip_address() or target.tcp_port <= 0:
				continue
			var stream := StreamPeerTCP.new()
			started[i] = Time.get_ticks_usec()
			if stream.connect_to_host(target.ip, target.tcp_port) == OK:
				pending[i] = stream

		var deadline := Time.get_ticks_usec() + int(timeout_seconds * 1_000_000.0)
		while not pending.is_empty() and Time.get_ticks_usec() < deadline:
			for i: int in pending.keys():
				var stream: StreamPeerTCP = pending[i]
				stream.poll()
				match stream.get_status():
					StreamPeerTCP.STATUS_CONNECTED:
						sums[i] += (Time.get_ticks_usec() - started[i]) / 1000.0
						counts[i] += 1
						stream.disconnect_from_host()
						pending.erase(i)
					StreamPeerTCP.STATUS_ERROR, StreamPeerTCP.STATUS_NONE:
						pending.erase(i)
			OS.delay_usec(200)
		for stream: StreamPeerTCP in pending.values():
			stream.disconnect_from_host()
	return _averages(sums, counts)


static func _averages(sums: Array, counts: Array) -> Array:
	var result := []
	for i in sums.size():
		result.append(sums[i] / counts[i] if counts[i] > 0 else -1.0)
	return result
