#!/bin/sh
#
# install.sh -- Chezmoi Dotfiles Installer
#
# This script installs Chezmoi (https://chezmoi.io) and initializes your
# dotfiles from this repository. It follows security best practices:
#   - Installs cosign for signature verification
#   - Tries package managers first (Homebrew, apt, dnf, pacman, apk)
#   - Downloads from GitHub releases with proper signature verification
#   - Uses cosign to verify downloaded binaries
#
# HOW TO USE:
#   1. Clone this repository: git clone https://github.com/ivy/dotfiles.git
#   2. Run the installer: ./install.sh
#   3. The script will:
#      - Install Chezmoi to ~/.local/bin
#      - Initialize your dotfiles from this repo
#      - Apply all configurations automatically
#
# ENVIRONMENT VARIABLES:
#   CHEZMOI_VERSION: Override the version to install (default: latest)
#   COSIGN_VERSION: Override the cosign version to install (default: latest)
#   MISE_VERSION: Override the mise version the official installer fetches
#   BIN_DIR: Override installation directory (default: ~/.local/bin)
#   VERIFY_SIGNATURES: Disable signature verification (default: true)
#   SKIP_PACKAGE_MANAGER: Force binary download (default: false)
#   USE_BEDROCK: Use AWS Bedrock for Claude Code model resolution (true/false)
#   DEBUG: Enable debug output
#
# EXAMPLE USAGE:
#   $ git clone https://github.com/ivy/dotfiles.git
#   $ cd dotfiles
#   $ ./install.sh
#   Installing Chezmoi to /home/user/.local/bin...
#   Chezmoi installed successfully
#   Initializing dotfiles from /home/user/dotfiles...
#   [Chezmoi output showing applied configurations]

# =============================================================================
# CONFIGURATION AND CONSTANTS
# =============================================================================

[ -n "${DEBUG:-}" ] && set -o xtrace
set -o errexit
set -o nounset

# URLs and constants
readonly CHEZMOI_REPO="twpayne/chezmoi"
readonly COSIGN_REPO="sigstore/cosign"
readonly GITHUB_API_URL="https://api.github.com"
readonly GITHUB_RELEASES_URL="https://github.com"

# Get the directory where this script is located
script_dir_temp="$(cd "$(dirname "$0")" && pwd)"
readonly script_dir="$script_dir_temp"

# =============================================================================
# ENVIRONMENT SETUP AND VALIDATION
# =============================================================================

# Create temporary directory for downloads
temp_dir=""

# Set up cleanup trap
cleanup() {
	exit_code=$?

	# Clean up temporary directory
	if [ -n "$temp_dir" ] && [ -d "$temp_dir" ]; then
		log_debug "Cleaning up temporary directory: $temp_dir"
		rm -rf "$temp_dir"
	fi

	# On failure, point the user to the install log
	if [ "$exit_code" -ne 0 ] && [ -n "${_DOTFILES_LOG:-}" ]; then
		printf "\033[31m[ERROR]\033[0m Installation failed (exit code %d)\n" "$exit_code" >&2
		printf "\033[31m[ERROR]\033[0m Full log: %s\n" "$_DOTFILES_LOG" >&2
	fi
}
trap cleanup EXIT INT TERM

# =============================================================================
# LOGGING FUNCTIONS
# =============================================================================

log_info() {
	printf "\033[32m[INFO]\033[0m %s\n" "$*" >&2
}

log_error() {
	printf "\033[31m[ERROR]\033[0m %s\n" "$*" >&2
}

log_debug() {
	if [ -n "${DEBUG:-}" ]; then
		printf "\033[36m[DEBUG]\033[0m %s\n" "$*" >&2
	fi
}

# =============================================================================
# ARGUMENT PARSING
# =============================================================================

