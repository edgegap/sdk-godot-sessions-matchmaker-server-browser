extends Node
## Game client: saves the group on every change, and after a restart or crash resumes searching, or
## reconnects to the server it was already assigned.

@export var matchmaker_url := "https://<your-matchmaker>.edgegap.net"
## The Matchmaker client token is meant to ship in game clients.
@export var matchmaker_token := "<matchmaker client token>"
@export var port_name := "gameport"

var agent: EdgegapGroupAgent


func _ready() -> void:
	agent = EdgegapGroupAgent.new(matchmaker_url, matchmaker_token)
	add_child(agent)
	# Saves to user://edgegap_group.json, and deletes the file once the group is removed.
	agent.initialize(Callable(), func(_group: EdgegapObservable, _type: EdgegapObservable.ActionType, _message: String, _event: Dictionary) -> void:
		agent.save_group()
	)

	var saved := EdgegapGroupAgent.load_group()
	if saved.get("status") == "HOST_ASSIGNED":
		_connect_to(saved.assignment, saved.ticket_id)
	elif not saved.is_empty():
		agent.resume_matchmaking(saved)
		var result := await agent.next_assignment()
		if result.ok:
			_connect_to(result.value, saved.ticket_id)


func _connect_to(assignment: Dictionary, ticket_id: String) -> void:
	var address := EdgegapConnection.get_address(assignment, port_name)
	print("Reconnect to %s:%d with ticket %s" % [address.ip, address.port, ticket_id])
