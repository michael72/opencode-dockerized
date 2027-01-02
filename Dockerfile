# --- tmux-build: tmux from source with Sixel image support ----------------
# Debian's tmux is built without Sixel, so graphical output (e.g. PlantUML
# diagrams rendered with pumlcli) cannot be shown inside a tmux pane. Sixel is
# only passed on when the outer terminal reports support for it (tmux detects
# this itself). TMUX_VERSION=latest resolves the newest
# release tag via the github.com/.../releases/latest redirect (no API call);
# pass --build-arg TMUX_VERSION=x.y to pin. Only /out/usr/local is copied into
# the final image, so the compiler toolchain stays out of it.
# See: https://github.com/tmux/tmux
FROM debian:bookworm-slim AS tmux-build
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    pkg-config \
    bison \
    libevent-dev \
    libncurses-dev \
    curl \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*
ARG TMUX_VERSION=latest
# Same cache-busting ARG as below, so './opencode-dockerized.sh update' also
# picks up a new tmux release
ARG OPENCODE_BUILD_TIME=0
WORKDIR /build
RUN version="$TMUX_VERSION" && \
    if [ "$version" = "latest" ]; then \
        latest_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' \
            https://github.com/tmux/tmux/releases/latest)" && \
        version="${latest_url##*/}"; \
    fi && \
    echo "Building tmux ${version} with Sixel support" && \
    curl -fsSL "https://github.com/tmux/tmux/releases/download/${version}/tmux-${version}.tar.gz" \
        | tar -xz --strip-components=1 && \
    ./configure --prefix=/usr/local --enable-sixel && \
    make -j"$(nproc)" && \
    make install-strip DESTDIR=/out && \
    /out/usr/local/bin/tmux -V

# --- final image -------------------------------------------------------------
# Use Debian slim as lightweight Linux base
# Note: We only install Docker CLI to use host's Docker daemon via mounted socket
FROM debian:bookworm-slim

# Parameterize tool versions for easier updates
ARG NVM_VERSION=v0.40.1
ENV JAVA_VERSION=21.0.11-tem \
    JAVA_HOME=/opt/java/openjdk \
    PATH="/opt/java/openjdk/bin:$PATH"