# Parse command line arguments
parse_arguments() {
	# Store all arguments for passthrough to chezmoi init
	CHEZMOI_ARGS=""

	while [ $# -gt 0 ]; do
		case $1 in
		--help | -h)
			cat <<'EOF'
Chezmoi Dotfiles Installer

USAGE:
    ./install.sh [OPTIONS] [-- CHEZMOI_ARGS...]

OPTIONS:
    --help, -h  Show this help message

ENVIRONMENT VARIABLES:
    REINSTALL_TOOLS        Force reinstallation even if tools are already installed (default: false)
    CHEZMOI_VERSION         Override the version to install (default: latest)
    COSIGN_VERSION          Override the cosign version to install (default: latest)
    BIN_DIR                 Override installation directory (default: ~/.local/bin)
    VERIFY_SIGNATURES       Disable signature verification (default: true)
    SKIP_PACKAGE_MANAGER    Force binary download (default: false)
    USE_BEDROCK             Use AWS Bedrock for Claude Code (true/false)
    CODEX_OP_REF            1Password ref for OpenAI Codex API key
    CLAUDE_API_OP_REF       1Password ref for Anthropic API key
    BUILDKITE_OP_REF        1Password ref for Buildkite API token
    NGROK_OP_REF            1Password ref for ngrok authtoken
    OBSIDIAN_VAULT_PATH     Absolute path to the Obsidian vault
    NONINTERACTIVE          Never prompt; take defaults (default: set when stdin is not a TTY)
    DEBUG                   Enable debug output

EXAMPLES:
    ./install.sh                                    # Install normally
    REINSTALL_TOOLS=true ./install.sh               # Force reinstall everything
    USE_BEDROCK=true ./install.sh                   # Enable Bedrock model resolution
    ./install.sh -- --force                         # Pass --force to chezmoi init
    ./install.sh -- --one-shot                      # Use chezmoi one-shot mode
    DEBUG=1 ./install.sh                            # Install with debug output
    BIN_DIR=/usr/local/bin ./install.sh             # Install to custom directory

EOF
			exit 0
			;;
		--)
			shift
			CHEZMOI_ARGS="$CHEZMOI_ARGS $*"
			break
			;;
		*)
			CHEZMOI_ARGS="$CHEZMOI_ARGS $1"
			shift
			;;
		esac
	done
}

# =============================================================================
# ENVIRONMENT VALIDATION
# =============================================================================

setup_environment() {
	log_debug "Setting up environment..."

	# Create temporary directory for downloads
	temp_dir="$(mktemp -d)"
	if [ ! -d "$temp_dir" ]; then
		log_error "Failed to create temporary directory"
		exit 1
	fi
	log_debug "Created temporary directory: $temp_dir"

	# Ensure BIN_DIR exists
	if ! mkdir -p "$BIN_DIR"; then
		log_error "Failed to create directory: $BIN_DIR"
		exit 1
	fi

	# Validate required tools
	if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
		log_error "Neither curl nor wget is available"
		exit 1
	fi

	log_debug "Environment setup complete"
}

# =============================================================================
# UTILITY FUNCTIONS
# =============================================================================

# Function to detect available download tool
get_download_cmd() {
	if command -v curl >/dev/null 2>&1; then
		echo "curl -fsSL"
	elif command -v wget >/dev/null 2>&1; then
		echo "wget -qO-"
	else
		log_error "Neither curl nor wget is available"
		exit 1
	fi
}

# Function to detect OS and architecture
detect_system() {
	# Detect OS
	case "$(uname -s)" in
	Linux*) os="linux" ;;
	Darwin*) os="darwin" ;;
	FreeBSD*) os="freebsd" ;;
	OpenBSD*) os="openbsd" ;;
	*)
		log_error "Unsupported operating system: $(uname -s)"
		log_error "Supported systems: Linux, Darwin (macOS), FreeBSD, OpenBSD"
		exit 1
		;;
	esac

	# Detect architecture
	case "$(uname -m)" in
	x86_64 | amd64) arch="amd64" ;;
	aarch64 | arm64) arch="arm64" ;;
	armv7l | armv8l) arch="arm" ;;
	i386 | i686) arch="i386" ;;
	ppc64) arch="ppc64" ;;
	ppc64le) arch="ppc64le" ;;
	s390x) arch="s390x" ;;
	riscv64) arch="riscv64" ;;
	loong64) arch="loong64" ;;
	mips64) arch="mips64" ;;
	mips64le) arch="mips64le" ;;
	*)
		log_error "Unsupported architecture: $(uname -m)"
		log_error "Supported architectures: x86_64, aarch64, armv7l, i386, ppc64, s390x, riscv64, loong64, mips64"
		exit 1
		;;
	esac

	echo "${os}_${arch}"
}

