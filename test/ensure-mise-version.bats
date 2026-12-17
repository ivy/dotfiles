#!/usr/bin/env bats

# Tests for bin/ensure-mise-version, chezmoi's read-source-state.pre hook.
#
# A stub mise reports the version in $TEST_TMPDIR/version and logs every other
# call to $TEST_TMPDIR/calls. `self-update VERSION` moves the stub to VERSION,
# or to $SELF_UPDATE_RESULT when set, which is how a failed update looks.

load test_helper

setup() {
	TEST_TMPDIR=$(mktemp -d)
	export TEST_TMPDIR
	REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"

	HOME="$TEST_TMPDIR/home"
	export HOME

	STUB=$(
		cat <<'STUB'
#!/bin/sh
if [ "$1" = "--version" ]; then
	echo "$(cat "$TEST_TMPDIR/version") linux-x64 (2026-01-01)"
	exit 0
fi
echo "$*" >>"$TEST_TMPDIR/calls"
if [ "$1" = "self-update" ]; then
	for arg; do target=$arg; done
	echo "${SELF_UPDATE_RESULT:-$target}" >"$TEST_TMPDIR/version"
fi
STUB
	)

	CONFIG="$TEST_TMPDIR/config.toml"
	echo 'min_version = "2026.10.25"' >"$CONFIG"
	PINS="$TEST_TMPDIR/cli-versions.toml"
	printf 'cosign = "v3.1.6"\nmise = "v2026.12.7"\n' >"$PINS"
}

# Put the stub mise at $1 and on PATH ahead of any real mise.
install_stub() {
	mkdir -p "$(dirname "$1")"
	printf '%s\n' "$STUB" >"$1"
	chmod +x "$1"
	PATH="$(dirname "$1"):$PATH"
	export PATH
}

set_version() { echo "$1" >"$TEST_TMPDIR/version"; }

calls() { cat "$TEST_TMPDIR/calls" 2>/dev/null || true; }

@test "updates a standalone mise that is behind the pin to the pinned version" {
	install_stub "$HOME/.local/bin/mise"
	set_version 2026.12.5

	run "$REPO_ROOT/bin/ensure-mise-version" "$CONFIG" "$PINS"
	[ "$status" -eq 0 ]
	[ "$(calls)" = "self-update --yes --no-plugins 2026.12.7" ]
	[ "$(cat "$TEST_TMPDIR/version")" = "2026.12.7" ]
}

@test "leaves a standalone mise at the pin alone" {
	install_stub "$HOME/.local/bin/mise"
	set_version 2026.12.7

	run "$REPO_ROOT/bin/ensure-mise-version" "$CONFIG" "$PINS"
	[ "$status" -eq 0 ]
	[ -z "$(calls)" ]
}

@test "does not downgrade a standalone mise ahead of the pin" {
	install_stub "$HOME/.local/bin/mise"
	set_version 2026.12.9

	run "$REPO_ROOT/bin/ensure-mise-version" "$CONFIG" "$PINS"
	[ "$status" -eq 0 ]
	[ -z "$(calls)" ]
}

@test "leaves a package-manager mise above min_version alone, even behind the pin" {
	install_stub "$TEST_TMPDIR/usr/bin/mise"
	set_version 2026.12.5

	run "$REPO_ROOT/bin/ensure-mise-version" "$CONFIG" "$PINS"
	[ "$status" -eq 0 ]
	[ -z "$(calls)" ]
}

@test "still enforces min_version when it is above the pin" {
	install_stub "$HOME/.local/bin/mise"
	set_version 2026.12.7
	echo 'min_version = "2027.1.1"' >"$CONFIG"
	export SELF_UPDATE_RESULT=2027.1.2

	run "$REPO_ROOT/bin/ensure-mise-version" "$CONFIG" "$PINS"
	[ "$status" -eq 0 ]
	[ "$(calls)" = "self-update --yes" ]
}

@test "fails when the update does not reach the pin" {
	install_stub "$HOME/.local/bin/mise"
	set_version 2026.12.5
	export SELF_UPDATE_RESULT=2026.12.5

	run "$REPO_ROOT/bin/ensure-mise-version" "$CONFIG" "$PINS"
	[ "$status" -ne 0 ]
	[[ "$output" == *"still 2026.12.5"* ]]
}

@test "reads the repository's cli-versions.toml when no pin file is given" {
	install_stub "$HOME/.local/bin/mise"
	set_version 2000.1.1

	local pinned
	pinned=$(sed -n 's/^mise *= *"v\([^"]*\)".*/\1/p' "$REPO_ROOT/home/dot_config/dotfiles/cli-versions.toml")
	[ -n "$pinned" ]

	run "$REPO_ROOT/bin/ensure-mise-version" "$CONFIG"
	[ "$status" -eq 0 ]
	[ "$(calls)" = "self-update --yes --no-plugins $pinned" ]
}