# Install base dependencies and useful CLI tools for coding agents
RUN apt-get update && apt-get install -y \
    git \
    curl \
    bash \
    ca-certificates \
    sudo \
    zip \
    unzip \
    wget \
    gnupg \
    lsb-release \
    apt-transport-https \
    software-properties-common \
    ripgrep \
    fd-find \
    jq \
    tree \
    less \
    procps \
    libevent-core-2.1-7 \
    lsof \
    tzdata \
    p11-kit \
    fontconfig \
    locales \
    binutils \
    bc \
    tini \
    xz-utils \ 
    bzip2 \
    graphviz \
    xxd \
    libatomic1 \
    bat \
    libsixel-bin \
    librsvg2-bin \
    ncurses-term \
    && rm -rf /var/lib/apt/lists/* \
    && ln -s /usr/bin/batcat /usr/local/bin/bat
# graphviz and xxd needed by plantuml
# Debian ships bat as 'batcat' (name clash); the symlink also provides 'bat'
# ncurses-term adds terminfo entries for terminals such as wezterm, alacritty
# and mlterm; without them tmux refuses to start ("missing or unsuitable terminal")
# libsixel-bin provides img2sixel, used by puml-show/d2-show to draw diagrams in the terminal
# librsvg2-bin provides rsvg-convert: d2's own PNG export needs a Chromium download,
# so d2render (d2 skill) and d2-show rasterize d2's SVG with rsvg-convert instead
# libevent-core-2.1-7 is the runtime library of tmux (built from source in tmux-build)
# libatomic1 is dynamically linked by recent official Node.js binaries (installed via nvm below)

RUN update-locale 

# bookworm's ncurses-term ships only the 'foot+base' building block, not the
# 'foot' entry itself. Compile it exactly as newer ncurses defines it, so foot
# users keep TERM=foot instead of the entrypoint's xterm-256color fallback.
RUN if ! infocmp foot >/dev/null 2>&1; then \
        printf '%s\n' 'foot|foot terminal emulator,' \
            '	oc=\E]104\E\\,' \
            '	use=xterm+256color2, use=foot+base,' > /tmp/foot.src && \
        tic -x -o /usr/share/terminfo /tmp/foot.src && \
        rm /tmp/foot.src; \
    fi && \
    infocmp foot >/dev/null

# Install Docker CLI only (uses host Docker daemon via mounted socket)
# We don't need docker-ce (daemon) or containerd.io since we use the host's Docker
RUN install -m 0755 -d /etc/apt/keyrings && \
    curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc && \
    chmod a+r /etc/apt/keyrings/docker.asc && \
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian \
    $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
    tee /etc/apt/sources.list.d/docker.list > /dev/null && \
    apt-get update && \
    apt-get install -y docker-ce-cli docker-buildx-plugin docker-compose-plugin && \
    rm -rf /var/lib/apt/lists/*

# Create non-root user
# Note: Docker socket group membership is handled dynamically in entrypoint.sh
# based on the host's actual Docker socket GID
RUN useradd -m -s /bin/bash -u 1000 coder && \
    echo "coder ALL=(ALL) NOPASSWD:ALL" >> /etc/sudoers

# Install SDKMAN and Java as coder user
USER coder
WORKDIR /home/coder
RUN curl -s "https://get.sdkman.io" | bash && \
    bash -c "source /home/coder/.sdkman/bin/sdkman-init.sh && \
    sdk install java ${JAVA_VERSION} && \
    sdk default java ${JAVA_VERSION} && \
    sdk install sbt && \
    sdk install scala 2.13.18"

# Install NVM and Node.js LTS as coder user
ENV NVM_DIR="/home/coder/.nvm"
RUN curl -o- "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh" | bash && \
    bash -c "source $NVM_DIR/nvm.sh && \
    nvm install --lts && \
    nvm alias default node && \
    nvm use default && \
    ln -sf \$(dirname \$(which node)) $NVM_DIR/default"

# Install uv (Python package manager) as coder user
# See: https://docs.astral.sh/uv/getting-started/installation/
ENV UV_PROJECT_ENVIRONMENT=/home/coder/.venv
ENV LOCAL_BIN=/home/coder/.local/bin
ENV PATH="${UV_PROJECT_ENVIRONMENT}/bin:$LOCAL_BIN:$PATH"
RUN curl -LsSf https://astral.sh/uv/install.sh | sh
RUN uv python install 3.14 && \
    uv venv ${UV_PROJECT_ENVIRONMENT}

# graphify is used by the graphify skill
RUN uv pip install anyio
# graphify is used by the graphify skill. The [mcp] extra pulls in anyio,
# starlette and mcp: older graphifyy releases import anyio in graphify.serve,
# which 'graphify query/path/explain' load, so without it those commands fail
# with "No module named 'anyio'". The layer sits after the OPENCODE_BUILD_TIME
# ARG, so './opencode-dockerized.sh update' refreshes graphify too.
# See: https://pypi.org/project/graphifyy/
RUN uv tool install --force 'graphifyy[mcp]'
RUN uv python install 3.15
RUN uv pip install pytest

# Install ast-grep for AST-aware code search/replace (used by oh-my-opencode)
# The npm package @ast-grep/cli provides the 'ast-grep' and 'sg' binaries
# See: https://ast-grep.github.io/
RUN bash -c "source $NVM_DIR/nvm.sh && npm install -g @ast-grep/cli"

# Install Bun (fast JavaScript runtime and package manager)
# Required by oh-my-opencode for optimal performance
# See: https://bun.sh/
RUN curl -fsSL https://bun.sh/install | bash
ENV BUN_INSTALL="/home/coder/.bun"

# Add nvm, node, sdkman, uv, bun, and ast-grep to PATH
# Node.js is available via the NVM default symlink created above
ENV PATH="$BUN_INSTALL/bin:$NVM_DIR/default:/home/coder/.sdkman/candidates/java/current/bin:$PATH"
ENV JAVA_HOME="/home/coder/.sdkman/candidates/java/current"

# install pumlsrv-server + pumlcli for plantuml diagram handling
ENV PUMLSRV_PORT=8380
# install pumlsrv
RUN curl -sSL https://raw.githubusercontent.com/michael72/pumlsrv/master/get.sh | bash

# Install OpenCode V2 globally
# The package postinstall selects the native binary for the platform
# ARG OPENCODE_BUILD_TIME is only passed during 'update' to bust cache
ARG OPENCODE_BUILD_TIME=0
RUN bash -c "source $NVM_DIR/nvm.sh && npm install -g @opencode/cli@latest"

# Switch back to root for entrypoint setup
USER root

# Install git-delta (syntax-highlighting pager for git diff/log/show) from the
# upstream .deb. DELTA_VERSION=latest resolves the newest release tag via the
# github.com/.../releases/latest redirect (no API call, so no rate limit); pass
# --build-arg DELTA_VERSION=x.y.z to pin. The layer sits after the
# OPENCODE_BUILD_TIME ARG, so './opencode-dockerized.sh update' refreshes it.
# See: https://github.com/dandavison/delta
ARG DELTA_VERSION=latest
RUN version="$DELTA_VERSION" && \
    if [ "$version" = "latest" ]; then \
        latest_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' \
            https://github.com/dandavison/delta/releases/latest)" && \
        version="${latest_url##*/}"; \
    fi && \
    arch="$(dpkg --print-architecture)" && \
    echo "Installing git-delta ${version} (${arch})" && \
    curl -fsSL -o /tmp/git-delta.deb \
        "https://github.com/dandavison/delta/releases/download/${version}/git-delta_${version}_${arch}.deb" && \
    apt-get update && \
    apt-get install -y /tmp/git-delta.deb && \
    rm -rf /tmp/git-delta.deb /var/lib/apt/lists/* && \
    delta --version

# D2 diagram language CLI (used by the d2 skill, https://github.com/michael72/d2-skill)
# from the upstream standalone release archive. D2_VERSION=latest resolves the
# newest release tag via the github.com/.../releases/latest redirect (no API
# call); pass --build-arg D2_VERSION=vX.Y.Z to pin. Only the d2 binary and its
# man page are installed. The layer sits after the OPENCODE_BUILD_TIME ARG, so
# './opencode-dockerized.sh update' refreshes it.
# See: https://github.com/d2lang/d2
ARG D2_VERSION=latest
RUN version="$D2_VERSION" && \
    if [ "$version" = "latest" ]; then \
        latest_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' \
            https://github.com/d2lang/d2/releases/latest)" && \
        version="${latest_url##*/}"; \
    fi && \
    arch="$(dpkg --print-architecture)" && \
    echo "Installing d2 ${version} (${arch})" && \
    mkdir -p /tmp/d2 && \
    curl -fsSL "https://github.com/d2lang/d2/releases/download/${version}/d2-${version}-linux-${arch}.tar.gz" \
        | tar -xz -C /tmp/d2 --strip-components=1 && \
    install -m 755 /tmp/d2/bin/d2 /usr/local/bin/d2 && \
    if [ -f /tmp/d2/man/d2.1 ]; then \
        install -D -m 644 /tmp/d2/man/d2.1 /usr/local/share/man/man1/d2.1; \
    fi && \
    rm -rf /tmp/d2 && \
    d2 --version

