extends Node
## Sends typed ticket attributes from the game client, and reads them back on the game server.

const MyTicketAttributes := preload("my_ticket_attributes.gd")

var agent: EdgegapGroupAgent


## Game client: fills the attributes and sends them with the group request, the same way for
## join_group().
func find_match() -> void:
	var beacons := await agent.beacons()
	var attributes := MyTicketAttributes.new()
	attributes.beacons = await agent.measure_beacons_round_trip_time(beacons.value.beacons)
	attributes.selected_maps = ["Airport", "Harbor"]
	attributes.elo_rating = 1450

	agent.create_group({"profile": "competitive", "attributes": attributes.to_dict(), "is_ready": true}, true)


## Game server: reads the attributes of a matched player. For players added by backfill, read
## server.assignments[ticket_id].attributes instead.
func read_attributes(ticket_id: String) -> MyTicketAttributes:
	var match_env := EdgegapMatchEnvironment.from_env()
	return MyTicketAttributes.from_dict(match_env.tickets[ticket_id].attributes)
