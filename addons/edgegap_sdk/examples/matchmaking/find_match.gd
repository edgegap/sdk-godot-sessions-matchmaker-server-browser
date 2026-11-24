extends Node
## Game client: measures beacon latency, finds a match and connects to its server.
## Attach to a Node in your menu scene and call find_match() from a button.

@export var matchmaker_url := "https://<your-matchmaker>.edgegap.net"
## The Matchmaker client token is meant to ship in game clients.
@export var matchmaker_token := "<matchmaker client token>"
@export var profile := "casual"
## Port name from your app version.
@export var port_name := "gameport"
## WebSocketMultiplayerPeer instead of ENetMultiplayerPeer. Web exports must use WebSockets.
@export var use_websocket := false

var agent: EdgegapGroupAgent


func _ready() -> void:
	agent = EdgegapGroupAgent.new(matchmaker_url, matchmaker_token)
	add_child(agent)
	agent.initialize(Callable(), _on_group_update)


func find_match() -> void:
	var attributes := {}
	var beacons := await agent.beacons()
	if beacons.ok:
		# ICMP pings (UDP and TCP as alternatives) on native exports; empty on Web, so leave out a `beacons` rule there.
		var latencies := await agent.measure_beacons_round_trip_time(beacons.value.beacons)
		if not latencies.is_empty():
			attributes["beacons"] = latencies

	agent.create_group({"profile": profile, "attributes": attributes, "is_ready": true}, true)
	var result := await agent.next_assignment()
	if not result.ok:
		print("Matchmaking failed: ", result.error)
		return
	_connect_to(result.value)


func cancel() -> void:
	agent.stop_matchmaking()


func _connect_to(assignment: Dictionary) -> void:
	var peer: MultiplayerPeer
	if use_websocket:
		var ws := WebSocketMultiplayerPeer.new()
		ws.create_client(EdgegapConnection.get_url(assignment, port_name))
		peer = ws
	else:
		var address := EdgegapConnection.get_address(assignment, port_name)
		var enet := ENetMultiplayerPeer.new()
		enet.create_client(address.ip, address.port)
		peer = enet
	multiplayer.multiplayer_peer = peer
	# Servers can still be starting at HOST_ASSIGNED: retry the connection a few times if it fails.
	# Send agent.group.current.ticket_id to the server once connected, so it can check the player.


func _on_group_update(group: EdgegapObservable, _type: EdgegapObservable.ActionType, _message: String, event: Dictionary) -> void:
	match event.code:
		"created":
			print("Searching... group ", group.current.group_id)
		"updated":
			print("Status: ", group.current.status)
