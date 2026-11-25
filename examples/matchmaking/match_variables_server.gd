extends Node
## Game server: checks joining players against the match variables and reads their team, without
## calling any API. Clients send their ticket ID with submit_ticket once connected.

var match_env := EdgegapMatchEnvironment.from_env()


func _ready() -> void:
	var peer := ENetMultiplayerPeer.new()
	peer.create_server(7777)
	multiplayer.multiplayer_peer = peer


@rpc("any_peer", "reliable")
func submit_ticket(ticket_id: String) -> void:
	var ticket: Dictionary = match_env.tickets.get(ticket_id, {})
	if ticket.is_empty():
		multiplayer.multiplayer_peer.disconnect_peer(multiplayer.get_remote_sender_id())  # unknown ticket
		return
	print("player joined team %s in match %s" % [ticket.team_id, match_env.match_id])
