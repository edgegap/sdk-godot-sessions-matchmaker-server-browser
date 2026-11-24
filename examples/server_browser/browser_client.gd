extends Node
## Game client: lists joinable servers, reserves a seat and connects.

const F := preload("res://addons/edgegap_sdk/server_browser/filter.gd")
const S := preload("res://addons/edgegap_sdk/server_browser/sort.gd")

@export var server_browser_url := "https://<your-server-browser>.edgegap.net"
@export var client_token := "<server browser client token>"
@export var scaling_policy := "on-demand"
@export var port_name := "gameport"

var browser: EdgegapServerBrowserClient
## Use your player's account ID, so the server can confirm the reservation.
var player_id := "player-%d" % randi()


func _ready() -> void:
	browser = EdgegapServerBrowserClient.new(server_browser_url, client_token)
	add_child(browser)
	browser.initialize(Callable(), func(instances: EdgegapObservable, _type: EdgegapObservable.ActionType, _message: String, event: Dictionary) -> void:
		if event.code in ["list_retrieved", "next_page_retrieved"]:
			for instance: Dictionary in instances.current["items"]:
				print("%s: %d seats" % [instance.get("metadata", {}).get("name", instance.request_id), instance.get("total_joinable_seats", 0)])
	)
	refresh()


func refresh() -> void:
	var filter := F.compile([F.where("total_joinable_seats", F.GE, 1)])
	var order := S.compile([S.desc("total_joinable_seats")])
	await browser.list_instances(filter, order, 20)


func load_more() -> void:
	await browser.get_next_page()


## Join a server the player picked from the list.
func join(request_id: String, slot_name := "main") -> void:
	var reservation := await browser.reserve_seats(request_id, slot_name, [player_id])
	if not reservation.ok:
		print("Couldn't reserve a seat: ", reservation.error)
		return
	await browser.get_instance_details(request_id)
	for instance: Dictionary in browser.instances.current["items"]:
		if instance.request_id == request_id:
			_connect_to(instance.server)


## Let the service pick the best server.
func quick_join() -> void:
	var reservation := await browser.reserve_seats_auto(scaling_policy, [player_id])
	if reservation.ok:
		_connect_to(reservation.value.server)
	else:
		print("No seat available: ", reservation.error)


func _connect_to(server: Dictionary) -> void:
	var address := EdgegapConnection.get_address(server, port_name)
	var peer := ENetMultiplayerPeer.new()
	peer.create_client(address.ip, address.port)
	multiplayer.multiplayer_peer = peer
	# Send player_id once connected, so the server confirms the reservation.
