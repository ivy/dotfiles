# Containerfile -- Dotfiles Development Environment
#
# Builds a container image with all dotfiles tooling pre-installed.
# Each dependency gets its own layer so rebuilds only reinstall what changed.
#
# Build:
#   podman build --secret id=github_token,env=GITHUB_TOKEN -t dotfiles .
#
# Quick build with GitHub token (avoids rate limits):
#   GITHUB_TOKEN=$(gh auth token) podman build --secret id=github_token,env=GITHUB_TOKEN -t dotfiles .
#
# Run:
#   podman run -it dotfiles
#
# Override identity:
#   podman build \
#     --build-arg GIT_USER_NAME="Your Name" \
#     --build-arg GIT_USER_EMAIL="you@example.com" \
#     --secret id=github_token,env=GITHUB_TOKEN \
#     -t dotfiles .

FROM registry.fedoraproject.org/fedora:latest@sha256:e61010c2e5b14f0805903f20f7f91d336c1a9fd9ecd064b9bc0821a4f2e968e3

# =============================================================================
# Layer: system packages
# =============================================================================
RUN --mount=type=cache,target=/var/cache/dnf \
    dnf install -y \
        --setopt=install_weak_deps=False \
        --setopt=keepcache=True \
        bc \
        ca-certificates \
        curl \
        gcc \
        gcc-c++ \
        git \
        git-lfs \
        htop \
        iperf3 \
        jq \
        make \
        ncurses \
        openssl-devel \
        pkg-config \
        tar \
        tmux \
        unzip \
        util-linux-user \
        zsh

# =============================================================================
# Layer: cosign (signature verification)
# =============================================================================
ARG COSIGN_VERSION=v3.1.6
RUN ARCH=$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/') \
    && curl -fsSL "https://github.com/sigstore/cosign/releases/download/${COSIGN_VERSION}/cosign-linux-${ARCH}" \
        -o /usr/local/bin/cosign \
    && chmod +x /usr/local/bin/cosign

# =============================================================================
# Layer: mise (tool version manager)
# =============================================================================
ARG MISE_VERSION=v2026.11.14
RUN curl -fsSL https://mise.run | MISE_VERSION="${MISE_VERSION}" MISE_INSTALL_PATH=/usr/local/bin/mise sh

# =============================================================================
# Layer: chezmoi (dotfiles manager)
# =============================================================================
RUN --mount=type=secret,id=github_token \
    ARCH=$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/') \
    && AUTH_HEADER="" \
    && [ -f /run/secrets/github_token ] && AUTH_HEADER="Authorization: token $(cat /run/secrets/github_token)" \
    && VERSION=$(curl -fsSL ${AUTH_HEADER:+-H "$AUTH_HEADER"} https://api.github.com/repos/twpayne/chezmoi/releases/latest | grep '"tag_name"' | cut -d'"' -f4 | sed 's/^v//') \
    && curl -fsSL "https://github.com/twpayne/chezmoi/releases/download/v${VERSION}/chezmoi_${VERSION}_linux_${ARCH}.tar.gz" \
        | tar -xzf - -C /usr/local/bin chezmoi \
    && chmod +x /usr/local/bin/chezmoi

# =============================================================================
# Non-root user
# =============================================================================
ARG USERNAME=agent
ARG USER_UID=10000
ARG USER_GID=10000
RUN groupadd -g "${USER_GID}" "${USERNAME}" \
    && useradd -m -u "${USER_UID}" -g "${USER_GID}" -s /usr/bin/zsh "${USERNAME}"

ENV CONTAINER=podman \
    TERM=xterm-256color \
    HOME=/home/agent \
    XDG_CACHE_HOME=/home/agent/.cache \
    XDG_CONFIG_HOME=/home/agent/.config \
    XDG_DATA_HOME=/home/agent/.local/share \
    XDG_STATE_HOME=/home/agent/.local/state \
    PATH="/home/agent/.local/share/mise/shims:/home/agent/.local/bin:${PATH}"

# =============================================================================
# Dotfiles source
# =============================================================================
COPY --chown=agent:agent . /home/agent/.dotfiles

USER agent
WORKDIR /home/agent

# =============================================================================
# Layer: chezmoi apply + mise tools
#
# chezmoi apply places the mise config, then its run_onchange script runs
# `mise install`. The secret mount provides GITHUB_TOKEN to avoid rate limits.
# Cache mounts at staging paths speed up rebuilds — mise downloads and installs
# into the cache, then we copy the results into the image layer.
# =============================================================================
ARG GIT_USER_NAME="Ivy Evans"
ARG GIT_USER_EMAIL="ivy@ivyevans.net"
ARG USE_BEDROCK=false

RUN --mount=type=cache,target=/tmp/mise-data,uid=10000,gid=10000 \
    --mount=type=cache,target=/tmp/mise-cache,uid=10000,gid=10000 \
    --mount=type=cache,target=/tmp/mise-state,uid=10000,gid=10000 \
    --mount=type=secret,id=github_token,mode=0444 \
    export GITHUB_TOKEN="$(cat /run/secrets/github_token 2>/dev/null || true)" \
    && export MISE_DATA_DIR=/tmp/mise-data \
    && export MISE_CACHE_DIR=/tmp/mise-cache \
    && export MISE_STATE_DIR=/tmp/mise-state \
    && chezmoi init --apply \
        --source="/home/agent/.dotfiles" \
        --working-tree="/home/agent/.dotfiles" \
        --promptString "Git user.name=${GIT_USER_NAME}" \
        --promptString "Git user.email=${GIT_USER_EMAIL}" \
        --promptBool "Use AWS Bedrock for Claude Code=${USE_BEDROCK}" \
        --promptString "1Password ref for OpenAI Codex=" \
        --promptString "1Password ref for Claude API=" \
        --promptString "1Password ref for Buildkite=" \
        --promptString "1Password ref for ngrok=" \
        --promptString "Obsidian vault path (absolute)=/home/agent/Documents" \
        --promptBool "Set up Moshi (mobile terminal daemon and agent hooks)=true" \
    && mkdir -p /home/agent/.local/share/mise \
    && cp -a /tmp/mise-data/. /home/agent/.local/share/mise/

# moshi-hook writes its own absolute path into each agent's hooks, and during
# the apply above that path is under the /tmp/mise-data cache mount, which is
# gone at runtime. Reinstall them from the binary's place in the image.
RUN "$(mise which moshi-hook)" install --target claude,codex,opencode </dev/null

CMD ["zsh", "-l"]
