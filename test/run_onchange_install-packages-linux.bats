#!/usr/bin/env bats

load test_helper

@test "packages.yaml has linux.dnf structure" {
	local packages_file="home/.chezmoidata/packages.yaml"

	[ -f "$packages_file" ]

	# Should have packages.linux structure
	run yq '.packages.linux' "$packages_file"
	[ "$status" -eq 0 ]

	# Should have dnf array
	run yq '.packages.linux.dnf' "$packages_file"
	[ "$status" -eq 0 ]
}

@test "packages.yaml has linux.apt structure" {
	local packages_file="home/.chezmoidata/packages.yaml"

	[ -f "$packages_file" ]

	# Should have apt array
	run yq '.packages.linux.apt' "$packages_file"
	[ "$status" -eq 0 ]

	# Should be a non-empty array
	run yq '.packages.linux.apt | length' "$packages_file"
	[ "$status" -eq 0 ]
	[ "$output" -gt 0 ]
}

@test "renders correctly on linux with dnf packages" {
	local script_file="home/run_onchange_before_00-install-packages-linux.sh.tmpl"

	cat >"$TEST_TMPDIR/linux-config.toml" <<EOF
[data]
    chezmoi = { os = "linux", homeDir = "$TEST_HOME_DIR", sourceDir = "$TEST_SOURCE_DIR" }
    packages = { linux = { dnf = ["git", "zsh", "htop"], apt = ["git", "zsh", "htop"] } }
EOF

	run chezmoi execute-template --config "$TEST_TMPDIR/linux-config.toml" --file "$script_file"
	[ "$status" -eq 0 ]

	# Should be a valid shell script
	assert_script_structure "$output"

	# Should check for dnf availability
	[[ "$output" == *"command -v dnf"* ]]

	# Should use dnf install
	[[ "$output" == *"dnf install"* ]]

	# Should count a package as installed when another one provides it
	[[ "$output" == *"rpm -q --whatprovides"* ]]

	# Should contain our test packages
	[[ "$output" == *"git"* ]]
	[[ "$output" == *"zsh"* ]]
	[[ "$output" == *"htop"* ]]
}

@test "renders correctly on linux with apt packages" {
	local script_file="home/run_onchange_before_00-install-packages-linux.sh.tmpl"

	cat >"$TEST_TMPDIR/apt-config.toml" <<EOF
[data]
    chezmoi = { os = "linux", homeDir = "$TEST_HOME_DIR", sourceDir = "$TEST_SOURCE_DIR" }
    packages = { linux = { dnf = ["git", "zsh", "htop"], apt = ["git", "zsh", "htop"] } }
EOF

	run chezmoi execute-template --config "$TEST_TMPDIR/apt-config.toml" --file "$script_file"
	[ "$status" -eq 0 ]

	# Should be a valid shell script
	assert_script_structure "$output"

	# Should have apt-get install path, waiting on the dpkg lock
	[[ "$output" == *"apt-get -o DPkg::Lock::Timeout=600 install -y"* ]]

	# Should have apt-get update
	[[ "$output" == *"apt-get update"* ]]

	# Should contain our test packages in the apt section
	[[ "$output" == *"git"* ]]
	[[ "$output" == *"zsh"* ]]
	[[ "$output" == *"htop"* ]]
}

@test "does not render on non-linux systems" {
	local script_file="home/run_onchange_before_00-install-packages-linux.sh.tmpl"

	cat >"$TEST_TMPDIR/darwin-config.toml" <<EOF
[data]
    chezmoi = { os = "darwin", homeDir = "$TEST_HOME_DIR", sourceDir = "$TEST_SOURCE_DIR" }
    packages = { linux = { dnf = ["git", "zsh"], apt = ["git", "zsh"] } }
EOF

	run chezmoi execute-template --config "$TEST_TMPDIR/darwin-config.toml" --file "$script_file"
	[ "$status" -eq 0 ]

	# Should be empty on non-linux
	[ "$output" = "" ]
}