# Function to try installing a package with a specific package manager
try_package_install() {
	package_name="$1"
	manager="$2"
	install_cmd="$3"

	log_info "Installing $package_name via $manager..."
	if eval "$install_cmd"; then
		# Verify installation
		if command -v "$package_name" >/dev/null 2>&1; then
			log_info "$package_name installed successfully via $manager"
			return 0
		else
			log_debug "$package_name not found in PATH after $manager installation"
		fi
	else
		log_debug "$manager installation failed for $package_name"
	fi
	return 1
}

# =============================================================================
# PACKAGE MANAGER SUPPORT
# =============================================================================

# Function to check if we need sudo for package operations
need_sudo() {
	# Check if we can write to common package manager directories
	if [ -w /var/lib/apt/lists ] 2>/dev/null ||
		[ -w /var/lib/dnf ] 2>/dev/null ||
		[ -w /var/lib/pacman ] 2>/dev/null ||
		[ -w /var/cache/apk ] 2>/dev/null; then
		return 1 # No sudo needed
	else
		return 0 # Sudo needed
	fi
}

# Cloud workspaces (Coder, Codespaces) run their own apt jobs while this runs.
# DPkg::Lock::Timeout makes `apt-get install` wait for the dpkg lock, but
# `apt-get update` takes the lists lock, which that option does not cover
# (apt 2.8), so retry it instead, but only while the lock is the problem.
apt_get_update() {
	attempt=1
	while :; do
		if apt_out="$(run_with_sudo apt-get update "$@" 2>&1)"; then
			printf '%s\n' "$apt_out"
			return 0
		fi
		printf '%s\n' "$apt_out" >&2
		case "$apt_out" in
		*"Could not get lock"*) ;;
		*) return 1 ;;
		esac
		if [ "$attempt" -ge 60 ]; then
			return 1
		fi
		log_info "Another apt job holds the package lists lock, retrying in 10s ($attempt/60)..."
		attempt=$((attempt + 1))
		sleep 10
	done
}

# Function to run command with sudo if needed
run_with_sudo() {
	if need_sudo; then
		if ! command -v sudo >/dev/null 2>&1; then
			log_error "sudo is required but not available"
			exit 1
		fi
		sudo "$@"
	else
		"$@"
	fi
}

# =============================================================================
# HOMEBREW INSTALLATION
# =============================================================================

# Function to install Homebrew (macOS only — primary source for cosign, mise, chezmoi)
install_homebrew() {
	if [ "$SKIP_PACKAGE_MANAGER" = "true" ]; then
		log_debug "Package manager installation skipped"
		return 1
	fi

	# Only install Homebrew on macOS
	case "$(uname -s)" in
	Darwin*) ;;
	*)
		log_debug "Homebrew installation skipped (not macOS)"
		return 1
		;;
	esac

	# Check if Homebrew is already available
	if command -v brew >/dev/null 2>&1; then
		log_info "Homebrew is already installed: $(command -v brew)"
		return 0
	fi

	log_info "Installing Homebrew..."

	# The Homebrew installer reads the exported NONINTERACTIVE set in main()
	if ! /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"; then
		log_info "Homebrew installation failed, will fall back to binary downloads"
		return 1
	fi

	# Add Homebrew to PATH for the rest of this script
	if [ -x /opt/homebrew/bin/brew ]; then
		eval "$(/opt/homebrew/bin/brew shellenv)"
	elif [ -x /usr/local/bin/brew ]; then
		eval "$(/usr/local/bin/brew shellenv)"
	fi

	if command -v brew >/dev/null 2>&1; then
		log_info "Homebrew installed successfully"
		return 0
	fi

	log_info "Homebrew installed but not found in PATH"
	return 1
}

# =============================================================================
# COSIGN INSTALLATION
# =============================================================================

