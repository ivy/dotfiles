#!/usr/bin/env bats

load test_helper

PLUGIN="home/dot_local/share/dotfiles/herdr-glyphs"

# Stub herdr: list two agents and a plain pane, and log one line per report.
make_stub() {
	export CALLS_LOG="$TEST_TMPDIR/calls.log"
	: >"$CALLS_LOG"
	export HERDR_BIN_PATH="$TEST_TMPDIR/herdr"
	cat >"$HERDR_BIN_PATH" <<'STUB'
#!/usr/bin/env bash
if [ "$1 $2" = "agent list" ]; then
	printf '{"result":{"agents":[{"pane_id":"w1:p1","agent":"claude"},{"pane_id":"w1:p2"},{"pane_id":"w1:p3","agent":"codex"}]}}'
	exit 0
fi
printf '%s\n' "$*" >>"$CALLS_LOG"
[ "$3" != "${FAIL_PANE:-}" ]
STUB
	chmod +x "$HERDR_BIN_PATH"
}

@test "labels every detected agent with a glyph and leaves its name readable" {
	make_stub

	run sh "$PLUGIN/label-agents"
	[ "$status" -eq 0 ]

	[ "$(wc -l <"$CALLS_LOG")" -eq 2 ]
	grep -qE '^pane report-metadata w1:p1 .*--agent claude --display-agent [^ ]+ claude ' "$CALLS_LOG"
	grep -qE '^pane report-metadata w1:p3 .*--agent codex --display-agent [^ ]+ codex ' "$CALLS_LOG"
	local state
	for state in blocked working "done" idle unknown; do
		grep -qE -- "--state-label $state=[^ ]+ $state" "$CALLS_LOG"
	done
}

@test "a pane that closed mid-run does not stop the rest" {
	make_stub
	export FAIL_PANE="w1:p1"

	run sh "$PLUGIN/label-agents"
	[ "$status" -eq 0 ]
	grep -q 'w1:p3' "$CALLS_LOG"
}

# Metadata does not survive a server restart, so losing the startup hook would
# leave resumed agents unlabelled.
@test "the plugin runs at startup and on agent detection" {
	run yq -p toml -o json '[.startup[0].command[1], .events[0].on, .events[0].command[1]] | join(" ")' "$PLUGIN/herdr-plugin.toml"
	[ "$status" -eq 0 ]
	[ "$output" = '"label-agents pane.agent_detected label-agents"' ]
}

@test "the link script renders valid shell" {
	run chezmoi execute-template --config "$(chezmoi_config linux)" --file home/run_onchange_after_link-herdr-plugins.sh.tmpl
	[ "$status" -eq 0 ]
	assert_valid_shell "$output"
}
