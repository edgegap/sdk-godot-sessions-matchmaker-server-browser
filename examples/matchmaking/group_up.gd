extends Node
## Game client: plays with friends. The group owner creates a group and shares its ID through your
## lobby or backend, friends join it, and the group searches once every member is ready.
## Call create_group() or join_group() from your menu, then ready_up() when the player is ready.

@export var matchmaker_url := "https://<your-matchmaker>.edgegap.net"
## The Matchmaker client token is meant to ship in game clients.
@export var matchmaker_token := "<matchmaker client token>"
@export var profile := "casual"

var agent: EdgegapGroupAgent


func _ready() -> void:
	agent = EdgegapGroupAgent.new(matchmaker_url, matchmaker_token)
	add_child(agent)
	agent.initialize(Callable(), _on_group_update)


## Group owner: creates a group. Its ID is shared with friends once it's created.
func create_group() -> void:
	agent.create_group({"profile": profile, "attributes": await _attributes(), "is_ready": false}, true)


## Friend: joins the group with the ID the owner shared.
func join_group(group_id: String) -> void:
	agent.join_group({"profile": profile, "attributes": await _attributes(), "is_ready": false}, group_id, true)


## Everyone: marks this player ready, then waits for the server.
func ready_up() -> void:
	agent.set_ready(true)
	var result := await agent.next_assignment()
	if not result.ok:
		print("Matchmaking failed: ", result.error)
		return
	var address := EdgegapConnection.get_address(result.value, "gameport")
	print("Match found, connect to %s:%d" % [address.ip, address.port])


func share_with_friends(group_id: String) -> void:
	print("Share this group ID with your friends: ", group_id)


func _attributes() -> Dictionary:
	var beacons := await agent.beacons()
	if not beacons.ok:
		return {}
	var latencies := await agent.measure_beacons_round_trip_time(beacons.value.beacons)
	return {"beacons": latencies} if not latencies.is_empty() else {}


func _on_group_update(group: EdgegapObservable, _type: EdgegapObservable.ActionType, _message: String, event: Dictionary) -> void:
	match event.code:
		"created":
			share_with_friends(group.current.group_id)
		"member_updated":
			print("Ready: ", event.is_ready)
		"updated":
			print("Status: ", group.current.status)
