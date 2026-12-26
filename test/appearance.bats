#!/usr/bin/env bats

load test_helper

# Run the script as on Linux, with a gsettings that behaves as $1 says.
appearance() {
	local bin="$TEST_TMPDIR/bin"
	mkdir -p "$bin"
	printf '#!/bin/sh\necho Linux\n' >"$bin/uname"
	printf '#!/bin/sh\n%s\n' "$1" >"$bin/gsettings"
	chmod +x "$bin"/*
	run env -u TMUX BG="${2:-}" PATH="$bin:$PATH" sh home/dot_local/libexec/dotfiles/executable_appearance
	[ "$status" -eq 0 ]
}

@test "linux: follows a dark desktop" {
	appearance "echo \"'prefer-dark'\""
	[ "$output" = "dark" ]
}

@test "linux: follows a light desktop" {
	appearance "echo \"'prefer-light'\""
	[ "$output" = "light" ]
}

@test "linux: is light where there is no desktop setting" {
	appearance "echo 'No such schema' >&2; exit 1"
	[ "$output" = "light" ]
}

@test "linux: BG overrides the desktop" {
	appearance "echo \"'prefer-dark'\"" light
	[ "$output" = "light" ]
}
