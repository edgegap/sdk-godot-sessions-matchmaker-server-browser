extends RefCounted
## Typed ticket attributes for your Matchmaker profile. Keys must match the rule names in its
## configuration. Attributes are sent as JSON: convert with to_dict(), read back with from_dict().
##
## Copy this file into your project and add a class name, for example:
## [code]class_name MyTicketAttributes[/code]. The example has none, so it adds no global class.

const _Self := preload("my_ticket_attributes.gd")

var beacons: Dictionary = {}
var selected_maps: PackedStringArray = []
var elo_rating := 1000


func to_dict() -> Dictionary:
	return {
		"beacons": beacons,
		"selected_map": Array(selected_maps),
		"elo_rating": elo_rating,
	}


static func from_dict(attributes: Dictionary) -> _Self:
	var result := _Self.new()
	result.beacons = attributes.get("beacons", {})
	result.selected_maps = PackedStringArray(attributes.get("selected_map", []))
	result.elo_rating = int(attributes.get("elo_rating", 1000))  # JSON numbers are floats
	return result
