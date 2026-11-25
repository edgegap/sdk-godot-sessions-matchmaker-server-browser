# Prepares the test project on Windows, see setup.sh. Uses a junction, so no admin rights needed.
#   powershell -File tests\setup.ps1
$tests = $PSScriptRoot
Copy-Item "$tests\project.godot.template" "$tests\project.godot" -Force
New-Item -ItemType Directory -Force "$tests\addons" | Out-Null
if (-not (Test-Path "$tests\addons\edgegap_sdk")) {
	New-Item -ItemType Junction -Path "$tests\addons\edgegap_sdk" -Target (Split-Path $tests -Parent) | Out-Null
}
