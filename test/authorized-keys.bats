#!/usr/bin/env bats

load test_helper

render_keys() {
	cat >"$TEST_TMPDIR/keys.toml" <<EOF
[data]
    authorized_keys = ["ssh-ed25519 AAAAone one", "ssh-ed25519 AAAAtwo two"]
$1
EOF
	chezmoi execute-template --config "$TEST_TMPDIR/keys.toml" \
		--file home/private_dot_ssh/authorized_keys.tmpl >"$TEST_TMPDIR/authorized_keys"
}

@test "renders only the shared keys by default" {
	render_keys ""
	diff "$TEST_TMPDIR/authorized_keys" <(printf '%s\n' "ssh-ed25519 AAAAone one" "ssh-ed25519 AAAAtwo two")
}

@test "adds this machine's own keys after the shared ones" {
	render_keys '    ssh = { authorized_keys_extra = ["ssh-ed25519 AAAAlocal local"] }'
	diff "$TEST_TMPDIR/authorized_keys" <(printf '%s\n' "ssh-ed25519 AAAAone one" "ssh-ed25519 AAAAtwo two" "ssh-ed25519 AAAAlocal local")
}