# Function to install cosign
install_cosign() {
	# Check if cosign is already available and not forcing reinstall
	if command -v cosign >/dev/null 2>&1 && [ "${REINSTALL_TOOLS:-false}" != "true" ]; then
		log_info "Cosign is already installed: $(command -v cosign)"
		log_info "Version: $(cosign version 2>/dev/null | grep 'GitVersion:' | cut -d' ' -f2 || echo "unknown")"
		log_info "Use --force to reinstall"
		return 0
	fi

	if [ "${REINSTALL_TOOLS:-false}" = "true" ]; then
		log_info "Force installing cosign for signature verification..."
	else
		log_info "Installing cosign for signature verification..."
	fi

	# Try package managers first
	if command -v brew >/dev/null 2>&1; then
		if try_package_install "cosign" "Homebrew" "brew install cosign"; then
			return 0
		fi
	elif command -v pacman >/dev/null 2>&1; then
		if try_package_install "cosign" "pacman" "run_with_sudo pacman -S --noconfirm cosign"; then
			return 0
		fi
	elif command -v apk >/dev/null 2>&1; then
		if try_package_install "cosign" "apk" "run_with_sudo apk add cosign"; then
			return 0
		fi
	elif command -v apt-get >/dev/null 2>&1; then
		if try_package_install "cosign" "apt" "apt_get_update && run_with_sudo apt-get -o DPkg::Lock::Timeout=600 install -y cosign"; then
			return 0
		else
			log_info "Cosign not available in apt repositories, falling back to binary installation"
		fi
	elif command -v dnf >/dev/null 2>&1; then
		if try_package_install "cosign" "dnf" "run_with_sudo dnf install -y cosign"; then
			return 0
		else
			log_info "Cosign not available in dnf repositories, falling back to binary installation"
		fi
	fi

	# Fallback to binary installation
	download_cmd=$(get_download_cmd)
	system=$(detect_system)

	log_info "Installing cosign binary..."
	cosign_binary="$temp_dir/cosign"

	# Convert system format from linux_arm64 to linux-arm64 for cosign
	cosign_system=$(echo "$system" | sed 's/_/-/g')

	# Use specific version or latest
	if [ "$COSIGN_VERSION" = "latest" ]; then
		cosign_url="$GITHUB_RELEASES_URL/$COSIGN_REPO/releases/latest/download/cosign-$cosign_system"
	else
		# Remove 'v' prefix if present for URL construction
		cosign_version_clean=$(echo "$COSIGN_VERSION" | sed 's/^v//')
		cosign_url="$GITHUB_RELEASES_URL/$COSIGN_REPO/releases/download/v$cosign_version_clean/cosign-$cosign_system"
	fi

	if ! $download_cmd "$cosign_url" >"$cosign_binary"; then
		log_error "Failed to download cosign"
		log_error "URL attempted: $cosign_url"
		exit 1
	fi

	# Move to final location and set permissions
	mv "$cosign_binary" "$BIN_DIR/cosign"
	chmod +x "$BIN_DIR/cosign"
	log_info "Cosign installed successfully"
}

# =============================================================================
# MISE INSTALLATION
# =============================================================================

