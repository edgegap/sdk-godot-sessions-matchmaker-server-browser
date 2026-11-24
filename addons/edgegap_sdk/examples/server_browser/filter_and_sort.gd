extends Node
## Game client: lists free-for-all servers with at least 2 joinable seats, preferring nearby cities,
## then servers with the most joinable seats.

const F := preload("res://addons/edgegap_sdk/server_browser/filter.gd")  # EdgegapServerBrowserFilter
const S := preload("res://addons/edgegap_sdk/server_browser/sort.gd")  # EdgegapServerBrowserSort

@export var server_browser_url := "https://<your-server-browser>.edgegap.net"
@export var client_token := "<server browser client token>"

var browser: EdgegapServerBrowserClient


func _ready() -> void:
	browser = EdgegapServerBrowserClient.new(server_browser_url, client_token)
	add_child(browser)
	browser.initialize()

	await browser.list_instances(
		F.compile([F.where("metadata.mode", F.EQ, "ffa"), F.where("total_joinable_seats", F.GE, 2)]),
		S.compile([S.rank("metadata.location.city", ["Montreal", "Toronto"]), S.desc("total_joinable_seats")]),
	)
	for instance: Dictionary in browser.instances.current["items"]:
		print(instance.metadata.name)
