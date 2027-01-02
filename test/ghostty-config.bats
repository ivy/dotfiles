#!/usr/bin/env bats

load test_helper

render_ghostty() {
	chezmoi execute-template --config "$(chezmoi_config "$1")" --file home/dot_config/ghostty/config.tmpl
}

@test "linux: binds the chords the desktop's copy and paste send" {
	run render_ghostty linux
	[ "$status" -eq 0 ]
	[[ "$output" == *"keybind = ctrl+insert=copy_to_clipboard"* ]]
	[[ "$output" == *"keybind = shift+insert=paste_from_clipboard"* ]]
}

@test "linux: sends Ctrl+Enter to the program instead of going fullscreen" {
	run render_ghostty linux
	[ "$status" -eq 0 ]
	[[ "$output" == *"keybind = ctrl+enter=csi:13;5u"* ]]
}

@test "macOS: has no Linux-only settings" {
	run render_ghostty darwin
	[ "$status" -eq 0 ]
	[[ "$output" != *"insert"* ]]
	[[ "$output" != *"async-backend"* ]]
}