# Function to install mise
install_mise() {
	# Check if mise is already available and not forcing reinstall
	if command -v mise >/dev/null 2>&1 && [ "${REINSTALL_TOOLS:-false}" != "true" ]; then
		log_info "Mise is already installed: $(command -v mise)"
		log_info "Version: $(mise --version 2>/dev/null | head -n1 || echo "unknown")"
		log_info "Use REINSTALL_TOOLS=true to reinstall"
		return 0
	fi

	if [ "${REINSTALL_TOOLS:-false}" = "true" ]; then
		log_info "Force installing mise for tool version management..."
	else
		log_info "Installing mise for tool version management..."
	fi

	# Try package managers first
	if command -v brew >/dev/null 2>&1; then
		if try_package_install "mise" "Homebrew" "brew install mise"; then
			return 0
		fi
	elif command -v apt-get >/dev/null 2>&1; then
		log_info "Installing mise via apt repository..."
		system=$(detect_system)

		# Determine architecture for apt repository
		case "$system" in
		linux_amd64) repo_arch="amd64" ;;
		linux_arm64) repo_arch="arm64" ;;
		*)
			log_info "Unsupported architecture for mise apt repository: $system"
			return 1
			;;
		esac

		# Install required dependencies and set up repository
		if apt_get_update -y && run_with_sudo apt-get -o DPkg::Lock::Timeout=600 install -y gpg wget curl; then
			if run_with_sudo install -dm 755 /etc/apt/keyrings; then
				download_cmd=$(get_download_cmd)

				if $download_cmd https://mise.jdx.dev/gpg-key.pub | gpg --dearmor | run_with_sudo tee /etc/apt/keyrings/mise-archive-keyring.gpg >/dev/null; then
					echo "deb [signed-by=/etc/apt/keyrings/mise-archive-keyring.gpg arch=$repo_arch] https://mise.jdx.dev/deb stable main" | run_with_sudo tee /etc/apt/sources.list.d/mise.list
					if apt_get_update && try_package_install "mise" "apt" "run_with_sudo apt-get -o DPkg::Lock::Timeout=600 install -y mise"; then
						return 0
					fi
				fi
			fi
		fi
		log_info "Mise apt installation failed"
		return 1
	elif command -v pacman >/dev/null 2>&1; then
		if try_package_install "mise" "pacman" "run_with_sudo pacman -S --noconfirm mise"; then
			return 0
		fi
	elif command -v apk >/dev/null 2>&1; then
		if try_package_install "mise" "apk" "run_with_sudo apk add mise"; then
			return 0
		fi
	elif command -v dnf >/dev/null 2>&1; then
		# Try COPR repository first (mise is not in official Fedora repos)
		if command -v dnf5 >/dev/null 2>&1; then
			run_with_sudo dnf5 copr enable -y jdx/mise 2>/dev/null || true
		else
			run_with_sudo dnf copr enable -y jdx/mise 2>/dev/null || true
		fi
		if try_package_install "mise" "dnf" "run_with_sudo dnf install -y mise"; then
			return 0
		fi
	fi

	# Fallback: official mise installer (works on any Linux/macOS)
	log_info "Trying mise official installer..."
	if curl -fsSL https://mise.run | MISE_VERSION="$MISE_VERSION" sh 2>/dev/null; then
		# mise installer puts binary in ~/.local/bin or ~/.local/share/mise/bin
		export PATH="$HOME/.local/bin:$HOME/.local/share/mise/bin:$PATH"
		if command -v mise >/dev/null 2>&1; then
			log_info "mise installed via official installer: $(command -v mise)"
			return 0
		fi
	fi

	log_info "No suitable package manager found for mise installation"
	return 1
}

# =============================================================================
# CHEZMOI INSTALLATION
# =============================================================================

# Function to try package manager installation
try_package_manager() {
	log_info "Trying package manager installation..."

	if command -v brew >/dev/null 2>&1; then
		if try_package_install "chezmoi" "Homebrew" "brew install chezmoi"; then
			return 0
		fi
	elif command -v pacman >/dev/null 2>&1; then
		if try_package_install "chezmoi" "pacman" "run_with_sudo pacman -S --noconfirm chezmoi"; then
			return 0
		fi
	elif command -v apk >/dev/null 2>&1; then
		if try_package_install "chezmoi" "apk" "run_with_sudo apk add chezmoi"; then
			return 0
		fi
	elif command -v apt-get >/dev/null 2>&1; then
		if try_package_install "chezmoi" "apt" "apt_get_update && run_with_sudo apt-get -o DPkg::Lock::Timeout=600 install -y chezmoi"; then
			return 0
		fi
	elif command -v dnf >/dev/null 2>&1; then
		if try_package_install "chezmoi" "dnf" "run_with_sudo dnf install -y chezmoi"; then
			return 0
		fi
	fi

	log_info "Package manager installation failed or chezmoi not found in PATH"
	return 1
}

# Function to get latest version from GitHub
get_latest_version() {
	url="$GITHUB_API_URL/repos/$CHEZMOI_REPO/releases/latest"
	# Anonymous API calls share a per-IP rate limit, which CI runners exhaust.
	if [ -n "${GITHUB_TOKEN:-}" ] && command -v curl >/dev/null 2>&1; then
		curl -fsSL -H "Authorization: Bearer $GITHUB_TOKEN" "$url"
	else
		download_cmd=$(get_download_cmd)
		$download_cmd "$url"
	fi | grep '"tag_name"' | cut -d'"' -f4 | sed 's/^v//'
}

