class_name EdgegapDeploymentEnvironment
extends RefCounted
## Deployment details Edgegap passes to game servers as [code]ARBITRIUM_*[/code] environment variables.
##
## Parsing never fails, so the same build runs locally: missing variables are listed in one
## warning, and malformed values fall back to an empty value or [code]0[/code].
## [codeblock]
## var deployment := EdgegapDeploymentEnvironment.from_env()
## if deployment.is_deployment():
##     print("running on ", deployment.fqdn)
## [/codeblock]

const VARIABLES := [
	"ARBITRIUM_REQUEST_ID", "ARBITRIUM_HOST_ID", "ARBITRIUM_PUBLIC_IP", "ARBITRIUM_DEPLOYMENT_TAGS",
	"ARBITRIUM_HOST_BASE_CLOCK_FREQUENCY", "ARBITRIUM_DEPLOYMENT_VCPU_UNITS", "ARBITRIUM_DEPLOYMENT_MEMORY_MB",
	"ARBITRIUM_DELETE_URL", "ARBITRIUM_DELETE_TOKEN", "ARBITRIUM_BEACON_ENABLED",
	"ARBITRIUM_HOST_BEACON_PUBLIC_IP", "ARBITRIUM_HOST_BEACON_PORT_UDP_EXTERNAL",
	"ARBITRIUM_HOST_BEACON_PORT_TCP_EXTERNAL", "ARBITRIUM_DEPLOYMENT_LOCATION", "ARBITRIUM_PORTS_MAPPING",
]

## Set by Edgegap only when private beacons are enabled.
const BEACON_VARIABLES := [
	"ARBITRIUM_HOST_BEACON_PUBLIC_IP", "ARBITRIUM_HOST_BEACON_PORT_UDP_EXTERNAL", "ARBITRIUM_HOST_BEACON_PORT_TCP_EXTERNAL",
]

const _UINT_MAX := 0xffffffff

var request_id := ""
var host_id := ""
var public_ip := ""
var tags: PackedStringArray = []
var host_base_clock_frequency := 0
var deployment_vcpu_units := 0
var deployment_memory_mb := 0
## URL to stop this deployment, see [method self_stop].
var self_stop_url := ""
var self_stop_token := ""
var private_beacon_enabled := false
var beacon_public_ip := ""
var beacon_port_udp := 0
var beacon_port_tcp := 0
## [code]{city, country, continent, administrative_division, timezone}[/code], empty when missing.
var location: Dictionary = {}
## Ports by name: [code]{internal, external, link, protocol}[/code], empty when missing.
var port_mapping: Dictionary = {}
## [code]<request_id>.pr.edgegap.net[/code], empty outside a deployment.
var fqdn := ""


## Returns the [constant VARIABLES] missing from [param vars]. Edgegap sets the private beacon
## variables only when private beacons are enabled, so they're optional otherwise.
static func missing_variables(vars: Dictionary) -> Array:
	var beacon_enabled := parse_bool("ARBITRIUM_BEACON_ENABLED", vars)
	return VARIABLES.filter(func(key: String) -> bool:
		if key == "ARBITRIUM_BEACON_ENABLED" or (key in BEACON_VARIABLES and not beacon_enabled):
			return false
		return not vars.has(key))


