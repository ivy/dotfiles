#!/usr/bin/env bats

CONFIG="home/dot_config/tmux-powerline/config.sh"

# tmux-powerline's main.tmux sources this file under errexit, so a failing
# command in it leaves tmux with its default status bar.
@test "loads under errexit when gh is signed out" {
	mkdir -p "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/.local/libexec/dotfiles"
	printf '#!/bin/sh\nexit 1\n' >"$BATS_TEST_TMPDIR/bin/gh"
	printf '#!/bin/sh\necho dark\n' >"$BATS_TEST_TMPDIR/.local/libexec/dotfiles/appearance"
	chmod +x "$BATS_TEST_TMPDIR/bin/gh" "$BATS_TEST_TMPDIR/.local/libexec/dotfiles/appearance"

	HOME="$BATS_TEST_TMPDIR" PATH="$BATS_TEST_TMPDIR/bin:$PATH" \
		run bash -o errexit -c 'source "$1"; echo "theme=$TMUX_POWERLINE_THEME"' bash "$CONFIG"
	[ "$status" -eq 0 ]
	[[ "$output" == *"theme=catppuccin-mocha"* ]]
}