# Function to verify checksums (portable across systems)
verify_checksum() {
	# First parameter (archive file) is not used directly,
	# but kept for compatibility with calling convention
	checksums="$2"

	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum -c "$checksums" --ignore-missing
	elif command -v shasum >/dev/null 2>&1; then
		shasum -a 256 -c "$checksums" --ignore-missing
	else
		log_error "Neither sha256sum nor shasum is available for checksum verification"
		exit 1
	fi
}

# Function to download and verify chezmoi
download_chezmoi() {
	download_cmd=$(get_download_cmd)
	system=$(detect_system)

	# Get version
	if [ "$CHEZMOI_VERSION" = "latest" ]; then
		version=$(get_latest_version)
		if [ -z "$version" ]; then
			log_error "Could not determine the latest chezmoi version from $GITHUB_API_URL"
			exit 1
		fi
	else
		version="$CHEZMOI_VERSION"
	fi

	log_info "Downloading chezmoi version $version for $system..."

	# Determine file extension based on system
	case "$system" in
	linux_*) ext="tar.gz" ;;
	darwin_*) ext="tar.gz" ;;
	freebsd_*) ext="tar.gz" ;;
	openbsd_*) ext="tar.gz" ;;
	*)
		log_error "Unsupported system for download: $system"
		exit 1
		;;
	esac

	# Download files to temporary directory
	base_url="$GITHUB_RELEASES_URL/$CHEZMOI_REPO/releases/download/v$version"
	archive="chezmoi_${version}_${system}.${ext}"
	checksums="chezmoi_${version}_checksums.txt"
	signature="chezmoi_${version}_checksums.txt.sigstore.json"
	pubkey="chezmoi_cosign.pub"

	# Full paths in temporary directory
	archive_path="$temp_dir/$archive"
	checksums_path="$temp_dir/$checksums"
	signature_path="$temp_dir/$signature"
	pubkey_path="$temp_dir/$pubkey"

	log_info "Downloading $archive..."
	if ! $download_cmd "$base_url/$archive" >"$archive_path"; then
		log_error "Failed to download chezmoi archive"
		log_error "URL attempted: $base_url/$archive"
		exit 1
	fi

	log_info "Downloading checksums..."
	if ! $download_cmd "$base_url/$checksums" >"$checksums_path"; then
		log_error "Failed to download checksums"
		exit 1
	fi

	# Only download and verify signature if verification is enabled
	if [ "$VERIFY_SIGNATURES" = "true" ]; then
		log_info "Downloading signature bundle..."
		if ! $download_cmd "$base_url/$signature" >"$signature_path"; then
			log_error "Failed to download signature bundle"
			log_error "URL attempted: $base_url/$signature"
			exit 1
		fi

		log_info "Downloading public key..."
		if ! $download_cmd "$base_url/$pubkey" >"$pubkey_path"; then
			log_error "Failed to download public key"
			exit 1
		fi

		# Verify signature using cosign
		log_info "Verifying signature..."
		if ! cosign verify-blob "$checksums_path" --bundle "$signature_path" --key "$pubkey_path"; then
			log_error "Signature verification failed"
			exit 1
		fi
	else
		log_info "Signature verification disabled"
	fi

	# Verify checksum (need to change to temp directory for relative paths in checksums file)
	log_info "Verifying checksum..."
	if ! (cd "$temp_dir" && verify_checksum "$archive" "$checksums"); then
		log_error "Checksum verification failed"
		exit 1
	fi

	# Extract and install
	log_info "Extracting chezmoi..."
	(cd "$temp_dir" && tar -xzf "$archive" chezmoi)
	mv "$temp_dir/chezmoi" "$BIN_DIR/"
	chmod +x "$BIN_DIR/chezmoi"

	log_info "Chezmoi installed successfully to $BIN_DIR"
}