# tmux with Sixel support, built in the tmux-build stage above
COPY --from=tmux-build /out/usr/local/ /usr/local/
RUN tmux -V

# Matt Pocock's agent skills, staged in the image (opt-in via
# setting.matt_pocock_skills_support — entrypoint.sh copies them into
# ~/.agents/skills at launch when the setting is on).
#
# The upstream installer ('skills', from vercel-labs) always writes a global
# install to $HOME/.agents/skills, so HOME is pointed at the staging directory
# to redirect it. The layer sits after the OPENCODE_BUILD_TIME ARG above, so
# './opencode-dockerized.sh update' refreshes the skills along with OpenCode.
# See: https://github.com/mattpocock/skills
ENV MATT_POCOCK_SKILLS_DIR=/opt/matt-pocock-skills
RUN mkdir -p "$MATT_POCOCK_SKILLS_DIR" && \
    bash -c "source $NVM_DIR/nvm.sh && \
    HOME=$MATT_POCOCK_SKILLS_DIR npx --yes skills@latest add mattpocock/skills \
        --skill '*' --agent opencode --global --yes < /dev/null" && \
    rm -rf "$MATT_POCOCK_SKILLS_DIR/.npm" "$MATT_POCOCK_SKILLS_DIR/.cache" && \
    chmod -R a+rX "$MATT_POCOCK_SKILLS_DIR"



