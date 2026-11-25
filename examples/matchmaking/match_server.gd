extends Node
## Game server: checks joining players' tickets, optionally keeps the match full with backfills,
## and stops the deployment when the match ends. Clients send their ticket ID with submit_ticket
## once connected, see the connection examples.
##
## Set MATCHMAKER_URL and MATCHMAKER_SERVER_TOKEN as app version environment variables.
## Keep server tokens out of game clients.

## Replace players who leave, and fill empty seats with backfills. Disabled by default.
@export var backfill := false
@export var team_size := 4
@export var port := 7777

var deployment := EdgegapDeploymentEnvironment.from_env()
var match_env := EdgegapMatchEnvironment.from_env()
var server: EdgegapServerAgent
var tickets_by_peer := {}


func _ready() -> void:
	if deployment.is_deployment():
		server = EdgegapServerAgent.new(
			OS.get_environment("MATCHMAKER_URL"),
			OS.get_environment("MATCHMAKER_SERVER_TOKEN"),
			match_env.match_profile,
			{"assignment": deployment.to_deployment_dto()},
			team_size,
		)
		add_child(server)
		server.initialize(match_env.tickets, Callable(), _on_backfill_update)
		if backfill:
			server.add_backfills()
	else:
		print("Not on Edgegap, accepting every ticket.")

	var peer := ENetMultiplayerPeer.new()
	peer.create_server(port)
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)


## Called by clients once connected. Kicks players whose ticket isn't assigned to this server.
@rpc("any_peer", "reliable")
func submit_ticket(ticket_id: String) -> void:
	var peer_id := multiplayer.get_remote_sender_id()
	if server != null and server.player_connected(ticket_id).is_empty():
		multiplayer.multiplayer_peer.disconnect_peer(peer_id)  # unknown ticket
		return
	tickets_by_peer[peer_id] = ticket_id


## Opens the seat of a player who left to a backfill, when backfill is enabled.
func _on_peer_disconnected(peer_id: int) -> void:
	if tickets_by_peer.has(peer_id):
		if server != null:
			server.abandon_player(tickets_by_peer[peer_id])
		tickets_by_peer.erase(peer_id)


func _on_backfill_update(_backfills: EdgegapObservable, _type: EdgegapObservable.ActionType, _message: String, event: Dictionary) -> void:
	if event.code == "assigned":
		print("Ticket %s is joining" % event.ticket_id)


func end_match() -> void:
	if server != null:
		await server.abandon_all_backfills()
	await deployment.self_stop(self)
