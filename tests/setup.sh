#!/bin/sh
# Prepares the test project: copies project.godot.template to project.godot, and links the
# repository root (the addon) into addons/edgegap_sdk.
#   sh tests/setup.sh
set -e
cd "$(dirname "$0")"
cp project.godot.template project.godot
mkdir -p addons
[ -e addons/edgegap_sdk ] || ln -s ../.. addons/edgegap_sdk