#COPY pyproject.toml .
#RUN uv sync 

# Create necessary directories with proper permissions
RUN mkdir -p /home/coder/.config/opencode && \
    mkdir -p /home/coder/.local/share/opencode && \
    mkdir -p /home/coder/.local/state/opencode && \
    mkdir -p /home/coder/.cache/opencode && \
    mkdir -p /home/coder/.cache/oh-my-opencode && \
    mkdir -p /home/coder/.gradle && \
    mkdir -p /home/coder/.npm && \
    mkdir -p /home/coder/.m2 && \
    chown -R coder:coder /home/coder

# System-wide tmux settings: the 'tmux' command starts OpenCode inside tmux
# (wrap_in_tmux in config-lib.sh). escape-time 0 keeps Esc instant in the TUI; RGB keeps truecolor
# themes; mouse on forwards scrolling/clicks to OpenCode; passthrough and
# set-clipboard let OSC 52 copy reach the host terminal.
RUN printf '%s\n' \
    'set -s escape-time 0' \
    'set -g default-terminal "tmux-256color"' \
    'set -as terminal-features ",*:RGB"' \
    'set -g mouse on' \
    'set -g focus-events on' \
    'set -g history-limit 50000' \
    'set -g allow-passthrough on' \
    'set -s set-clipboard on' \
    > /etc/tmux.conf

# Default working directory (overridden at runtime by --workdir)
WORKDIR /

# puml-show: render PlantUML in the terminal (pumlcli -> PNG -> img2sixel)
COPY puml-show.sh /usr/local/bin/puml-show
RUN chmod 755 /usr/local/bin/puml-show

# d2-show: render a D2 diagram in the terminal (d2 -> SVG -> rsvg-convert -> img2sixel)
COPY d2-show.sh /usr/local/bin/d2-show
RUN chmod 755 /usr/local/bin/d2-show

# delta-auto: git pager that runs delta side-by-side only when both sides have
# changes and the terminal is wide enough, unified otherwise.
# System-wide git config, so settings in a mounted ~/.gitconfig still win.
COPY delta-auto.sh /usr/local/bin/delta-auto
RUN chmod 755 /usr/local/bin/delta-auto && \
    git config --system core.pager delta-auto && \
    git config --system interactive.diffFilter "delta --color-only" && \
    git config --system delta.navigate true

# OpenCode plugin behind setting.subagent_effort. Only staged here: entrypoint.sh
# copies it to /etc/opencode/plugins when the setting is on.
COPY --chmod=644 subagent-effort.ts /opt/opencode-plugins/subagent-effort.ts

# check-opencode-config: entrypoint.sh refuses to start OpenCode with a broken config
COPY --chmod=755 check-opencode-config.py /usr/local/bin/check-opencode-config

# Copy entrypoint script
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

# Set the entrypoint (runs as root, then switches to coder)
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

# Default command is to run opencode
CMD ["opencode"]
