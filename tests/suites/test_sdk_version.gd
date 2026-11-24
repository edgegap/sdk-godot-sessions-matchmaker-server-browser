extends "res://tests/test_case.gd"

var _saved_url: String


func before_each() -> void:
	await super()
	_saved_url = EdgegapSdk.update_url
	EdgegapSdk.update_url = mock.url() + "/main/addons/edgegap_sdk/edgegap_sdk.gd"


func after_each() -> void:
	EdgegapSdk.update_url = _saved_url
	EdgegapSdk.check_for_updates = false
	EdgegapSdk._update_checked = false
	await super()


func _serve_version(version: String) -> void:
	mock.route("GET", "main/addons/edgegap_sdk/edgegap_sdk.gd", {"body": 'class_name EdgegapSdk\nconst VERSION := "%s"\n' % version})


func test_version_is_semver() -> void:
	check(RegEx.create_from_string("^\\d+\\.\\d+\\.\\d+(-[0-9A-Za-z.-]+)?$").search(EdgegapSdk.VERSION) != null, "VERSION is semver: %s" % EdgegapSdk.VERSION)


func test_compare_versions() -> void:
	check_eq(EdgegapSdk.compare_versions("1.2.3", "1.2.3"), 0, "equal")
	check_eq(EdgegapSdk.compare_versions("1.2.4", "1.2.3"), 1, "patch")
	check_eq(EdgegapSdk.compare_versions("1.10.0", "1.9.9"), 1, "numeric, not lexical")
	check_eq(EdgegapSdk.compare_versions("2.0.0", "10.0.0"), -1, "major")
	check_eq(EdgegapSdk.compare_versions("1.0.0-beta.1", "1.0.0"), -1, "pre-release is older")
	check_eq(EdgegapSdk.compare_versions("v1.0.0", "1.0.0"), 0, "v prefix")


func test_newer_version_on_main() -> void:
	_serve_version("99.0.0")
	var result := await EdgegapSdk.fetch_latest_version(self)
	check(result.ok, "fetched: %s" % result)
	check_eq(result.value, {"current": EdgegapSdk.VERSION, "latest": "99.0.0", "update_available": true}, "update available")
	check(not mock.last("GET", ".*").headers.has("authorization"), "no Authorization header sent to GitHub")


func test_same_version_on_main() -> void:
	_serve_version(EdgegapSdk.VERSION)
	var result := await EdgegapSdk.fetch_latest_version(self)
	check(result.ok and not result.value.update_available, "up to date: %s" % result)


func test_unreachable_or_malformed() -> void:
	check(not (await EdgegapSdk.fetch_latest_version(self)).ok, "404 fails quietly")
	mock.route("GET", "main/addons/edgegap_sdk/edgegap_sdk.gd", {"body": "no version here"})
	check(not (await EdgegapSdk.fetch_latest_version(self)).ok, "missing VERSION fails")


func test_checks_once_per_run_and_can_be_disabled() -> void:
	_serve_version("99.0.0")
	EdgegapSdk.check_for_updates = false
	await EdgegapSdk.check_for_updates_once(self)
	check_eq(mock.requests.size(), 0, "disabled")

	EdgegapSdk.check_for_updates = true
	mock.route("GET", "monitor", {"body": {"status": "HEALTHY"}})
	for i in 2:
		var agent := EdgegapGroupAgent.new(mock.url(), "token")
		add_child(agent)
		agent.initialize()
	check(await wait_until(func() -> bool: return mock.count("GET", "main/.*") >= 1), "agents trigger the check (tests run on an editor build)")
	await wait_seconds(0.1)
	check_eq(mock.count("GET", "main/.*"), 1, "only once per run")


func test_plugin_cfg_matches_version() -> void:
	var config := ConfigFile.new()
	check_eq(config.load("res://addons/edgegap_sdk/plugin.cfg"), OK, "plugin.cfg loads")
	check_eq(config.get_value("plugin", "version", ""), EdgegapSdk.VERSION, "plugin.cfg version matches EdgegapSdk.VERSION")
	check_eq(config.get_value("plugin", "author", ""), "Edgegap Technologies", "author")
	check(ResourceLoader.exists("res://addons/edgegap_sdk/%s" % config.get_value("plugin", "script", "")), "plugin script exists")