# Function to install chezmoi
install_chezmoi() {
	# Check if chezmoi is already available and not forcing reinstall
	if command -v chezmoi >/dev/null 2>&1 && [ "${REINSTALL_TOOLS:-false}" != "true" ]; then
		log_info "Chezmoi is already installed: $(command -v chezmoi)"
		log_info "Version: $(chezmoi --version 2>/dev/null || echo "unknown")"
		log_info "Use REINSTALL_TOOLS=true to reinstall"
		return 0
	fi

	# First, ensure cosign is available if signature verification is enabled
	if [ "$VERIFY_SIGNATURES" = "true" ] && ! command -v cosign >/dev/null 2>&1; then
		install_cosign
	fi

	if [ "${REINSTALL_TOOLS:-false}" = "true" ]; then
		log_info "Force installing chezmoi..."
	fi

	# Try package manager first unless skipped
	if [ "$SKIP_PACKAGE_MANAGER" != "true" ] && try_package_manager; then
		# Verify chezmoi is available
		if command -v chezmoi >/dev/null 2>&1; then
			log_info "Chezmoi installation verified"
			return 0
		else
			log_info "Warning: chezmoi not found in PATH after package manager installation"
		fi
	fi

	# Fallback to downloading from GitHub
	if [ "$SKIP_PACKAGE_MANAGER" = "true" ]; then
		log_info "Package manager installation skipped, downloading from GitHub..."
	else
		log_info "Package manager installation failed, downloading from GitHub..."
	fi
	download_chezmoi

	# Final verification
	if ! command -v chezmoi >/dev/null 2>&1; then
		log_error "chezmoi installation failed - binary not found in PATH"
		log_error "Please ensure $BIN_DIR is in your PATH"
		exit 1
	fi
}

# =============================================================================
# PATH MANAGEMENT
# =============================================================================

# Prepend a directory to PATH if not already there
add_to_path() {
	case ":$PATH:" in
	*":$1:"*) ;;
	*) export PATH="$1:$PATH" ;;
	esac
}

# =============================================================================
# MAIN EXECUTION
# =============================================================================