@test "produces valid shell syntax (dnf path)" {
	local script_file="home/run_onchange_before_00-install-packages-linux.sh.tmpl"

	cat >"$TEST_TMPDIR/syntax-config.toml" <<EOF
[data]
    chezmoi = { os = "linux", homeDir = "$TEST_HOME_DIR", sourceDir = "$TEST_SOURCE_DIR" }
    packages = { linux = { dnf = ["git", "zsh", "htop"], apt = ["git", "zsh", "htop"] } }
EOF

	run chezmoi execute-template --config "$TEST_TMPDIR/syntax-config.toml" --file "$script_file"
	[ "$status" -eq 0 ]

	assert_valid_shell "$output"
}

@test "produces valid shell syntax (apt path)" {
	local script_file="home/run_onchange_before_00-install-packages-linux.sh.tmpl"

	cat >"$TEST_TMPDIR/apt-syntax-config.toml" <<EOF
[data]
    chezmoi = { os = "linux", homeDir = "$TEST_HOME_DIR", sourceDir = "$TEST_SOURCE_DIR" }
    packages = { linux = { dnf = ["git", "zsh", "htop"], apt = ["git", "zsh", "htop"] } }
EOF

	run chezmoi execute-template --config "$TEST_TMPDIR/apt-syntax-config.toml" --file "$script_file"
	[ "$status" -eq 0 ]

	assert_valid_shell "$output"
}

@test "handles empty dnf section gracefully" {
	local script_file="home/run_onchange_before_00-install-packages-linux.sh.tmpl"

	cat >"$TEST_TMPDIR/empty-config.toml" <<EOF
[data]
    chezmoi = { os = "linux", homeDir = "$TEST_HOME_DIR", sourceDir = "$TEST_SOURCE_DIR" }
    packages = { linux = { dnf = [], apt = ["git"] } }
EOF

	run chezmoi execute-template --config "$TEST_TMPDIR/empty-config.toml" --file "$script_file"
	[ "$status" -eq 0 ]

	# Should still produce valid shell syntax
	assert_valid_shell "$output"
}

@test "handles empty apt section gracefully" {
	local script_file="home/run_onchange_before_00-install-packages-linux.sh.tmpl"

	cat >"$TEST_TMPDIR/empty-apt-config.toml" <<EOF
[data]
    chezmoi = { os = "linux", homeDir = "$TEST_HOME_DIR", sourceDir = "$TEST_SOURCE_DIR" }
    packages = { linux = { dnf = ["git"], apt = [] } }
EOF

	run chezmoi execute-template --config "$TEST_TMPDIR/empty-apt-config.toml" --file "$script_file"
	[ "$status" -eq 0 ]

	# Should still produce valid shell syntax
	assert_valid_shell "$output"
}

# Render the Linux script and run it with stubbed tools: nothing is installed,
# /usr is mounted with the options in $1, and any dnf call is recorded.
run_with_usr_options() {
	local bin="$TEST_TMPDIR/bin"
	mkdir -p "$bin"
	cat >"$TEST_TMPDIR/run-config.toml" <<EOF
[data]
    chezmoi = { os = "linux", homeDir = "$TEST_HOME_DIR", sourceDir = "$TEST_SOURCE_DIR" }
    packages = { linux = { dnf = ["git", "zsh"], apt = ["git", "zsh"] } }
EOF
	printf '#!/bin/sh\nexit 1\n' >"$bin/rpm"
	printf '#!/bin/sh\necho "%s"\n' "$1" >"$bin/findmnt"
	printf '#!/bin/sh\necho "$@" >>"%s"\n' "$TEST_TMPDIR/dnf-calls" >"$bin/dnf"
	printf '#!/bin/sh\nexec "$@"\n' >"$bin/sudo"
	chmod +x "$bin"/*

	chezmoi execute-template --config "$TEST_TMPDIR/run-config.toml" \
		--file home/run_onchange_before_00-install-packages-linux.sh.tmpl >"$TEST_TMPDIR/script.sh"
	PATH="$bin:$PATH" run bash "$TEST_TMPDIR/script.sh"
}

@test "names missing packages and carries on where /usr is read-only" {
	run_with_usr_options "ro,relatime,seclabel"
	[ "$status" -eq 0 ]
	[[ "$output" == *"git zsh"* ]]
	[ ! -e "$TEST_TMPDIR/dnf-calls" ]
}

@test "installs missing packages where /usr is writable" {
	run_with_usr_options "rw,relatime,errors=remount-ro"
	[ "$status" -eq 0 ]
	[ "$(cat "$TEST_TMPDIR/dnf-calls")" = "install -y git zsh" ]
}
