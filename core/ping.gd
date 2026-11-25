class_name EdgegapPing
extends RefCounted
## Measures round-trip time to Edgegap ping beacons over ICMP, UDP or TCP, like the Unity and Unreal
## SDKs do. It runs on a background thread and never blocks the game loop.
##
## ICMP is the default: it's the most reliable on mobile networks. Godot has no ICMP socket, so
## ICMP runs the system [code]ping[/code] command, on Windows, macOS, Linux and Android. Beacons that
## don't answer are measured with the next protocol in [member protocols]: by default UDP echo to
## the beacon's [code]udp_port[/code], then TCP connect time to its [code]tcp_port[/code]. iOS, where
## Godot can't run commands, starts with UDP.
##
## Beacons that never answer are left out of the result instead of reported as 0, which the
## Matchmaker would read as a perfect ping. On Web exports, which can't ping, the result is empty
## and one warning is logged.
##
## Extend this class and override [method measure] to measure latency another way.

enum Protocol { ICMP, UDP, TCP }

## Seconds to wait for each sample.
var timeout_seconds := 1.0
## Protocols to try, in order. A beacon is measured with the first one it answers.
var protocols: Array[Protocol] = [Protocol.ICMP, Protocol.UDP, Protocol.TCP]

static var _warned_web := false
static var _warned_icmp := false
static var _icmp_reply := RegEx.create_from_string("[=<]\\s*([0-9]+(?:[.,][0-9]+)?)\\s*ms")


## [param protocols_in_order] defaults to ICMP, then UDP, then TCP.
func _init(sample_timeout_seconds := 1.0, protocols_in_order: Array[Protocol] = [Protocol.ICMP, Protocol.UDP, Protocol.TCP]) -> void:
	timeout_seconds = sample_timeout_seconds
	protocols = protocols_in_order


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
			EdgegapLogger.warn("Ping | Web exports can't send ICMP, UDP or TCP pings, so beacons can't be pinged. Leaving latencies out.")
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


## Measures every target in parallel, [param samples] times, with the first protocol of
## [member protocols] it answers. Returns the average round-trip time of each target in ms, or -1
## when it never answered. Blocks the calling thread.
func _measure_blocking(targets: Array, samples: int) -> Array:
	var averages := []
	averages.resize(targets.size())
	averages.fill(-1.0)
	var pending := range(targets.size())
	for protocol in protocols:
		if pending.is_empty():
			break
		if protocol == Protocol.ICMP and not icmp_supported():
			if not _warned_icmp:
				_warned_icmp = true
				EdgegapLogger.info("Ping | ICMP needs the system ping command, which %s can't run. Using the next protocol." % OS.get_name())
			continue
		var subset := pending.map(func(i: int) -> Dictionary: return targets[i])
		var measured: Array
		match protocol:
			Protocol.ICMP:
				measured = _sample_icmp(subset, samples)
			Protocol.UDP:
				measured = _sample_udp(subset, samples)
			Protocol.TCP:
				measured = _sample_tcp(subset, samples)
		var still_pending := []
		for j in pending.size():
			if measured[j] >= 0.0:
				averages[pending[j]] = measured[j]
			else:
				still_pending.append(pending[j])
		pending = still_pending
	return averages


## Whether this platform can send ICMP pings, by running the system [code]ping[/code] command.
static func icmp_supported() -> bool:
	return OS.get_name() in ["Windows", "macOS", "Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD", "Android"]


## Arguments of the system ping command sending one echo request to [param ip].
static func icmp_command(ip: String, timeout_seconds: float) -> Array:
	var timeout_ms := maxi(int(ceil(timeout_seconds * 1000.0)), 1)
	match OS.get_name():
		"Windows":
			return ["ping", ["-n", "1", "-w", str(timeout_ms), ip]]
		"macOS":
			return ["/sbin/ping", ["-c", "1", "-W", str(timeout_ms), ip]]
		"Android":
			return ["/system/bin/ping", ["-c", "1", "-W", str(maxi(int(ceil(timeout_seconds)), 1)), ip]]
		_:
			return ["ping", ["-c", "1", "-W", str(maxi(int(ceil(timeout_seconds)), 1)), ip]]


## Reads the round-trip time in ms from the output of the system ping command, or -1 when the
## beacon didn't reply. Handles Windows (localized, [code]time<1ms[/code]), macOS, Linux and Android.
static func parse_icmp_reply(output: String) -> float:
	for line in output.split("\n"):
		if not "ttl" in line.to_lower():
			continue
		var found := _icmp_reply.search(line)
		if found != null:
			return maxf(found.get_string(1).replace(",", ".").to_float(), 0.1) if found.get_string(0).begins_with("=") else 1.0
	return -1.0


func _sample_icmp(targets: Array, samples: int) -> Array:
	var threads := []
	for target: Dictionary in targets:
		var thread := Thread.new()
		thread.start(_ping_icmp.bind(target.ip, samples))
		threads.append(thread)
	return threads.map(func(thread: Thread) -> float: return thread.wait_to_finish())


func _ping_icmp(ip: String, samples: int) -> float:
	if not ip.is_valid_ip_address():
		return -1.0
	var command := icmp_command(ip, timeout_seconds)
	var total := 0.0
	var count := 0
	for _sample in samples:
		var output := []
		if OS.execute(command[0], command[1], output) == -1:
			return -1.0
		var ms := parse_icmp_reply("\n".join(output))
		if ms >= 0.0:
			total += ms
			count += 1
	return total / count if count > 0 else -1.0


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
