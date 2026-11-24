class_name EdgegapSdk
extends RefCounted
## Edgegap SDK for Godot: Matchmaking and Server Browser clients and game server agents.
##
## [b]Matchmaking:[/b] [EdgegapGroupAgent] (clients), [EdgegapBackfillAgent] (game servers),
## [EdgegapMatchEnvironment], [EdgegapMatchmakingApi].[br]
## [b]Server Browser:[/b] [EdgegapServerBrowserClient] (clients), [EdgegapServerBrowserServer]
## (game servers), [EdgegapServerBrowserFilter], [EdgegapServerBrowserSort], [EdgegapServerBrowserApi].[br]
## [b]Shared:[/b] [EdgegapDeploymentEnvironment], [EdgegapConnection], [EdgegapPing],
## [EdgegapObservable], [EdgegapResult], [EdgegapHttp], [EdgegapLogger].

## Version of this SDK, following semantic versioning. Bumped only by release commits.
const VERSION := "0.1.0"

const REPOSITORY_URL := "https://github.com/edgegap/sdk-godot-sessions-matchmaker-server-browser"

## Check for a newer SDK version when the first agent initializes. The check only runs when the
## game runs from the Godot editor, never in exported games, so players never contact GitHub.
static var check_for_updates := true
## Where the latest version is read from: this file on the repository's main branch.
static var update_url := "https://raw.githubusercontent.com/edgegap/sdk-godot-sessions-matchmaker-server-browser/main/addons/edgegap_sdk/edgegap_sdk.gd"

static var _update_checked := false


## Checks once per run, from the editor only, whether a newer SDK version is on GitHub, and logs a
## warning if so. Agents call it from [code]initialize()[/code]. Failures are silent.
static func check_for_updates_once(host: Node) -> void:
	if _update_checked or not check_for_updates or not OS.has_feature("editor"):
		return
	_update_checked = true
	var result := await fetch_latest_version(host)
	if result.ok and result.value.update_available:
		EdgegapLogger.warn(
			"SDK | Version %s is available, you're using %s. Update addons/edgegap_sdk from %s/releases. Turn this check off with EdgegapSdk.check_for_updates = false." % [
				result.value.latest, VERSION, REPOSITORY_URL
			]
		)


## Reads the version on the main branch. Returns [code]value = {current, latest,
## update_available}[/code], or a failure when GitHub can't be reached or the file has no version.
static func fetch_latest_version(host: Node, timeout_seconds := 5.0) -> EdgegapResult:
	var http := EdgegapHttp.new(host, timeout_seconds)
	var response := await http.request(EdgegapHttp.GET, update_url, "", "", EdgegapHttp.Retry.new(0), null, PackedStringArray(["Accept: text/plain"]))
	if not response.ok:
		return EdgegapResult.failure(response.error, response.status)
	var regex := RegEx.create_from_string('const VERSION := "([^"]+)"')
	var found := regex.search(response.body)
	if found == null:
		return EdgegapResult.failure("No VERSION found at %s." % update_url, response.status)
	var latest := found.get_string(1)
	return EdgegapResult.success({"current": VERSION, "latest": latest, "update_available": compare_versions(latest, VERSION) > 0})


## Compares two [code]major.minor.patch[/code] versions: 1 when [param a] is newer, -1 when older,
## 0 when equal. A pre-release ([code]1.0.0-beta.1[/code]) is older than its release.
static func compare_versions(a: String, b: String) -> int:
	var a_parts := _version_parts(a)
	var b_parts := _version_parts(b)
	for i in 3:
		if a_parts[i] != b_parts[i]:
			return 1 if a_parts[i] > b_parts[i] else -1
	var a_pre: bool = a_parts[3]
	var b_pre: bool = b_parts[3]
	if a_pre != b_pre:
		return -1 if a_pre else 1
	return 0


## [code][major, minor, patch, is_prerelease][/code]. Missing or invalid numbers count as 0.
static func _version_parts(version: String) -> Array:
	var core := version.strip_edges().trim_prefix("v")
	var pre_release := core.find("-")
	var is_pre := pre_release >= 0
	if is_pre:
		core = core.substr(0, pre_release)
	core = core.get_slice("+", 0)
	var numbers := core.split(".")
	var parts := []
	for i in 3:
		parts.append(numbers[i].to_int() if i < numbers.size() and numbers[i].is_valid_int() else 0)
	parts.append(is_pre)
	return parts