# Main execution
main() {
	# Decide before the script(1) re-exec below, which hands the child a PTY
	# and makes every later TTY check true. With nobody at a terminal (CI,
	# docker build, piped stdin) every prompt takes its default.
	if [ -z "${NONINTERACTIVE:-}" ] && [ ! -t 0 ]; then
		NONINTERACTIVE=1
	fi
	if [ -n "${NONINTERACTIVE:-}" ]; then
		export NONINTERACTIVE
	fi

	# Re-exec under script(1) to capture a full install log.
	# The env var guard prevents infinite recursion — the second invocation
	# sees _DOTFILES_LOG already set and skips straight to the real work.
	# Non-interactive callers already capture output, and a PTY would invite
	# tools to prompt, so they skip it.
	if [ -z "${_DOTFILES_LOG:-}" ] && [ -z "${NONINTERACTIVE:-}" ]; then
		_DOTFILES_LOG="/tmp/dotfiles-install-$(date +%Y%m%d-%H%M%S).log"
		export _DOTFILES_LOG
		case "$(uname -s)" in
		# -e makes util-linux script(1) propagate the child's exit status;
		# BSD script(1) already does, and rejects the flag.
		Darwin*) exec script -q "$_DOTFILES_LOG" "$0" "$@" ;;
		*) exec script -e -qc "$0 $*" "$_DOTFILES_LOG" ;;
		esac
		# exec failed (script(1) not available) — continue without logging
		unset _DOTFILES_LOG
	fi

	# Parse command line arguments first
	parse_arguments "$@"

	# Set configuration variables after parsing arguments
	readonly BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
	readonly CHEZMOI_VERSION="${CHEZMOI_VERSION:-latest}"
	# Try to read cosign version from versions file, fallback to latest
	COSIGN_VERSION_FROM_FILE=""
	if [ -f "$script_dir/home/dot_config/dotfiles/cli-versions.toml" ]; then
		COSIGN_VERSION_FROM_FILE="$(grep '^cosign' "$script_dir/home/dot_config/dotfiles/cli-versions.toml" | cut -d'"' -f2 2>/dev/null || echo "")"
	fi
	readonly COSIGN_VERSION="${COSIGN_VERSION:-${COSIGN_VERSION_FROM_FILE:-latest}}"
	# Same for mise; an empty version lets the official installer pick the latest
	MISE_VERSION_FROM_FILE=""
	if [ -f "$script_dir/home/dot_config/dotfiles/cli-versions.toml" ]; then
		MISE_VERSION_FROM_FILE="$(grep '^mise' "$script_dir/home/dot_config/dotfiles/cli-versions.toml" | cut -d'"' -f2 2>/dev/null || echo "")"
	fi
	readonly MISE_VERSION="${MISE_VERSION:-${MISE_VERSION_FROM_FILE:-}}"
	readonly VERIFY_SIGNATURES="${VERIFY_SIGNATURES:-true}"
	readonly SKIP_PACKAGE_MANAGER="${SKIP_PACKAGE_MANAGER:-false}"
	readonly REINSTALL_TOOLS="${REINSTALL_TOOLS:-false}"

	if [ "$REINSTALL_TOOLS" = "true" ]; then
		log_info "Starting Chezmoi dotfiles manager installation (force mode)..."
	else
		log_info "Starting Chezmoi dotfiles manager installation..."
	fi

	if [ -n "${_DOTFILES_LOG:-}" ]; then
		log_info "Install log: $_DOTFILES_LOG"
	fi

	# Set up environment and validate requirements
	setup_environment

	# Tools installed to BIN_DIR (cosign) are used before chezmoi is installed,
	# and chezmoi's run scripts use tools that `mise install` puts behind shims
	# (the same shim dir the shell config puts on PATH). Neither is on a fresh
	# machine's PATH, and the run scripts inherit this one.
	add_to_path "$BIN_DIR"
	add_to_path "$HOME/.local/share/mise/shims"

	# Install Homebrew on macOS (primary source for cosign, mise, chezmoi)
	if ! install_homebrew; then
		log_info "Homebrew not available, tools will be downloaded to $BIN_DIR"
	fi

	# Install Mise (optional, continue on failure)
	if ! install_mise; then
		log_info "Mise installation failed, but continuing with chezmoi setup"
	fi

	# Install Chezmoi
	install_chezmoi

	# Get the actual chezmoi path
	chezmoi="$(command -v chezmoi)"

	log_info "Initializing dotfiles from $script_dir..."
	log_info "Summary: Chezmoi available at $chezmoi and configured successfully"

	# Execute the initialization command with proper argument handling
	set -- --apply --source="$script_dir" --working-tree="$script_dir"

	# Force chezmoi to re-run run_once_ scripts when reinstalling
	if [ "$REINSTALL_TOOLS" = "true" ]; then
		set -- "$@" --force
	fi

	# Add prompt arguments if environment variables are set
	if [ -n "${GIT_USER_NAME:-}" ]; then
		set -- "$@" --promptString "Git user.name=$GIT_USER_NAME"
	fi
	if [ -n "${GIT_USER_EMAIL:-}" ]; then
		set -- "$@" --promptString "Git user.email=$GIT_USER_EMAIL"
	fi
	if [ -n "${USE_BEDROCK:-}" ]; then
		set -- "$@" --promptBool "Use AWS Bedrock for Claude Code=$USE_BEDROCK"
	fi
	if [ -n "${CODEX_OP_REF:-}" ]; then
		set -- "$@" --promptString "1Password ref for OpenAI Codex=$CODEX_OP_REF"
	fi
	if [ -n "${CLAUDE_API_OP_REF:-}" ]; then
		set -- "$@" --promptString "1Password ref for Claude API=$CLAUDE_API_OP_REF"
	fi
	if [ -n "${BUILDKITE_OP_REF:-}" ]; then
		set -- "$@" --promptString "1Password ref for Buildkite=$BUILDKITE_OP_REF"
	fi
	if [ -n "${NGROK_OP_REF:-}" ]; then
		set -- "$@" --promptString "1Password ref for ngrok=$NGROK_OP_REF"
	fi
	if [ -n "${OBSIDIAN_VAULT_PATH:-}" ]; then
		set -- "$@" --promptString "Obsidian vault path (absolute)=$OBSIDIAN_VAULT_PATH"
	fi

	# Take every prompt's default; one without a default fails instead of waiting
	if [ -n "${NONINTERACTIVE:-}" ]; then
		set -- "$@" --no-tty --promptDefaults
	fi

	# Add any additional passthrough arguments
	if [ -n "$CHEZMOI_ARGS" ]; then
		# shellcheck disable=SC2086
		set -- "$@" $CHEZMOI_ARGS
	fi

	# Execute the initialization command
	exec "$chezmoi" init "$@"
}

main "$@"
