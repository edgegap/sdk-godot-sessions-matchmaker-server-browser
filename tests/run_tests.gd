extends SceneTree
## Runs every suite in res://suites. Exits with 1 on a failure or a script that doesn't compile.
##   godot --headless --path tests -s res://run_tests.gd [-- --suite=<name> --verbose]

const SUITES_DIR := "res://suites"
const TEST_TIMEOUT_SECONDS := 20


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var only := ""
	for arg in args:
		if arg.begins_with("--suite="):
			only = arg.trim_prefix("--suite=")
	EdgegapLogger.enabled = "--verbose" in args
	# tests never contact GitHub; test_sdk_version.gd points the check at the mock server
	EdgegapSdk.check_for_updates = false

	var failures: Array = []
	var broken := _check_scripts("res://addons/edgegap_sdk")
	for path: String in broken:
		failures.append("%s doesn't compile" % path)

	var passed := 0
	var files := Array(DirAccess.get_files_at(SUITES_DIR)).filter(func(f: String) -> bool: return f.ends_with(".gd"))
	files.sort()
	for file: String in files:
		if not only.is_empty() and not file.contains(only):
			continue
		var script: Script = load("%s/%s" % [SUITES_DIR, file])
		if script == null or not script.can_instantiate():
			failures.append("%s doesn't compile" % file)
			continue
		var suite: Node = script.new()
		root.add_child(suite)
		for method: Dictionary in suite.get_method_list():
			var test_name: String = method.name
			if not test_name.begins_with("test_"):
				continue
			suite.current_test = "%s.%s" % [file.get_basename(), test_name]
			var before: int = suite.failures.size()
			await suite.before_each()
			var latch := EdgegapLatch.new()
			var run_test := func() -> void:
				await suite.call(test_name)
				latch.resolve(true)
			run_test.call()
			create_timer(TEST_TIMEOUT_SECONDS).timeout.connect(latch.resolve.bind(false))
			if not await latch.wait():
				suite.failures.append("%s: timed out after %ds" % [suite.current_test, TEST_TIMEOUT_SECONDS])
			await suite.after_each()
			var ok: bool = suite.failures.size() == before
			passed += 1 if ok else 0
			print("%s %s" % ["PASS" if ok else "FAIL", suite.current_test])
		failures.append_array(suite.failures)
		suite.queue_free()
		await process_frame

	print("")
	for failure: String in failures:
		print("  ✗ %s" % failure)
	print("%d tests passed, %d failures" % [passed, failures.size()])
	quit(1 if not failures.is_empty() else 0)


func _check_scripts(dir: String) -> Array:
	var broken: Array = []
	if not DirAccess.dir_exists_absolute(dir):
		return broken
	for file in DirAccess.get_files_at(dir):
		if file.ends_with(".gd"):
			var script: Script = load("%s/%s" % [dir, file])
			if script == null or not script.can_instantiate():
				broken.append("%s/%s" % [dir, file])
	for sub in DirAccess.get_directories_at(dir):
		var path := "%s/%s" % [dir, sub]
		# Skip what Godot skips: this test project (linked back in through addons/edgegap_sdk) and hidden folders.
		if sub.begins_with(".") or FileAccess.file_exists(path + "/.gdignore") or FileAccess.file_exists(path + "/project.godot"):
			continue
		broken.append_array(_check_scripts(path))
	return broken
