#!/usr/bin/env bats

load test_helper

setup() {
	CONFIG_FILE="${BATS_TEST_TMPDIR}/chezmoi.toml"
	cat >"$CONFIG_FILE" <<'TOML'
[data.git]
name = "Existing Name"
email = "existing@example.com"

[data.claude]
use_bedrock = true

[data.credentials]
codex = ""
claude_api = ""
buildkite = ""
ngrok = ""

[data.obsidian]
vault_path = "/tmp/vault"

[[data.claudeExtensionsExtra.mcpServers]]
name = "local-server"
transport = "stdio"
command = "/usr/local/bin/local-server"
args = ["mcp"]

[data.claudeExtensionsExtra.mcpServers.env]
LOCAL_TOKEN_PATH = "/run/token"
TOML
}

render() {
	chezmoi execute-template --init --config "$CONFIG_FILE" --file home/.chezmoi.toml.tmpl
}

@test "regenerating keeps machine-local Claude extensions" {
	run render
	[ "$status" -eq 0 ]

	local parsed
	parsed="$(yq -p toml -o json '.' <<<"$output")"
	[ "$(jq -r '.data.claudeExtensionsExtra.mcpServers[0].name' <<<"$parsed")" = "local-server" ]
	[ "$(jq -r '.data.claudeExtensionsExtra.mcpServers[0].env.LOCAL_TOKEN_PATH' <<<"$parsed")" = "/run/token" ]
}

@test "regenerating keeps the existing git identity" {
	run render
	[ "$status" -eq 0 ]

	local parsed
	parsed="$(yq -p toml -o json '.' <<<"$output")"
	[ "$(jq -r '.data.git.name' <<<"$parsed")" = "Existing Name" ]
	[ "$(jq -r '.data.git.email' <<<"$parsed")" = "existing@example.com" ]
}

@test "does not redirect mise away from its user config" {
	run render
	[ "$status" -eq 0 ]
	[[ "$output" != *"MISE_GLOBAL_CONFIG_FILE"* ]]
}

@test "turns off safe writes only where ~/.claude/skills is a mount point" {
	run render
	[ "$status" -eq 0 ]

	local safe
	safe="$(yq -p toml -o json '.' <<<"$output" | jq -r '.safe')"
	if mountpoint -q "${HOME}/.claude/skills" 2>/dev/null; then
		[ "$safe" = "false" ]
	else
		[ "$safe" = "null" ]
	fi
}

# Off unless chosen: a work machine must not start the daemon or install hooks.
@test "moshi.enabled defaults to off and keeps an existing choice" {
	run render
	[ "$status" -eq 0 ]
	[ "$(yq -p toml -o json '.' <<<"$output" | jq -r '.data.moshi.enabled')" = "false" ]

	printf '\n[data.moshi]\nenabled = true\n' >>"$CONFIG_FILE"
	run render
	[ "$status" -eq 0 ]
	[ "$(yq -p toml -o json '.' <<<"$output" | jq -r '.data.moshi.enabled')" = "true" ]
}

@test "regenerating keeps several kinds of machine-local data" {
	printf '\n[data.ssh]\nauthorized_keys_extra = ["ssh-ed25519 AAAAtest local"]\n\n[data.thresh]\ntokenRef = "op://a/b/c"\n' >>"$CONFIG_FILE"
	run render
	[ "$status" -eq 0 ]

	local parsed
	parsed="$(yq -p toml -o json '.' <<<"$output")"
	[ "$(jq -r '.data.ssh.authorized_keys_extra[0]' <<<"$parsed")" = "ssh-ed25519 AAAAtest local" ]

	# chezmoi itself has to accept the result; its hooks aren't under test
	sed '/^\[hooks/,$d' <<<"$output" >"${BATS_TEST_TMPDIR}/regenerated.toml"
	run chezmoi execute-template --config "${BATS_TEST_TMPDIR}/regenerated.toml" '{{ index .ssh.authorized_keys_extra 0 }}'
	[ "$status" -eq 0 ]
	[ "$output" = "ssh-ed25519 AAAAtest local" ]
}