## Parses the deployment variables from [param env], or from the process environment when
## [param env] is null.
static func from_env(env: Variant = null) -> EdgegapDeploymentEnvironment:
	var vars: Dictionary = read_env(VARIABLES) if env == null else env
	var d := EdgegapDeploymentEnvironment.new()

	d.request_id = parse_string("ARBITRIUM_REQUEST_ID", vars)
	d.host_id = parse_string("ARBITRIUM_HOST_ID", vars)
	d.public_ip = parse_string("ARBITRIUM_PUBLIC_IP", vars)
	var raw_tags := parse_string("ARBITRIUM_DEPLOYMENT_TAGS", vars)
	d.tags = raw_tags.split(",") if not raw_tags.is_empty() else PackedStringArray()
	d.host_base_clock_frequency = parse_uint("ARBITRIUM_HOST_BASE_CLOCK_FREQUENCY", vars)
	d.deployment_vcpu_units = parse_uint("ARBITRIUM_DEPLOYMENT_VCPU_UNITS", vars)
	d.deployment_memory_mb = parse_uint("ARBITRIUM_DEPLOYMENT_MEMORY_MB", vars)
	d.self_stop_url = parse_string("ARBITRIUM_DELETE_URL", vars)
	d.self_stop_token = parse_string("ARBITRIUM_DELETE_TOKEN", vars)
	d.private_beacon_enabled = parse_bool("ARBITRIUM_BEACON_ENABLED", vars)
	d.beacon_public_ip = parse_string("ARBITRIUM_HOST_BEACON_PUBLIC_IP", vars)
	d.beacon_port_udp = parse_uint("ARBITRIUM_HOST_BEACON_PORT_UDP_EXTERNAL", vars)
	d.beacon_port_tcp = parse_uint("ARBITRIUM_HOST_BEACON_PORT_TCP_EXTERNAL", vars)
	var parsed_location: Variant = parse_json("ARBITRIUM_DEPLOYMENT_LOCATION", vars)
	d.location = parsed_location if parsed_location is Dictionary else {}
	var mapping: Variant = parse_json("ARBITRIUM_PORTS_MAPPING", vars)
	var ports: Variant = mapping.get("ports") if mapping is Dictionary else null
	d.port_mapping = ports if ports is Dictionary else {}

	var missing := missing_variables(vars)
	if not missing.is_empty():
		EdgegapLogger.warn(
			"Env | Missing variables %s. This is expected when running outside an Edgegap deployment." % ", ".join(missing)
		)

	d.fqdn = "%s.pr.edgegap.net" % d.request_id if not d.request_id.is_empty() else ""
	for port: Variant in d.port_mapping.values():
		if port is Dictionary:
			if port.has("external"):
				port.external = int(port.external)
			if port.has("internal"):
				port.internal = int(port.internal)
			if port.get("link") == null:
				port.link = "%s:%s" % [d.fqdn, port.get("external", "")]
	return d


## [code]true[/code] when running in an Edgegap deployment.
func is_deployment() -> bool:
	return not request_id.is_empty()


## The deployment as the API describes servers: [code]{request_id, fqdn, public_ip, ports, location}[/code].
## Use it as a backfill [code]assignment[/code] or a Server Browser instance [code]server[/code].
func to_deployment_dto() -> Dictionary:
	var ports := {}
	for name: String in port_mapping:
		var port: Dictionary = port_mapping[name]
		ports[name] = {
			"internal": int(port.get("internal", 0)),
			"external": int(port.get("external", 0)),
			"link": str(port.get("link", "")),
			"protocol": str(port.get("protocol", "")),
		}
	return {"request_id": request_id, "fqdn": fqdn, "public_ip": public_ip, "ports": ports, "location": location}


## Stops this deployment. Call it when the match is over, after closing backfills and Server
## Browser instances. Outside a deployment it fails without sending a request.
func self_stop(host: Node, request_timeout_seconds := 10.0) -> EdgegapResult:
	if self_stop_url.is_empty() or self_stop_token.is_empty():
		return EdgegapResult.failure("Self-stop needs ARBITRIUM_DELETE_URL and ARBITRIUM_DELETE_TOKEN, which only deployments have.")
	var http := EdgegapHttp.new(host, request_timeout_seconds)
	var response := await http.request(EdgegapHttp.DELETE, self_stop_url, self_stop_token)
	if response.ok:
		EdgegapLogger.info("Env | Deployment self-stop requested [%s]" % request_id)
		return EdgegapResult.success(null, response.status)
	EdgegapLogger.error("Env | Deployment self-stop failed [%s]\n%s" % [request_id, response.error])
	return EdgegapResult.failure(response.error, response.status)


## Reads [param keys] from the process environment, skipping unset ones.
static func read_env(keys: Array) -> Dictionary:
	var env := {}
	for key: String in keys:
		if OS.has_environment(key):
			env[key] = OS.get_environment(key)
	return env


static func _warn_unparsable(key: String, reason: String) -> void:
	EdgegapLogger.warn("Env | Couldn't parse variable '%s', consider updating Edgegap SDK.\n%s" % [key, reason])


static func parse_string(key: String, env: Dictionary) -> String:
	return str(env[key]) if env.has(key) else ""


static func parse_uint(key: String, env: Dictionary) -> int:
	if not env.has(key):
		return 0
	var raw := str(env[key]).strip_edges().trim_prefix("+")
	if not raw.is_valid_int() or raw.begins_with("-"):
		_warn_unparsable(key, "Input string was not in a correct format.")
		return 0
	var value := raw.to_int()
	if value > _UINT_MAX:
		_warn_unparsable(key, "Value was either too large or too small for a UInt32.")
		return 0
	return value


static func parse_bool(key: String, env: Dictionary) -> bool:
	return env.has(key) and str(env[key]) == "true"


## Parses a JSON variable. Returns null when missing or malformed.
static func parse_json(key: String, env: Dictionary) -> Variant:
	if not env.has(key):
		return null
	var json := JSON.new()
	if json.parse(str(env[key])) != OK:
		_warn_unparsable(key, json.get_error_message())
		return null
	return json.data
