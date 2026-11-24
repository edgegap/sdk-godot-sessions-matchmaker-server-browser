extends Control
## Game client: lists matchmaking hubs (beacon cities) sorted by latency, disables hubs above
## [member max_latency_ms], and finds a match in the hub the player picks.
## Attach to a Control in your menu scene. Buttons are added to [member hub_list], or to this node.

@export var matchmaker_url := "https://<your-matchmaker>.edgegap.net"
## The Matchmaker client token is meant to ship in game clients.
@export var matchmaker_token := "<matchmaker client token>"
@export var profile := "casual"
## Hubs slower than this are shown but disabled.
@export var max_latency_ms := 150.0
@export var hub_list: Container

var agent: EdgegapGroupAgent


func _ready() -> void:
	if hub_list == null:
		hub_list = VBoxContainer.new()
		add_child(hub_list)
	agent = EdgegapGroupAgent.new(matchmaker_url, matchmaker_token)
	add_child(agent)
	agent.initialize()
	refresh_hubs()


## Reloads beacons and rebuilds the hub list. Beacons change in real time: refresh before each search.
func refresh_hubs() -> void:
	for child in hub_list.get_children():
		child.queue_free()
	var beacons := await agent.beacons()
	if not beacons.ok:
		print("Couldn't list beacons: ", beacons.error)
		return
	var latencies := await agent.measure_beacons_round_trip_time(beacons.value.beacons)
	var cities := latencies.keys()
	cities.sort_custom(func(a: String, b: String) -> bool: return latencies[a] < latencies[b])
	for city: String in cities:
		var button := Button.new()
		button.text = "%s  %d ms" % [city, roundi(latencies[city])]
		button.disabled = latencies[city] > max_latency_ms
		button.pressed.connect(pick_hub.bind(city, latencies[city]))
		hub_list.add_child(button)


## Sends only the picked hub's latency, so the Matchmaker can only place the match there.
func pick_hub(city: String, latency_ms: float) -> void:
	for button: Button in hub_list.get_children():
		button.disabled = true
	agent.create_group({"profile": profile, "attributes": {"beacons": {city: latency_ms}}, "is_ready": true}, true)
	var result := await agent.next_assignment()
	if not result.ok:
		print("Matchmaking failed: ", result.error)
		refresh_hubs()
		return
	var address := EdgegapConnection.get_address(result.value, "gameport")
	print("Match found in %s, connect to %s:%d" % [city, address.ip, address.port])
