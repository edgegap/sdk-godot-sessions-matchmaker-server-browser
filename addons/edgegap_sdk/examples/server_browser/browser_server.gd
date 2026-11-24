extends Node
## Game server: registers this deployment in the Server Browser, confirms reservations as players
## join, frees seats as they leave, and unregisters before stopping. Clients send their player ID
## with submit_player_id once connected.
##
## Set SB_BASE_URL, SB_SERVER_TOKEN and SB_SCALING_POLICY_NAME as app version environment variables.
## Keep server tokens out of game clients.

@export var seats := 10
@export var port := 7777

var deployment := EdgegapDeploymentEnvironment.from_env()
var server: EdgegapServerBrowserServer
var players_by_peer := {}


func _ready() -> void:
	if deployment.is_deployment():
		server = EdgegapServerBrowserServer.new(OS.get_environment("SB_BASE_URL"), OS.get_environment("SB_SERVER_TOKEN"))
		add_child(server)
		server.initialize(_on_monitor_update, _on_instance_update)
	else:
		print("Not on Edgegap, skipping Server Browser registration.")

	var peer := ENetMultiplayerPeer.new()
	peer.create_server(port)
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)


## Called by clients once connected. Confirming the reservation takes the reserved seat.
@rpc("any_peer", "reliable")
func submit_player_id(player_id: String) -> void:
	players_by_peer[multiplayer.get_remote_sender_id()] = player_id
	if server != null:
		server.confirm_reservation(player_id)


## Frees the seat of a player who left.
func _on_peer_disconnected(peer_id: int) -> void:
	if players_by_peer.erase(peer_id) and server != null:
		server.update_slot("main", 1)


func _on_monitor_update(_monitor: EdgegapObservable, _type: EdgegapObservable.ActionType, _message: String, event: Dictionary) -> void:
	if event.code == "healthy" and server.instance.current == null:
		var policy := OS.get_environment("SB_SCALING_POLICY_NAME")
		server.discover_instance(EdgegapServerBrowserServer.instance_from_deployment(
			deployment,
			{"policy_name": policy if not policy.is_empty() else "on-demand", "name": deployment.request_id},
			[{"name": "main", "available_seats": seats}],
		))


func _on_instance_update(_instance: EdgegapObservable, _type: EdgegapObservable.ActionType, _message: String, event: Dictionary) -> void:
	if event.code == "discovery_failed":
		end_match()


func end_match() -> void:
	if server != null:
		await server.delete_instance()
	await deployment.self_stop(self)
