#!/bin/bash

# config-lib.sh - Shared configuration module for opencode-dockerized
# This file is sourced by other scripts (not executed directly)
# Provides: config parsing, docker arg building, shared volume logic, and interactive prompts

# NOTE: Do not use "set -e" here — this is a library file sourced by callers.
# Let calling scripts control their own error handling.

# ============================================
# CONSTANTS
# ============================================

CONFIG_DIR="${CONFIG_DIR:-$HOME/.config/opencode-dockerized}"
CONFIG_FILE="${CONFIG_FILE:-$CONFIG_DIR/config}"

# V2 terminal client settings file — owned and rewritten by the client itself,
# so it needs a writable mount on top of the read-only OpenCode config directory.
OPENCODE_CLI_CONFIG="$HOME/.config/opencode/cli.json"

# ============================================
# COLOR DEFINITIONS (with defaults if not set)
# ============================================

: "${RED:='\033[0;31m'}"
: "${GREEN:='\033[0;32m'}"
: "${YELLOW:='\033[1;33m'}"
: "${BLUE:='\033[0;34m'}"
: "${NC:='\033[0m'}"

# ============================================
# LOGGING FUNCTIONS (use caller's style if available)
# ============================================

config_info() {
    if type print_info >/dev/null 2>&1; then
        print_info "$1"
    else
        echo -e "${BLUE}ℹ${NC} $1"
    fi
}

config_success() {
    if type print_success >/dev/null 2>&1; then
        print_success "$1"
    else
        echo -e "${GREEN}✓${NC} $1"
    fi
}

config_warning() {
    if type print_warning >/dev/null 2>&1; then
        print_warning "$1"
    else
        echo -e "${YELLOW}⚠${NC} $1"
    fi
}

config_error() {
    if type print_error >/dev/null 2>&1; then
        print_error "$1"
    else
        echo -e "${RED}✗${NC} $1"
    fi
}

# ============================================
# CONFIG STATE (global arrays, populated by parse_config)
# ============================================

declare -a CUSTOM_MOUNTS=()      # Array of "host_path:container_path[:rw]"
declare -a CUSTOM_ENV_VARS=()    # Array of "VARIABLE_NAME"
declare -a DOCKER_MOUNT_ARGS=()  # Array of docker -v arguments (populated by build_mount_args)
declare -a DOCKER_ENV_ARGS=()    # Array of docker -e arguments (populated by build_env_args)
declare -a VOLUME_ARGS=()        # Array of standard volume mount arguments (populated by build_standard_volume_args)
declare -a GIT_WORKTREE_ARGS=()  # Array of docker args for git worktree support (populated by build_git_worktree_args)
SSH_AGENT_SUPPORT=false          # Boolean flag for SSH agent forwarding support
LLM_INTERCEPTOR_SUPPORT=false    # Boolean flag for routing LLM traffic through a host-side 'lli watch'
LLM_INTERCEPTOR_PORT=9090        # Port the host-side 'lli watch' proxy listens on
LLM_INTERCEPTOR_CAPTURE_LOCAL=false  # Also proxy loopback, so a local model (llama-server) is captured
GRAPHIFY_SUPPORT=true            # Boolean flag for the per-project graphify knowledge graph (opt-out)
MATT_POCOCK_SKILLS_SUPPORT=false # Boolean flag for Matt Pocock's agent skills (~/.agents/skills)
SUBAGENT_EFFORT=""               # Reasoning variant for all subagents (e.g. low); empty = inherit from the main session
SBT_CACHE_SUPPORT=false          # Boolean flag for container-private sbt/Coursier/Ivy caches
: "${SBT_CACHE_DIR:=$HOME/.cache/opencode-dockerized}"  # Host directory holding them (sbt/, coursier/, ivy2/)
UV_CACHE_SUPPORT=false           # Boolean flag for a container-private uv package cache
# Not called UV_CACHE_DIR: that is uv's own variable and would be picked up from the host's environment
: "${UV_PRIVATE_CACHE_DIR:=$HOME/.cache/opencode-dockerized}"  # Host directory holding it (uv/)

# ============================================
# SHARED HELPERS
# ============================================

# Compute the container mount path for a project directory.
# Strips $HOME prefix so the path is portable across machines/users.
# Example: /home/user/projects/acme/frontend -> /projects/acme/frontend
#          /opt/work/myproject                -> /opt/work/myproject (unchanged)
# Usage: container_path=$(compute_container_path "/home/user/projects/myapp")
compute_container_path() {
    local host_path="$1"

    if [[ "$host_path" == "$HOME"/* ]]; then
        echo "${host_path#"$HOME"}"
    else
        echo "$host_path"
    fi
}

# Ensure all required OpenCode directories exist on host
ensure_opencode_dirs() {
    mkdir -p "$HOME/.local/share/opencode" 2>/dev/null || true
    mkdir -p "$HOME/.local/state/opencode" 2>/dev/null || true
    mkdir -p "$HOME/.cache/opencode" 2>/dev/null || true
    mkdir -p "$HOME/.cache/oh-my-opencode" 2>/dev/null || true
    mkdir -p "$HOME/.config/opencode" 2>/dev/null || true
    # Created empty so the client can persist its settings through the read-only config mount
    [ -f "$OPENCODE_CLI_CONFIG" ] || echo '{}' > "$OPENCODE_CLI_CONFIG" 2>/dev/null || true
    # Bun's default install cache — created up front so the mount is always available
    mkdir -p "$HOME/.bun/install/cache" 2>/dev/null || true
}

# Create one private cache directory if it is missing. Existing contents are left alone.
# Nothing is copied from the host: the container fills the cache itself on first use.
# Usage: create_cache_dir "/private/target"
create_cache_dir() {
    mkdir -p "$1" 2>/dev/null || true
}

# Empty one private cache directory, dotfiles included, and keep the directory itself
# (it is created when missing).
# Usage: clear_cache_dir "/private/target"
clear_cache_dir() {
    local dir="$1"

    [ -n "$dir" ] && [ "$dir" != "/" ] && [ "$dir" != "$HOME" ] || return 1
    mkdir -p "$dir" 2>/dev/null || return 1
    find "$dir" -mindepth 1 -delete
}

# Succeeds when the directory is the root of an sbt build. Only that directory is
# looked at: it is also all the container gets to see, so a build file in a parent
# is out of sbt's reach anyway.
# Usage: is_sbt_project "/path/to/project"
is_sbt_project() {
    local dir="$1"
    local sbt_file

    [ -n "$dir" ] || return 1
    [ -f "$dir/project/build.properties" ] && return 0
    for sbt_file in "$dir"/*.sbt; do
        [ -f "$sbt_file" ] && return 0
    done
    return 1
}

# Create the container-private sbt, Coursier and Ivy cache directories under
# $SBT_CACHE_DIR. They start empty and are separate from the host's own ~/.sbt and
# Coursier cache, so whatever the container writes (including a tampered jar or a
# global sbt plugin) never reaches the host.
# Usage: ensure_sbt_cache_dirs
ensure_sbt_cache_dirs() {
    create_cache_dir "$SBT_CACHE_DIR/sbt"
    create_cache_dir "$SBT_CACHE_DIR/coursier"
    create_cache_dir "$SBT_CACHE_DIR/ivy2"

    # Without this check a failed mkdir goes unnoticed, and 'docker run -v' would then
    # create the missing host path itself, root-owned and unwritable for the container
    local name
    for name in sbt coursier ivy2; do
        if [ ! -d "$SBT_CACHE_DIR/$name" ] || [ ! -w "$SBT_CACHE_DIR/$name" ]; then
            config_warning "sbt cache directory $SBT_CACHE_DIR/$name is missing or not writable"
            return 1
        fi
    done
}

# Succeeds when the directory is the root of a Python project (uv, pip or setuptools).
# Like is_sbt_project, only that directory is looked at.
# Usage: is_python_project "/path/to/project"
is_python_project() {
    local dir="$1"
    local marker

    [ -n "$dir" ] || return 1
    for marker in pyproject.toml uv.lock requirements.txt setup.py setup.cfg Pipfile; do
        [ -f "$dir/$marker" ] && return 0
    done
    return 1
}

# Create the container-private uv package cache directory under $UV_PRIVATE_CACHE_DIR/uv.
# It starts empty and is separate from the host's own uv cache, so whatever the
# container writes (including a tampered wheel) never reaches the host.
# Usage: ensure_uv_cache_dirs
ensure_uv_cache_dirs() {
    create_cache_dir "$UV_PRIVATE_CACHE_DIR/uv"

    # Same reason as for sbt: a failed mkdir would let 'docker run -v' create a root-owned path
    if [ ! -d "$UV_PRIVATE_CACHE_DIR/uv" ] || [ ! -w "$UV_PRIVATE_CACHE_DIR/uv" ]; then
        config_warning "uv cache directory $UV_PRIVATE_CACHE_DIR/uv is missing or not writable"
        return 1
    fi
}

# Check if Docker image exists locally
# Usage: check_image "$IMAGE_NAME"
check_image() {
    local image_name="$1"
    if ! docker image inspect "$image_name" >/dev/null 2>&1; then
        config_error "Docker image '$image_name' not found. Run '$0 build' first."
        return 1
    fi
}

# Sanitize a string for use as part of a Docker container name
# Docker container names must match [a-zA-Z0-9][a-zA-Z0-9_.-]
# Usage: sanitize_container_name "my project dir"
sanitize_container_name() {
    local name="$1"
    name=$(echo "$name" | tr -cd '[:alnum:]._-')
    # Ensure it starts with alphanumeric
    while [[ "$name" =~ ^[^[:alnum:]] ]]; do name="${name#?}"; done
    [ -z "$name" ] && name="project"
    echo "$name"
}

# Generate a random hex suffix for container names
generate_random_suffix() {
    printf '%04x%04x' $RANDOM $RANDOM
}

# Detect if a directory is a git worktree and return the main repo's .git directory path
# A worktree has a .git FILE (not directory) containing "gitdir: <path>"
# Returns (via stdout): "<git_common_dir>" if worktree, empty string otherwise
# Usage: main_git_dir=$(detect_git_worktree "/path/to/worktree")
detect_git_worktree() {
    local project_dir="$1"

    # Quick check: if .git is a directory (normal repo) or doesn't exist, not a worktree
    if [ ! -f "$project_dir/.git" ]; then
        return 0
    fi

    # Use git to reliably resolve paths (handles relative/absolute gitdir pointers)
    if ! command -v git >/dev/null 2>&1; then
        config_warning "Git worktree detected but 'git' is not installed on the host — git info will be unavailable in container"
        return 0
    fi

    # git rev-parse --git-common-dir gives us the shared .git directory
    local git_common_dir
    git_common_dir=$(git -C "$project_dir" rev-parse --git-common-dir 2>/dev/null) || return 0

    # Resolve to absolute path
    if [[ "$git_common_dir" != /* ]]; then
        git_common_dir=$(cd "$project_dir" && cd "$git_common_dir" && pwd)
    else
        git_common_dir=$(cd "$git_common_dir" && pwd)
    fi

    # Sanity check: the common dir should be a real .git directory
    if [ ! -d "$git_common_dir/objects" ] || [ ! -d "$git_common_dir/refs" ]; then
        return 0
    fi

    echo "$git_common_dir"
}

# Build Docker volume/bind args needed for git worktree support
# When the project is a git worktree, the .git file points to the main repo's
# .git directory which lives outside the project dir. We mount the main .git
# directory (read-only) at its real host path so the gitdir pointer resolves
# correctly inside the container.
#
# Read-only is intentional: it preserves the sandbox boundary (container only
# has write access to the mounted project directory). Read operations like
# git log, status, diff, and branch work. Write operations (commit, stash,
# fetch) will fail — run those on the host.
#
# Populates GIT_WORKTREE_ARGS array
# Usage: build_git_worktree_args "/path/to/project"
build_git_worktree_args() {
    local project_dir="$1"

    GIT_WORKTREE_ARGS=()

    local git_common_dir
    git_common_dir=$(detect_git_worktree "$project_dir")

    if [ -z "$git_common_dir" ]; then
        return 0
    fi

    config_info "Git worktree detected — mounting main .git directory (read-only) for git support"
    config_info "Main git directory: $git_common_dir"

    # Mount the main repo's .git directory at its real host path (read-only)
    GIT_WORKTREE_ARGS+=(-v "$git_common_dir:$git_common_dir:ro")
}

# Print the host's timezone name (e.g. Europe/Berlin); the container runs in UTC.
# Falls back to UTC when it cannot be determined.
host_timezone() {
    local zone="${TZ:-}"
    zone="${zone#:}"
    if [ -z "$zone" ]; then
        # Symlink into .../zoneinfo/ on macOS and most Linux distributions
        zone="$(readlink /etc/localtime 2>/dev/null || true)"
        case "$zone" in
            */zoneinfo/*) zone="${zone##*/zoneinfo/}" ;;
            *) zone="$(cat /etc/timezone 2>/dev/null || true)" ;;
        esac
    fi
    echo "${zone:-UTC}"
}

# Seconds to wait for the in-container OpenCode server to become ready
PRIVATE_SERVER_TIMEOUT=120

# Loopback address the private in-container OpenCode server binds to. It is
# deliberately not 127.0.0.1: with llm_interceptor_capture_local=true loopback is
# routed through the proxy (so a local model gets captured), and the NO_PROXY
# match is by host, not port. A server on a random 127.0.0.1 port would then be
# proxied too, and the TUI reports "Connection lost... Reconnecting to the server".
# The whole 127.0.0.0/8 block is loopback, so a second address costs nothing, and
# entrypoint.sh always lists this one in NO_PROXY.
PRIVATE_SERVER_HOST=127.0.0.2

# Starts a private OpenCode server inside the container and waits until it is
# ready; the scripts below begin with it. It sets $url, exports the server
# password (picked up by 'opencode --server') and stops the server on exit.
# V2's --standalone queries before providers finish loading (empty 'models')
# and gives up when a large session database slows startup ('stats'),
# so readiness is awaited explicitly before any command runs.
# Args: <host> <ready_path> <ready_pattern> <timeout_seconds> (consumed)
# shellcheck disable=SC2016 # expanded inside the container, not here
PRIVATE_SERVER_START='
host="$1"; ready_path="$2"; ready_pattern="$3"; timeout="$4"; shift 4
OPENCODE_SERVER_PASSWORD=$(head -c 24 /dev/urandom | od -An -tx1 | tr -d " \n")
export OPENCODE_SERVER_PASSWORD
log=$(mktemp)
opencode serve --hostname "$host" --port 0 >"$log" 2>&1 &
server_pid=$!
trap "kill $server_pid 2>/dev/null" EXIT
url=""
for _ in $(seq "$timeout"); do
    candidate=$(grep -oE "http://${host//./\\.}:[0-9]+" "$log" | head -n 1)
    if [ -n "$candidate" ] && curl -sf -u "opencode:$OPENCODE_SERVER_PASSWORD" "$candidate$ready_path" | grep -q "$ready_pattern"; then
        url="$candidate"
        break
    fi
    sleep 1
done
if [ -z "$url" ]; then
    echo "OpenCode server was not ready after ${timeout}s" >&2
    cat "$log" >&2
    exit 1
fi
'

# Runs an opencode command against a private server inside the container.
# Args: <host> <ready_path> <ready_pattern> <timeout_seconds> <opencode_args...>
# shellcheck disable=SC2016 # expanded inside the container, not here
PRIVATE_SERVER_SCRIPT="$PRIVATE_SERVER_START"'
opencode "$@" --server "$url"
'

# Runs the steps of a batch (see parse_batch_file) one after another against one
# private server, so the container and server start only once. Each step's
# 'opencode run' runs in the background and is waited for: the script is PID 1
# in the container, so only a trapped signal (Ctrl-C, docker stop) reaches it,
# and the trap passes it on to the running step and skips the remaining ones.
# Prints a summary to stderr and exits with the first failing step's status.
# Args: <host> <ready_path> <ready_pattern> <timeout_seconds> <keep_going> <total>
#       then per step: <label> <count> <count 'opencode run' args, message last>
# shellcheck disable=SC2016,SC2034 # expanded inside the container; used by callers that source this file
BATCH_SCRIPT="$PRIVATE_SERVER_START"'
keep_going="$1"; total="$2"; shift 2
child=""
interrupted=false
trap "interrupted=true; [ -n \"\$child\" ] && kill -TERM \"\$child\" 2>/dev/null" INT TERM
results=()
status=0
step=0
while [ "$#" -gt 0 ]; do
    label="$1"; count="$2"; shift 2
    step=$((step + 1))
    flags=("${@:1:count-1}")
    message="${*:count:1}"
    shift "$count"
    if [ "$interrupted" = true ] || { [ "$status" -ne 0 ] && [ "$keep_going" != true ]; }; then
        results+=("-  [$step/$total] $label (skipped)")
        continue
    fi
    printf "\n\033[0;34m▶\033[0m [%d/%d] %s\n" "$step" "$total" "$label" >&2
    opencode run "${flags[@]}" --server "$url" -- "$message" </dev/null &
    child=$!
    wait "$child"
    rc=$?
    # A trapped signal ends the first wait early: collect the step'"'"'s real status
    if [ "$interrupted" = true ]; then
        wait "$child" 2>/dev/null
    fi
    child=""
    if [ "$interrupted" = true ]; then
        results+=("✗ [$step/$total] $label (interrupted)")
        status=130
    elif [ "$rc" -eq 0 ]; then
        results+=("✓ [$step/$total] $label")
    else
        results+=("✗ [$step/$total] $label (exit $rc)")
        [ "$status" -eq 0 ] && status=$rc
    fi
done
printf "\nBatch summary:\n" >&2
printf "  %s\n" "${results[@]}" >&2
exit "$status"
'

# Command that runs OpenCode with a private in-container server.
# Takes a full opencode command and populates STANDALONE_CMD with it, e.g.
#   build_standalone_cmd opencode run --standalone "$@"
# Commands without --standalone are passed through untouched. While loopback is
# routed through the LLM interceptor, --standalone would put the client<->server
# link on a proxied 127.0.0.1 port, so the server is started on
# PRIVATE_SERVER_HOST instead and the client attached with --server.
# Needs load_config to have run.
# shellcheck disable=SC2034  # STANDALONE_CMD is used by callers that source this file
build_standalone_cmd() {
    STANDALONE_CMD=("$@")
    if [ "$LLM_INTERCEPTOR_SUPPORT" != true ] || [ "$LLM_INTERCEPTOR_CAPTURE_LOCAL" != true ]; then
        return 0
    fi

    local -a opencode_args=()
    local arg found=false
    for arg in "${@:2}"; do  # skip the leading "opencode"
        if [ "$found" = false ] && [ "$arg" = "--standalone" ]; then
            found=true
            continue
        fi
        opencode_args+=("$arg")
    done
    [ "$found" = true ] || return 0

    STANDALONE_CMD=(
        bash -c "$PRIVATE_SERVER_SCRIPT" private-server
        "$PRIVATE_SERVER_HOST" /health . "$PRIVATE_SERVER_TIMEOUT"
        "${opencode_args[@]}"
    )
}

# Run the interactive TUI inside a tmux session in the container.
# Prefixes STANDALONE_CMD (built by build_standalone_cmd) so the session's only
# pane runs it; tmux exits when OpenCode does. With several arguments tmux execs
# the command directly (no extra shell quoting). Terminal tools such as git-delta
# can then run next to OpenCode in a second tmux window (Ctrl-b c).
# Settings live in /etc/tmux.conf (see Dockerfile).
# Only used by the 'tmux' command — 'run' and scripted commands stay without it.
# shellcheck disable=SC2034  # STANDALONE_CMD is used by callers that source this file
wrap_in_tmux() {
    STANDALONE_CMD=(tmux new-session -s opencode -- "${STANDALONE_CMD[@]}")
}

# Parses a batch file for the 'batch' command into BATCH_STEPS (the per-step
# arguments of BATCH_SCRIPT) and BATCH_STEP_COUNT. A step starts at a line
# '@step [key=value ...]'; the lines up to the next '@step' are its message
# (surrounding blank lines trimmed). Lines before the first '@step' are ignored.
# Keys: agent=NAME, model=PROVIDER/MODEL[#VARIANT], session=LABEL (steps with the
# same label continue one conversation) and file=PATH (relative to the project
# directory, repeatable). Values cannot contain spaces.
# Usage: parse_batch_file <file> <project_dir> <default_agent> <default_model> <shared_session> [run_args...]
# run_args are passed to every step's 'opencode run'. Prints an error and
# returns 1 on invalid input.
# shellcheck disable=SC2034  # BATCH_STEPS/BATCH_STEP_COUNT are used by callers that source this file
parse_batch_file() {
    local batch_file="$1" project_dir="$2" default_agent="$3" default_model="$4" shared_session="$5"
    shift 5
    local -a run_args=("$@")
    BATCH_STEPS=()
    BATCH_STEP_COUNT=0

    if [ ! -f "$batch_file" ] || [ ! -r "$batch_file" ]; then
        config_error "Batch file not found or not readable: $batch_file"
        return 1
    fi

    # Read by add_batch_step (bash functions see their caller's locals)
    local batch_name run_id
    batch_name=$(basename "$batch_file")
    # Steps that share a session get the same explicit ID; 'opencode run --session'
    # creates it on first use. V2 accepts any ID that starts with "ses".
    run_id="$(date +%Y%m%d%H%M%S)$(generate_random_suffix)"
    local -a session_labels=()
    local header="" header_line=0 message=""

    local line line_no=0 in_step=false
    while IFS= read -r line || [ -n "$line" ]; do
        line_no=$((line_no + 1))
        line="${line%$'\r'}"
        if [[ "$line" =~ ^@step([[:space:]]|$) ]]; then
            if [ "$in_step" = true ]; then
                add_batch_step || return 1
            fi
            in_step=true
            header="${line#@step}"
            header_line=$line_no
            message=""
        elif [ "$in_step" = true ]; then
            message+="$line"$'\n'
        fi
    done < "$batch_file"
    if [ "$in_step" = true ]; then
        add_batch_step || return 1
    fi

    if [ "$BATCH_STEP_COUNT" -eq 0 ]; then
        config_error "No steps in $batch_file (a step starts with a line '@step [agent=NAME] ...')"
        return 1
    fi
}

# Helper of parse_batch_file: validates the step that ends here and appends it
# to BATCH_STEPS as <label> <count> <'opencode run' args, message last>.
add_batch_step() {
    local where="$batch_file:$header_line"
    local agent="$default_agent" model="$default_model" session=""
    local -a files=() tokens=()
    local token key value
    read -r -a tokens <<< "$header"
    for token in "${tokens[@]}"; do
        key="${token%%=*}"
        value="${token#*=}"
        if [ "$key" = "$token" ] || [ -z "$value" ]; then
            config_error "$where: expected key=value, got '$token'"
            return 1
        fi
        case "$key" in
            agent) agent="$value" ;;
            model) model="$value" ;;
            session)
                if [[ ! "$value" =~ ^[A-Za-z0-9_-]+$ ]]; then
                    config_error "$where: session labels may only contain letters, digits, '_' and '-': $value"
                    return 1
                fi
                session="$value"
                ;;
            file)
                if [[ "$value" = /* ]]; then
                    config_error "$where: file= must be relative to the project directory: $value"
                    return 1
                fi
                if [ ! -e "$project_dir/$value" ]; then
                    config_error "$where: file not found in the project directory: $value"
                    return 1
                fi
                files+=("$value")
                ;;
            *)
                config_error "$where: unknown key '$key' (expected agent, model, session or file)"
                return 1
                ;;
        esac
    done
    if [ -z "$session" ] && [ "$shared_session" = true ]; then
        session="batch"
    fi

    # Trim leading and trailing whitespace (blank lines around the message)
    message="${message#"${message%%[![:space:]]*}"}"
    message="${message%"${message##*[![:space:]]}"}"
    if [ -z "$message" ]; then
        config_error "$where: step has no message"
        return 1
    fi

    BATCH_STEP_COUNT=$((BATCH_STEP_COUNT + 1))
    local -a args=("${run_args[@]}")
    local label="agent ${agent:-(default)}"
    [ -n "$agent" ] && args+=(--agent "$agent")
    if [ -n "$model" ]; then
        args+=(--model "$model")
        label+=", model $model"
    fi
    local file
    for file in "${files[@]}"; do
        args+=(--file "$file")
    done

    if [ -n "$session" ]; then
        local index=-1 i
        for i in "${!session_labels[@]}"; do
            if [ "${session_labels[$i]}" = "$session" ]; then
                index=$i
                break
            fi
        done
        if [ "$index" -lt 0 ]; then
            index=${#session_labels[@]}
            session_labels+=("$session")
            args+=(--title "$batch_name: $session")
        fi
        args+=(--session "ses_ocdbatch${run_id}x${index}")
        label+=", session $session"
    else
        args+=(--title "$batch_name: step $BATCH_STEP_COUNT")
    fi

    args+=("$message")
    BATCH_STEPS+=("$label" "${#args[@]}" "${args[@]}")
}

# Build common Docker run arguments shared by run_opencode and run_auth
# Populates DOCKER_COMMON_ARGS array
# Usage: build_common_docker_args
build_common_docker_args() {
    # shellcheck disable=SC2034  # DOCKER_COMMON_ARGS is used by callers that source this file
    DOCKER_COMMON_ARGS=(
        --rm
        --network host
        -e "HOST_UID=$(id -u)"
        -e "HOST_GID=$(id -g)"
        -e "TERM=${TERM:-xterm-256color}"
        -e "LLM_INTERCEPTOR_SUPPORT=$LLM_INTERCEPTOR_SUPPORT"
        -e "LLM_INTERCEPTOR_PORT=$LLM_INTERCEPTOR_PORT"
        -e "LLM_INTERCEPTOR_CAPTURE_LOCAL=$LLM_INTERCEPTOR_CAPTURE_LOCAL"
        -e "PRIVATE_SERVER_HOST=$PRIVATE_SERVER_HOST"
        -e "GRAPHIFY_SUPPORT=$GRAPHIFY_SUPPORT"
        -e "MATT_POCOCK_SKILLS_SUPPORT=$MATT_POCOCK_SKILLS_SUPPORT"
        -e "SUBAGENT_EFFORT=$SUBAGENT_EFFORT"
    )

    # Pass terminal identification variables so applications inside the container
    # can detect the host terminal and use its capabilities correctly.
    # Required for kitty OSC 99 terminal-mediated desktop notifications, true-color
    # rendering, and other terminal-specific features. All are conditional so they
    # have no effect on non-kitty terminals.
    local term_var
    for term_var in TERM_PROGRAM TERM_PROGRAM_VERSION KITTY_WINDOW_ID COLORTERM; do
        if [ -n "${!term_var}" ]; then
            DOCKER_COMMON_ARGS+=(-e "$term_var=${!term_var}")
        fi
    done
}

# Build standard volume mount arguments for OpenCode directories
# Populates VOLUME_ARGS and CONTAINER_WORKDIR
# The project is mounted at a path derived from the host path (with $HOME stripped)
# so that OpenCode stores a unique, meaningful directory per project in its session DB.
# Pass config_writable=true when OpenCode must write to ~/.config/opencode (e.g. auth login).
# Usage: build_standard_volume_args "/path/to/project" [include_docker_socket] [config_writable]
build_standard_volume_args() {
    local project_dir="$1"
    local include_docker_socket="${2:-false}"
    local config_writable="${3:-false}"

    VOLUME_ARGS=()

    # Compute container-side mount path: strip $HOME prefix for portability
    # e.g. /home/user/projects/acme/frontend -> /projects/acme/frontend
    CONTAINER_WORKDIR=$(compute_container_path "$project_dir")

    # Project directory (read-write) — mounted at the computed path
    # Skipped when no project is given (e.g. auth) or when it resolves to $HOME itself
    if [ -n "$project_dir" ] && [ -n "$CONTAINER_WORKDIR" ]; then
        VOLUME_ARGS+=(-v "$project_dir:$CONTAINER_WORKDIR")
        build_git_worktree_args "$project_dir"
    fi

    # OpenCode configuration directory
    # Includes: opencode.json, AGENTS.md, .env, agent/, command/, plugin/, node_modules/, etc.
    # Read-only by default; writable during auth so OpenCode can persist opencode.json.
    if [ -d "$HOME/.config/opencode" ]; then
        if [ "$config_writable" = true ]; then
            VOLUME_ARGS+=(-v "$HOME/.config/opencode:/home/coder/.config/opencode")
        else
            VOLUME_ARGS+=(-v "$HOME/.config/opencode:/home/coder/.config/opencode:ro")
        fi
    else
        config_warning "OpenCode config directory not found at $HOME/.config/opencode"
    fi

    # V2 terminal client settings — re-mounted read-write on top of the config mount
    if [ "$config_writable" != true ] && [ -f "$OPENCODE_CLI_CONFIG" ]; then
        VOLUME_ARGS+=(-v "$OPENCODE_CLI_CONFIG:/home/coder/.config/opencode/cli.json")
    fi

    # OpenCode data directory (read-write for auth, logs, sessions, storage)
    if [ -d "$HOME/.local/share/opencode" ]; then
        VOLUME_ARGS+=(-v "$HOME/.local/share/opencode:/home/coder/.local/share/opencode")
    else
        config_warning "OpenCode data directory not found at $HOME/.local/share/opencode"
        config_info "You'll need to run 'opencode auth login' inside the container"
    fi

    # OpenCode state directory (read-write for selected model, prompt history, locks)
    if [ -d "$HOME/.local/state/opencode" ]; then
        VOLUME_ARGS+=(-v "$HOME/.local/state/opencode:/home/coder/.local/state/opencode")
    fi

    # OpenCode provider package cache (improves startup time and prevents API errors)
    # See: https://opencode.ai/docs/troubleshooting/#ai_apicallerror-and-provider-package-issues
    if [ -d "$HOME/.cache/opencode" ]; then
        VOLUME_ARGS+=(-v "$HOME/.cache/opencode:/home/coder/.cache/opencode")
    fi

    # Oh My OpenCode cache directory
    if [ -d "$HOME/.cache/oh-my-opencode" ]; then
        VOLUME_ARGS+=(-v "$HOME/.cache/oh-my-opencode:/home/coder/.cache/oh-my-opencode")
    fi

    # mitmproxy CA directory (only when LLM interception is enabled)
    # The CA is generated on the host by 'lli watch'; entrypoint.sh installs it into
    # the container's trust store at startup. Mounting it (rather than baking a CA
    # into the image) keeps a single CA shared by host and container.
    if [ "$LLM_INTERCEPTOR_SUPPORT" = true ]; then
        if [ -f "$HOME/.mitmproxy/mitmproxy-ca-cert.pem" ]; then
            VOLUME_ARGS+=(-v "$HOME/.mitmproxy:/home/coder/.mitmproxy:ro")
            config_info "LLM interception enabled — mitmproxy CA mounted, proxy expected on 127.0.0.1:$LLM_INTERCEPTOR_PORT"
        else
            config_warning "LLM interception enabled but no CA at $HOME/.mitmproxy/mitmproxy-ca-cert.pem"
            config_info "Run 'lli watch' once on the host to generate it, then relaunch"
        fi
    fi

    # MCP authentication directory (optional)
    if [ -d "$HOME/.mcp-auth" ]; then
        VOLUME_ARGS+=(-v "$HOME/.mcp-auth:/home/coder/.mcp-auth:ro")
    fi

    # Gradle home (optional) — shares the dependency and wrapper cache with the host
    # gradle.properties is re-mounted read-only on top so credentials cannot be rewritten
    if [ -d "$HOME/.gradle" ]; then
        VOLUME_ARGS+=(-v "$HOME/.gradle:/home/coder/.gradle")
    fi
    if [ -f "$HOME/.gradle/gradle.properties" ]; then
        VOLUME_ARGS+=(-v "$HOME/.gradle/gradle.properties:/home/coder/.gradle/gradle.properties:ro")
    fi

    # Maven repository (optional) — avoids re-downloading artifacts on every run
    if [ -d "$HOME/.m2" ]; then
        VOLUME_ARGS+=(-v "$HOME/.m2:/home/coder/.m2")
    fi

    # npm cache (optional) — speeds up npx-based local MCP servers and plugin installs
    if [ -d "$HOME/.npm" ]; then
        VOLUME_ARGS+=(-v "$HOME/.npm:/home/coder/.npm")
    fi

    # Bun install cache (optional)
    if [ -d "$HOME/.bun/install/cache" ]; then
        VOLUME_ARGS+=(-v "$HOME/.bun/install/cache:/home/coder/.bun/install/cache")
    fi

    # sbt, Coursier and Ivy caches (opt-in) — private, persistent and initially empty,
    # so sbt does not start cold in every --rm container and the host's own caches
    # stay out of the container's reach. Only for sbt projects: the setting is global,
    # and other projects should not get the directories created.
    if [ "$SBT_CACHE_SUPPORT" = true ] && is_sbt_project "$project_dir"; then
        if ensure_sbt_cache_dirs; then
            VOLUME_ARGS+=(
                -v "$SBT_CACHE_DIR/sbt:/home/coder/.sbt"
                -v "$SBT_CACHE_DIR/coursier:/home/coder/.cache/coursier"
                -v "$SBT_CACHE_DIR/ivy2:/home/coder/.ivy2"
            )
        else
            config_warning "Starting without the private sbt cache (check setting.sbt_cache_dir)"
        fi
    fi

    # uv package cache (opt-in) — private, persistent and initially empty, so wheels are
    # not downloaded again in every --rm container. Only for Python projects, for the same
    # reason as the sbt cache. The interpreters and tools baked into the image live in
    # ~/.local/share/uv and are deliberately not touched.
    # UV_LINK_MODE=copy: the cache mount and the venv (UV_PROJECT_ENVIRONMENT) are on
    # different filesystems, so uv could not hardlink anyway and would only warn about it.
    if [ "$UV_CACHE_SUPPORT" = true ] && is_python_project "$project_dir"; then
        if ensure_uv_cache_dirs; then
            VOLUME_ARGS+=(
                -v "$UV_PRIVATE_CACHE_DIR/uv:/home/coder/.cache/uv"
                -e "UV_LINK_MODE=copy"
            )
        else
            config_warning "Starting without the private uv cache (check setting.uv_cache_dir)"
        fi
    fi

    # Git configuration (optional) — ensures commits use the host user's name and email
    if command -v git >/dev/null 2>&1 && [ -f "$HOME/.gitconfig" ]; then
        VOLUME_ARGS+=(-v "$HOME/.gitconfig:/home/coder/.gitconfig:ro")
    fi

    # NPM configuration (optional)
    if [ -f "$HOME/.npmrc" ]; then
        VOLUME_ARGS+=(-v "$HOME/.npmrc:/home/coder/.npmrc:ro")
    fi

    # Claude Code compatibility directory (optional)
    # Provides fallback CLAUDE.md rules and ~/.claude/skills/ when no opencode equivalents exist
    if [ -d "$HOME/.claude" ]; then
        VOLUME_ARGS+=(-v "$HOME/.claude:/home/coder/.claude:ro")
    fi

    # Agent-compatible skills directory (optional)
    # OpenCode reads skills from ~/.agents/skills/<name>/SKILL.md
    # With Matt Pocock's skills enabled the entrypoint must add them to ~/.agents/skills,
    # which a read-only mount of the whole directory would block. The host's skills are
    # then mounted one by one (read-only) so the parent directory stays writable.
    if [ -d "$HOME/.agents" ]; then
        if [ "$MATT_POCOCK_SKILLS_SUPPORT" = true ]; then
            local host_skill
            for host_skill in "$HOME"/.agents/skills/*/; do
                [ -d "$host_skill" ] || continue
                host_skill="${host_skill%/}"
                VOLUME_ARGS+=(-v "$host_skill:/home/coder/.agents/skills/$(basename "$host_skill"):ro")
            done
        else
            VOLUME_ARGS+=(-v "$HOME/.agents:/home/coder/.agents:ro")
        fi
    fi

    # Docker socket (optional, for Docker-in-Docker operations)
    if [ "$include_docker_socket" = true ] && [ -S /var/run/docker.sock ]; then
        VOLUME_ARGS+=(-v /var/run/docker.sock:/var/run/docker.sock)
    fi
}

# ============================================
# CONFIG FILE OPERATIONS
# ============================================

# Check if config file exists
config_exists() {
    [ -f "$CONFIG_FILE" ]
}

# Initialize config file with header
init_config_file() {
    mkdir -p "$CONFIG_DIR"
    cat > "$CONFIG_FILE" << 'EOF'
# OpenCode Dockerized User Configuration
# Generated by setup.sh - edit manually or re-run setup.sh to modify

# Settings
# SSH Agent Forwarding (enables git over SSH in container)
# Automatically mounts SSH_AUTH_SOCK socket and passes the environment variable
# setting.ssh_agent_support=false

# LLM traffic interception (llm-interceptor / mitmproxy)
# Run 'lli watch' on the HOST — the container reaches it via --network host.
# When enabled, ~/.mitmproxy is mounted read-only and its CA is trusted inside the
# container, and HTTP_PROXY/HTTPS_PROXY are pointed at 127.0.0.1:<port>.
# See: https://pypi.org/project/llm-interceptor/
# setting.llm_interceptor_support=false
# setting.llm_interceptor_port=9090
# Set capture_local=true for a local model (llama-server, ollama): it stops exempting
# loopback from the proxy. lli also needs a matching glob to record it, e.g.
#   lli watch --include '*127.0.0.1*'
# setting.llm_interceptor_capture_local=false

# Graphify (per-project code knowledge graph for the graphify skill)
# Enabled by default. On launch the container registers the project-scoped
# OpenCode skill and builds the graph, then refreshes it incrementally.
# Set to false to skip that entirely (faster startup, no .opencode/skills/graphify).
# See: https://pypi.org/project/graphifyy/
# setting.graphify_support=true

# Matt Pocock's agent skills (grilling, TDD, code review, domain modelling, ...)
# When enabled, the skills staged in the image are copied to ~/.agents/skills inside
# the container, where OpenCode picks them up globally for every project. Each skill
# also becomes a slash command; run /setup-matt-pocock-skills once per repository.
# See: https://github.com/mattpocock/skills
# setting.matt_pocock_skills_support=false

# Reasoning effort for all subagents
# By default a subagent inherits the main session's model and effort. Set a variant
# name (low, medium, high, ... - see /models) to run every subagent at that effort;
# the main session is not affected. Models without that variant are left alone.
# setting.subagent_effort=low

# sbt / Coursier / Ivy caches (for Scala projects)
# Containers use --rm, so sbt would otherwise start cold on every run (boot dir,
# dependency resolution, compiler bridge). When enabled, private ~/.sbt, Coursier and
# ~/.ivy2 directories are kept in sbt_cache_dir, start empty (nothing is copied from the
# host) and are mounted read-write. The host's own caches are never exposed.
# Global setting, but only applied to sbt projects (a *.sbt file or
# project/build.properties in the project directory).
# Manage it with './opencode-dockerized.sh sbt-cache [seed|status|reset]'.
# setting.sbt_cache_support=false
# setting.sbt_cache_dir=~/.cache/opencode-dockerized

# uv package cache (for Python projects)
# Containers use --rm, so uv would otherwise download every wheel again on each run.
# When enabled, a private uv cache is kept in uv_cache_dir, starts empty (nothing is
# copied from the host) and is mounted read-write. The host's own cache is never exposed.
# Global setting, but only applied to Python projects (pyproject.toml, uv.lock,
# requirements.txt, setup.py, setup.cfg or Pipfile in the project directory).
# Manage it with './opencode-dockerized.sh uv-cache [seed|status|reset]'.
# setting.uv_cache_support=false
# setting.uv_cache_dir=~/.cache/opencode-dockerized

# Custom volume mounts (read-only by default)
# Format: mount.<name>=<host_path>:<container_path>[:rw]
# Examples:
#   mount.gitconfig=~/.gitconfig:/home/coder/.gitconfig
#   mount.ssh=~/.ssh:/home/coder/.ssh:rw
#   mount.gitignore_global=~/.config/git/gitignore_global:/home/coder/.config/git/gitignore_global

# Environment variables to pass from host to container
# Format: env.<name>=<variable_name>
# Examples:
#   env.aws_bedrock=AWS_BEARER_TOKEN_BEDROCK
#   env.context7=CONTEXT7_API_KEY
EOF
    config_success "Created config file at $CONFIG_FILE"
}

# Check that a value looks like an OpenCode model variant name (low, high, ...)
# Usage: is_valid_variant "low"
is_valid_variant() {
    [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]
}

# Load config file into arrays
load_config() {
    if ! config_exists; then
        config_warning "Config file not found at $CONFIG_FILE"
        return 1
    fi

    CUSTOM_MOUNTS=()
    CUSTOM_ENV_VARS=()

    # Read mounts (lines starting with "mount.")
    while IFS='=' read -r key value; do
        # Skip comments and non-mount lines
        [[ "$key" =~ ^[[:space:]]*# ]] && continue
        [[ "$key" =~ ^[[:space:]]*mount\. ]] || continue
        # Remove leading/trailing whitespace
        value="${value#"${value%%[![:space:]]*}"}"
        value="${value%"${value##*[![:space:]]}"}"
        [ -n "$value" ] && CUSTOM_MOUNTS+=("$value")
    done < "$CONFIG_FILE"

    # Read env vars (lines starting with "env.")
    while IFS='=' read -r key value; do
        [[ "$key" =~ ^[[:space:]]*# ]] && continue
        [[ "$key" =~ ^[[:space:]]*env\. ]] || continue
        # Remove leading/trailing whitespace
        value="${value#"${value%%[![:space:]]*}"}"
        value="${value%"${value##*[![:space:]]}"}"
        [ -n "$value" ] && CUSTOM_ENV_VARS+=("$value")
    done < "$CONFIG_FILE"

    # Read settings (lines starting with "setting.")
    SSH_AGENT_SUPPORT=false
    LLM_INTERCEPTOR_SUPPORT=false
    LLM_INTERCEPTOR_PORT=9090
    LLM_INTERCEPTOR_CAPTURE_LOCAL=false
    GRAPHIFY_SUPPORT=true
    MATT_POCOCK_SKILLS_SUPPORT=false
    SUBAGENT_EFFORT=""
    SBT_CACHE_SUPPORT=false
    UV_CACHE_SUPPORT=false
    while IFS='=' read -r key value; do
        [[ "$key" =~ ^[[:space:]]*# ]] && continue
        [[ "$key" =~ ^[[:space:]]*setting\. ]] || continue
        # Remove leading/trailing whitespace
        value="${value#"${value%%[![:space:]]*}"}"
        value="${value%"${value##*[![:space:]]}"}"
        [[ "$key" =~ ssh_agent_support ]] && [[ "$value" == "true" ]] && SSH_AGENT_SUPPORT=true
        [[ "$key" =~ llm_interceptor_support ]] && [[ "$value" == "true" ]] && LLM_INTERCEPTOR_SUPPORT=true
        [[ "$key" =~ llm_interceptor_port ]] && [[ "$value" =~ ^[0-9]+$ ]] && LLM_INTERCEPTOR_PORT="$value"
        [[ "$key" =~ llm_interceptor_capture_local ]] && [[ "$value" == "true" ]] && LLM_INTERCEPTOR_CAPTURE_LOCAL=true
        # Opt-out setting: enabled unless explicitly disabled with =false
        [[ "$key" =~ graphify_support ]] && [[ "$value" == "false" ]] && GRAPHIFY_SUPPORT=false
        [[ "$key" =~ matt_pocock_skills_support ]] && [[ "$value" == "true" ]] && MATT_POCOCK_SKILLS_SUPPORT=true
        if [[ "$key" =~ subagent_effort ]] && [ -n "$value" ]; then
            if is_valid_variant "$value"; then
                SUBAGENT_EFFORT="$value"
            else
                config_warning "Ignoring invalid setting.subagent_effort '$value'" >&2
            fi
        fi
        [[ "$key" =~ sbt_cache_support ]] && [[ "$value" == "true" ]] && SBT_CACHE_SUPPORT=true
        # Expand a leading ~ the same way custom mounts do; an empty value keeps the default
        if [[ "$key" =~ sbt_cache_dir ]] && [ -n "$value" ]; then
            SBT_CACHE_DIR="${value/#\~/$HOME}"
        fi
        [[ "$key" =~ uv_cache_support ]] && [[ "$value" == "true" ]] && UV_CACHE_SUPPORT=true
        if [[ "$key" =~ uv_cache_dir ]] && [ -n "$value" ]; then
            UV_PRIVATE_CACHE_DIR="${value/#\~/$HOME}"
        fi
    done < "$CONFIG_FILE"

    return 0
}

# Save current arrays to config file
save_config() {
    mkdir -p "$CONFIG_DIR"

    {
        echo "# OpenCode Dockerized User Configuration"
        echo "# Generated by setup.sh - edit manually or re-run setup.sh to modify"
        echo ""
        echo "# Settings"
        echo "# SSH Agent Forwarding (enables git over SSH in container)"
        echo "# Automatically mounts SSH_AUTH_SOCK socket and passes the environment variable"
        echo "setting.ssh_agent_support=$SSH_AGENT_SUPPORT"
        echo ""
        echo "# LLM traffic interception (llm-interceptor / mitmproxy)"
        echo "# Run 'lli watch' on the HOST; the container reaches it over --network host."
        echo "# Mounts ~/.mitmproxy read-only and trusts the CA inside the container."
        echo "# See: https://pypi.org/project/llm-interceptor/"
        echo "setting.llm_interceptor_support=$LLM_INTERCEPTOR_SUPPORT"
        echo "setting.llm_interceptor_port=$LLM_INTERCEPTOR_PORT"
        echo "# Set capture_local=true for a local model (llama-server, ollama): it stops"
        echo "# exempting loopback from the proxy. lli also needs a matching glob, e.g."
        echo "#   lli watch --include '*127.0.0.1*'"
        echo "setting.llm_interceptor_capture_local=$LLM_INTERCEPTOR_CAPTURE_LOCAL"
        echo ""
        echo "# Graphify (per-project code knowledge graph for the graphify skill)"
        echo "# Enabled by default; set to false to skip skill registration and graph builds."
        echo "# See: https://pypi.org/project/graphifyy/"
        echo "setting.graphify_support=$GRAPHIFY_SUPPORT"
        echo ""
        echo "# Matt Pocock's agent skills (grilling, TDD, code review, domain modelling, ...)"
        echo "# Copied to ~/.agents/skills inside the container, where OpenCode finds them"
        echo "# globally. Run /setup-matt-pocock-skills once per repository."
        echo "# See: https://github.com/mattpocock/skills"
        echo "setting.matt_pocock_skills_support=$MATT_POCOCK_SKILLS_SUPPORT"
        echo ""
        echo "# Reasoning effort (model variant) for all subagents, e.g. low. Empty: subagents"
        echo "# inherit the main session's effort. Models without that variant are left alone."
        echo "setting.subagent_effort=$SUBAGENT_EFFORT"
        echo ""
        echo "# sbt / Coursier / Ivy caches: private, initially empty directories, so sbt does"
        echo "# not start cold in every --rm container. The host's own caches are"
        echo "# never exposed. Manage with './opencode-dockerized.sh sbt-cache [seed|status|reset]'."
        echo "setting.sbt_cache_support=$SBT_CACHE_SUPPORT"
        echo "setting.sbt_cache_dir=$SBT_CACHE_DIR"
        echo ""
        echo "# uv package cache: a private, initially empty directory, so uv does not"
        echo "# download every wheel again in each --rm container. The host's own cache is"
        echo "# never exposed. Manage with './opencode-dockerized.sh uv-cache [seed|status|reset]'."
        echo "setting.uv_cache_support=$UV_CACHE_SUPPORT"
        echo "setting.uv_cache_dir=$UV_PRIVATE_CACHE_DIR"
        echo ""
        echo "# Custom volume mounts (read-only by default)"
        echo "# Format: mount.<name>=<host_path>:<container_path>[:rw]"

        if [ ${#CUSTOM_MOUNTS[@]} -gt 0 ]; then
            for i in "${!CUSTOM_MOUNTS[@]}"; do
                echo "mount.custom$(( i + 1 ))=${CUSTOM_MOUNTS[$i]}"
            done
        fi

        echo ""
        echo "# Environment variables to pass from host to container"
        echo "# Format: env.<name>=<variable_name>"

        if [ ${#CUSTOM_ENV_VARS[@]} -gt 0 ]; then
            for i in "${!CUSTOM_ENV_VARS[@]}"; do
                echo "env.custom$(( i + 1 ))=${CUSTOM_ENV_VARS[$i]}"
            done
        fi
    } > "$CONFIG_FILE"

    config_success "Saved configuration to $CONFIG_FILE"
}

# ============================================
# CONFIG PARSING (used at runtime by all scripts)
# ============================================

# Parse config file into global arrays
parse_config() {
    load_config || return 0  # Continue even if load fails
}

# Build docker volume mount arguments from CUSTOM_MOUNTS array
# Populates DOCKER_MOUNT_ARGS array with -v arguments
build_mount_args() {
    DOCKER_MOUNT_ARGS=()

    for mount in "${CUSTOM_MOUNTS[@]}"; do
        # Expand all occurrences of ~ to home directory
        mount="${mount//\~/$HOME}"

        # Extract host_path, container_path, and mode
        local host_path="${mount%%:*}"
        local rest="${mount#*:}"
        local container_path="${rest%:*}"
        local mode="${rest##*:}"

        # Validate mode is either not set or "rw"
        if [ "$mode" = "$container_path" ]; then
            # No mode specified, default to read-only
            DOCKER_MOUNT_ARGS+=(-v "$host_path:$container_path:ro")
        elif [ "$mode" = "rw" ]; then
            DOCKER_MOUNT_ARGS+=(-v "$host_path:$container_path:rw")
        else
            # Mode was specified, use it as-is
            DOCKER_MOUNT_ARGS+=(-v "$host_path:$container_path:$mode")
        fi
    done

    # Handle SSH agent forwarding if enabled
    if [ "$SSH_AGENT_SUPPORT" = true ]; then
        if [ -n "$SSH_AUTH_SOCK" ]; then
            if [ -S "$SSH_AUTH_SOCK" ]; then
                DOCKER_MOUNT_ARGS+=(-v "$SSH_AUTH_SOCK:$SSH_AUTH_SOCK")
            else
                config_warning "SSH agent support enabled but socket not found at $SSH_AUTH_SOCK"
            fi
        else
            config_warning "SSH agent support enabled but SSH_AUTH_SOCK is not set"
        fi
    fi
}

# Build docker environment variable arguments from CUSTOM_ENV_VARS array
# Populates DOCKER_ENV_ARGS array with -e arguments
build_env_args() {
    DOCKER_ENV_ARGS=()

    for var_name in "${CUSTOM_ENV_VARS[@]}"; do
        # Validate variable name matches expected pattern
        if ! [[ "$var_name" =~ ^[A-Z_][A-Z0-9_]*$ ]]; then
            config_warning "Invalid variable name in config: $var_name (must be uppercase with underscores, skipping)"
            continue
        fi

        # Get the value from the current environment
        local var_value="${!var_name}"

        # Only add if the variable is set in the environment
        if [ -n "$var_value" ]; then
            DOCKER_ENV_ARGS+=(-e "$var_name=$var_value")
        else
            config_warning "Environment variable '$var_name' not set in host environment (skipping)"
        fi
    done

    # Handle SSH agent forwarding if enabled
    if [ "$SSH_AGENT_SUPPORT" = true ]; then
        if [ -n "$SSH_AUTH_SOCK" ]; then
            DOCKER_ENV_ARGS+=(-e "SSH_AUTH_SOCK=$SSH_AUTH_SOCK")
        fi
    fi
}

# ============================================
# CONFIG MANAGEMENT (used by setup.sh)
# ============================================

# Add a mount entry to arrays and optionally save
# add_mount <host_path> <container_path> [rw]
add_mount() {
    local host_path="$1"
    local container_path="$2"
    local mode="${3:-}"

    if [ -z "$host_path" ] || [ -z "$container_path" ]; then
        config_error "add_mount requires host_path and container_path"
        return 1
    fi

    # Validate host path exists
    local expanded_path="${host_path/\~/$HOME}"
    if [ ! -e "$expanded_path" ]; then
        config_warning "Host path does not exist: $expanded_path"
    fi

    if [ -n "$mode" ] && [ "$mode" != "ro" ] && [ "$mode" != "rw" ]; then
        config_error "Invalid mode: $mode (must be 'ro' or 'rw')"
        return 1
    fi

    local mount_entry="$host_path:$container_path"
    [ -n "$mode" ] && mount_entry="$mount_entry:$mode"

    CUSTOM_MOUNTS+=("$mount_entry")
}

# Add an environment variable entry to arrays
# add_env_var <VARIABLE_NAME>
add_env_var() {
    local var_name="$1"

    if [ -z "$var_name" ]; then
        config_error "add_env_var requires variable name"
        return 1
    fi

    CUSTOM_ENV_VARS+=("$var_name")
}

# Remove a mount entry by index
# remove_mount <index>
remove_mount() {
    local index="$1"

    if [ -z "$index" ]; then
        config_error "remove_mount requires index"
        return 1
    fi

    if [ "$index" -lt 0 ] || [ "$index" -ge ${#CUSTOM_MOUNTS[@]} ]; then
        config_error "Invalid index: $index"
        return 1
    fi

    unset 'CUSTOM_MOUNTS[$index]'
    CUSTOM_MOUNTS=("${CUSTOM_MOUNTS[@]}")  # Reindex array
}

# Remove an env var entry by index
# remove_env_var <index>
remove_env_var() {
    local index="$1"

    if [ -z "$index" ]; then
        config_error "remove_env_var requires index"
        return 1
    fi

    if [ "$index" -lt 0 ] || [ "$index" -ge ${#CUSTOM_ENV_VARS[@]} ]; then
        config_error "Invalid index: $index"
        return 1
    fi

    unset 'CUSTOM_ENV_VARS[$index]'
    CUSTOM_ENV_VARS=("${CUSTOM_ENV_VARS[@]}")  # Reindex array
}

# ============================================
# INTERACTIVE PROMPTS (used by setup.sh)
# ============================================

# Suggest a container path based on host path
# suggest_container_path <host_path> [default]
suggest_container_path() {
    local host_path="$1"
    local default="${2:-/home/coder/$(basename "$host_path")}"

    # For common paths, suggest sensible defaults
    if [[ "$host_path" == *"/.gitconfig" ]]; then
        echo "/home/coder/.gitconfig"
    elif [[ "$host_path" == *"/.ssh" ]]; then
        echo "/home/coder/.ssh"
    elif [[ "$host_path" == *"/.config/git"* ]]; then
        echo "/home/coder/.config/git/$(basename "$host_path")"
    elif [[ "$host_path" == *"/.gradle"* ]]; then
        echo "/home/coder/.gradle/$(basename "$host_path")"
    else
        echo "$default"
    fi
}

# Ask user how to handle existing config
# Sets global: CONFIG_MODE ("append", "overwrite", or "skip")
prompt_config_mode() {
    if ! config_exists; then
        CONFIG_MODE="new"
        return 0
    fi

    echo ""
    config_info "Configuration file already exists at $CONFIG_FILE"

    PS3="Choose an option: "
    select mode in "Append (add new entries)" "Overwrite (replace config)" "Skip (keep existing)"; do
        case "$mode" in
            "Append (add new entries)")
                CONFIG_MODE="append"
                config_success "Will append new entries to existing config"
                break
                ;;
            "Overwrite (replace config)")
                CONFIG_MODE="overwrite"
                config_warning "Will replace existing config"
                break
                ;;
            "Skip (keep existing)")
                CONFIG_MODE="skip"
                config_info "Skipping config setup"
                break
                ;;
            *)
                config_error "Invalid option"
                ;;
        esac
    done
}

# Interactive mount addition
# Prompts user repeatedly until they enter a blank line
prompt_custom_mounts() {
    echo ""
    config_info "Configure custom volume mounts (optional)"
    echo "Enter host paths to mount in the container (read-only by default)"
    echo "Press Enter with empty input to finish"
    echo ""

    while true; do
        read -r -p "Host path: " host_path

        # Allow blank to exit
        if [ -z "$host_path" ]; then
            break
        fi

        # Expand ~ for validation
        local expanded_path="${host_path/\~/$HOME}"

        if [ ! -e "$expanded_path" ]; then
            config_warning "Path does not exist: $expanded_path"
            read -r -p "Continue anyway? (y/N): " proceed
            [[ "$proceed" =~ ^[Yy]$ ]] || continue
        fi

        # Suggest container path
        local suggested
        suggested=$(suggest_container_path "$host_path")
        read -r -p "Container path [$suggested]: " container_path
        container_path="${container_path:-$suggested}"

        # Ask about read-write
        read -r -p "Read-write? (y/N): " rw_mode
        local mode=""
        if [[ "$rw_mode" =~ ^[Yy]$ ]]; then
            mode="rw"
        fi

        # Add the mount
        add_mount "$host_path" "$container_path" "$mode"
        config_success "Added mount: $host_path -> $container_path${mode:+ ($mode)}"
        echo ""
    done
}

# Interactive environment variable addition
# Prompts user repeatedly until they enter a blank line
prompt_env_vars() {
    echo ""
    config_info "Configure environment variables (optional)"
    echo "Specify host environment variables to pass to the container"
    echo "Press Enter with empty input to finish"
    echo ""

    echo "Common examples:"
    echo "  AWS_BEARER_TOKEN_BEDROCK - AWS Bedrock API key"
    echo "  CONTEXT7_API_KEY - Context7 API key"
    echo ""

    while true; do
        read -r -p "Environment variable name: " var_name

        # Allow blank to exit
        if [ -z "$var_name" ]; then
            break
        fi

        # Validate variable name (basic check)
        if ! [[ "$var_name" =~ ^[A-Z_][A-Z0-9_]*$ ]]; then
            config_error "Invalid variable name: $var_name (must be uppercase with underscores)"
            continue
        fi

        # Check if variable is set in environment
        if [ -z "${!var_name}" ]; then
            config_warning "Variable '$var_name' is not set in current environment"
            read -r -p "Add anyway? (y/N): " proceed
            [[ "$proceed" =~ ^[Yy]$ ]] || continue
        fi

        # Add the variable
        add_env_var "$var_name"
        config_success "Added environment variable: $var_name"
        echo ""
    done
}

# Interactive SSH agent support prompt
# If SSH_AGENT_SUPPORT is already set (from a previous config), show current value
# and only ask if user wants to change it
prompt_ssh_agent_support() {
    echo ""
    config_info "SSH Agent Forwarding Support"

    if [ "$SSH_AGENT_SUPPORT" = true ]; then
        config_success "SSH agent forwarding is currently enabled"
        read -r -p "Keep SSH agent forwarding enabled? (Y/n): " ssh_agent
        if [[ "$ssh_agent" =~ ^[Nn]$ ]]; then
            SSH_AGENT_SUPPORT=false
            config_info "SSH agent forwarding support disabled"
        else
            config_success "SSH agent forwarding support remains enabled"
        fi
    else
        echo "Enable this if you use SSH agent forwarding for git operations over SSH."
        echo "This automatically mounts the SSH socket and passes the SSH_AUTH_SOCK variable."
        echo ""

        read -r -p "Enable SSH agent forwarding support? (y/N): " ssh_agent
        if [[ "$ssh_agent" =~ ^[Yy]$ ]]; then
            SSH_AGENT_SUPPORT=true
            config_success "SSH agent forwarding support enabled"
        else
            SSH_AGENT_SUPPORT=false
            config_info "SSH agent forwarding support disabled"
        fi
    fi
}

# Interactive LLM interceptor prompt
# If LLM_INTERCEPTOR_SUPPORT is already set (from a previous config), show current
# value and only ask if user wants to change it
prompt_llm_interceptor_support() {
    echo ""
    config_info "LLM Traffic Interception (https://pypi.org/project/llm-interceptor/)"

    if [ "$LLM_INTERCEPTOR_SUPPORT" = true ]; then
        config_success "LLM interception is currently enabled (port $LLM_INTERCEPTOR_PORT)"
        read -r -p "Keep LLM interception enabled? (Y/n): " lli
        if [[ "$lli" =~ ^[Nn]$ ]]; then
            LLM_INTERCEPTOR_SUPPORT=false
            config_info "LLM interception disabled"
            return
        fi
        config_success "LLM interception remains enabled"
    else
        echo "Captures the prompts and responses OpenCode exchanges with LLM providers."
        echo "You run 'lli watch' on the HOST in a separate terminal — the container"
        echo "reaches it on loopback because it already runs with --network host."
        echo "When enabled, ~/.mitmproxy is mounted read-only, its CA is trusted inside"
        echo "the container, and HTTP_PROXY/HTTPS_PROXY point at the proxy."
        echo ""
        echo "Requires 'lli' on the host: uv tool install llm-interceptor"
        echo ""

        read -r -p "Enable LLM traffic interception? (y/N): " lli
        if [[ ! "$lli" =~ ^[Yy]$ ]]; then
            LLM_INTERCEPTOR_SUPPORT=false
            config_info "LLM interception disabled"
            return
        fi
        LLM_INTERCEPTOR_SUPPORT=true
        config_success "LLM interception enabled"
    fi

    read -r -p "Proxy port [$LLM_INTERCEPTOR_PORT]: " lli_port
    if [ -n "$lli_port" ]; then
        if [[ "$lli_port" =~ ^[0-9]+$ ]] && [ "$lli_port" -ge 1 ] && [ "$lli_port" -le 65535 ]; then
            LLM_INTERCEPTOR_PORT="$lli_port"
        else
            config_warning "Invalid port '$lli_port' — keeping $LLM_INTERCEPTOR_PORT"
        fi
    fi

    echo ""
    echo "Are you pointing OpenCode at a local model (llama-server, ollama) on loopback?"
    echo "If so, loopback must NOT be exempted from the proxy — otherwise those calls"
    echo "never reach lli. Note this routes the container's pumlsrv through the proxy"
    echo "too, so pumlsrv needs 'lli watch' running."
    echo ""
    read -r -p "Capture traffic to local models on loopback? (y/N): " lli_local
    if [[ "$lli_local" =~ ^[Yy]$ ]]; then
        LLM_INTERCEPTOR_CAPTURE_LOCAL=true
        config_success "Loopback traffic will be proxied"
        config_info "lli records by URL filter — start it with a matching glob:"
        config_info "  lli watch --include '*127.0.0.1*' --include '*localhost*'"
    else
        LLM_INTERCEPTOR_CAPTURE_LOCAL=false
        config_info "Loopback exempted from the proxy"
    fi

    if [ ! -f "$HOME/.mitmproxy/mitmproxy-ca-cert.pem" ]; then
        config_warning "No mitmproxy CA found at $HOME/.mitmproxy/mitmproxy-ca-cert.pem"
        config_info "Run 'lli watch' once on the host to generate it"
    fi
}

# Interactive Graphify prompt
# GRAPHIFY_SUPPORT defaults to true, so the question is phrased as an opt-out
prompt_graphify_support() {
    echo ""
    config_info "Graphify Knowledge Graph (https://pypi.org/project/graphifyy/)"

    if [ "$GRAPHIFY_SUPPORT" = true ]; then
        config_success "Graphify is currently enabled"
        read -r -p "Keep Graphify enabled? (Y/n): " graphify
        if [[ "$graphify" =~ ^[Nn]$ ]]; then
            GRAPHIFY_SUPPORT=false
            config_info "Graphify disabled"
        else
            config_success "Graphify remains enabled"
        fi
    else
        echo "Graphify builds a per-project code knowledge graph that the 'graphify'"
        echo "OpenCode skill queries to navigate the codebase. When enabled, the skill is"
        echo "registered project-scoped in .opencode/skills/graphify/ on first launch and"
        echo "the graph is refreshed incrementally on every run."
        echo ""

        read -r -p "Enable Graphify support? (Y/n): " graphify
        if [[ "$graphify" =~ ^[Nn]$ ]]; then
            GRAPHIFY_SUPPORT=false
            config_info "Graphify disabled"
        else
            GRAPHIFY_SUPPORT=true
            config_success "Graphify support enabled"
        fi
    fi
}

# Interactive prompt for Matt Pocock's agent skills
# MATT_POCOCK_SKILLS_SUPPORT defaults to false, so the question is phrased as an opt-in
prompt_matt_pocock_skills_support() {
    echo ""
    config_info "Matt Pocock's Agent Skills (https://github.com/mattpocock/skills)"

    if [ "$MATT_POCOCK_SKILLS_SUPPORT" = true ]; then
        config_success "Matt Pocock's skills are currently enabled"
        read -r -p "Keep them enabled? (Y/n): " matt_pocock
        if [[ "$matt_pocock" =~ ^[Nn]$ ]]; then
            MATT_POCOCK_SKILLS_SUPPORT=false
            config_info "Matt Pocock's skills disabled"
        else
            config_success "Matt Pocock's skills remain enabled"
        fi
    else
        echo "A set of engineering and productivity skills (grilling, TDD, code review,"
        echo "domain modelling, spec and ticket flows). When enabled, the skills baked into"
        echo "the image are copied to ~/.agents/skills inside the container on every launch,"
        echo "where OpenCode picks them up for every project without touching the project"
        echo "directory. Each skill also becomes a slash command — run"
        echo "/setup-matt-pocock-skills once per repository before using the others."
        echo ""

        read -r -p "Enable Matt Pocock's skills? (y/N): " matt_pocock
        if [[ "$matt_pocock" =~ ^[Yy]$ ]]; then
            MATT_POCOCK_SKILLS_SUPPORT=true
            config_success "Matt Pocock's skills enabled"
        else
            MATT_POCOCK_SKILLS_SUPPORT=false
            config_info "Matt Pocock's skills disabled"
        fi
    fi
}

# Interactive prompt for the reasoning effort of subagents
# SUBAGENT_EFFORT defaults to empty, which leaves OpenCode's behavior unchanged
prompt_subagent_effort() {
    echo ""
    config_info "Reasoning effort for subagents"
    echo "By default a subagent runs with the main session's model and effort. Enter a"
    echo "variant name (e.g. low) to run all subagents at that effort instead. The main"
    echo "session is not affected, and models without that variant are left alone."
    echo ""

    local effort
    if [ -n "$SUBAGENT_EFFORT" ]; then
        read -r -p "Subagent effort [$SUBAGENT_EFFORT] (Enter to keep, '-' to inherit): " effort
        [ -z "$effort" ] && effort="$SUBAGENT_EFFORT"
    else
        read -r -p "Subagent effort (Enter to inherit): " effort
    fi

    if [ -z "$effort" ] || [ "$effort" = "-" ]; then
        SUBAGENT_EFFORT=""
        config_info "Subagents inherit the main session's effort"
    elif is_valid_variant "$effort"; then
        SUBAGENT_EFFORT="$effort"
        config_success "Subagents run at effort '$SUBAGENT_EFFORT'"
    else
        config_warning "Invalid effort '$effort' — keeping '${SUBAGENT_EFFORT:-inherit}'"
    fi
}

# Interactive prompt for the private sbt/Coursier/Ivy caches
# SBT_CACHE_SUPPORT defaults to false, so the question is phrased as an opt-in
prompt_sbt_cache_support() {
    echo ""
    config_info "sbt / Coursier / Ivy caches (Scala projects)"

    if [ "$SBT_CACHE_SUPPORT" = true ]; then
        config_success "The private sbt cache is currently enabled (in $SBT_CACHE_DIR)"
        read -r -p "Keep it enabled? (Y/n): " sbt_cache
        if [[ "$sbt_cache" =~ ^[Nn]$ ]]; then
            SBT_CACHE_SUPPORT=false
            config_info "Private sbt cache disabled"
        else
            config_success "Private sbt cache remains enabled"
        fi
    else
        echo "Containers use --rm, so sbt starts cold on every run: it re-boots, re-resolves"
        echo "dependencies and recompiles the compiler bridge. When enabled, private (initially"
        echo "empty) ~/.sbt, Coursier and ~/.ivy2 directories are kept in $SBT_CACHE_DIR."
        echo "Nothing is copied from the host and the host's own caches are never exposed."
        echo ""

        read -r -p "Enable the private sbt cache? (y/N): " sbt_cache
        if [[ "$sbt_cache" =~ ^[Yy]$ ]]; then
            SBT_CACHE_SUPPORT=true
            config_success "Private sbt cache enabled"
            read -r -p "Cache directory [$SBT_CACHE_DIR]: " sbt_cache_dir
            if [ -n "$sbt_cache_dir" ]; then
                SBT_CACHE_DIR="${sbt_cache_dir/#\~/$HOME}"
            fi
        else
            SBT_CACHE_SUPPORT=false
            config_info "Private sbt cache disabled"
        fi
    fi
}

# Interactive prompt for the private uv package cache
# UV_CACHE_SUPPORT defaults to false, so the question is phrased as an opt-in
prompt_uv_cache_support() {
    echo ""
    config_info "uv package cache (Python projects)"

    if [ "$UV_CACHE_SUPPORT" = true ]; then
        config_success "The private uv cache is currently enabled (in $UV_PRIVATE_CACHE_DIR)"
        read -r -p "Keep it enabled? (Y/n): " uv_cache
        if [[ "$uv_cache" =~ ^[Nn]$ ]]; then
            UV_CACHE_SUPPORT=false
            config_info "Private uv cache disabled"
        else
            config_success "Private uv cache remains enabled"
        fi
    else
        echo "Containers use --rm, so uv downloads every wheel again on each run. When"
        echo "enabled, a private (initially empty) uv cache is kept in $UV_PRIVATE_CACHE_DIR."
        echo "Nothing is copied from the host and the host's own cache is never exposed."
        echo ""

        read -r -p "Enable the private uv cache? (y/N): " uv_cache
        if [[ "$uv_cache" =~ ^[Yy]$ ]]; then
            UV_CACHE_SUPPORT=true
            config_success "Private uv cache enabled"
            read -r -p "Cache directory [$UV_PRIVATE_CACHE_DIR]: " uv_cache_dir
            if [ -n "$uv_cache_dir" ]; then
                UV_PRIVATE_CACHE_DIR="${uv_cache_dir/#\~/$HOME}"
            fi
        else
            UV_CACHE_SUPPORT=false
            config_info "Private uv cache disabled"
        fi
    fi
}

# Print current configuration (for debugging/info)
print_config() {
    echo ""
    echo "Current configuration:"
    echo "  Config file: $CONFIG_FILE"
    echo "  SSH agent forwarding: $SSH_AGENT_SUPPORT"
    echo "  LLM interception: $LLM_INTERCEPTOR_SUPPORT (port $LLM_INTERCEPTOR_PORT, capture_local $LLM_INTERCEPTOR_CAPTURE_LOCAL)"
    echo "  Graphify support: $GRAPHIFY_SUPPORT"
    echo "  Matt Pocock skills: $MATT_POCOCK_SKILLS_SUPPORT"
    echo "  Subagent effort: ${SUBAGENT_EFFORT:-(inherit)}"
    echo "  Private sbt cache: $SBT_CACHE_SUPPORT ($SBT_CACHE_DIR)"
    echo "  Private uv cache: $UV_CACHE_SUPPORT ($UV_PRIVATE_CACHE_DIR)"

    if [ ${#CUSTOM_MOUNTS[@]} -gt 0 ]; then
        echo ""
        echo "  Custom mounts:"
        for i in "${!CUSTOM_MOUNTS[@]}"; do
            echo "    [$i] ${CUSTOM_MOUNTS[$i]}"
        done
    else
        echo ""
        echo "  Custom mounts: (none)"
    fi

    if [ ${#CUSTOM_ENV_VARS[@]} -gt 0 ]; then
        echo ""
        echo "  Environment variables:"
        for i in "${!CUSTOM_ENV_VARS[@]}"; do
            echo "    [$i] ${CUSTOM_ENV_VARS[$i]}"
        done
    else
        echo ""
        echo "  Environment variables: (none)"
    fi
    echo ""
}

# ============================================
# SETUP ORCHESTRATION (used by setup.sh)
# ============================================

# Main entry point for interactive configuration setup
# Handles: mode selection, prompts, config persistence
interactive_config_setup() {
    prompt_config_mode

    case "$CONFIG_MODE" in
        skip)
            echo ""
            echo "Skipping custom configuration setup."
            echo "You can run setup.sh again later to configure custom mounts and environment variables."
            ;;
        append|overwrite)
            [ "$CONFIG_MODE" = "append" ] && load_config
            prompt_ssh_agent_support
            prompt_llm_interceptor_support
            prompt_graphify_support
            prompt_matt_pocock_skills_support
            prompt_subagent_effort
            prompt_sbt_cache_support
            prompt_uv_cache_support
            prompt_custom_mounts
            prompt_env_vars
            save_config
            print_config
            ;;
        new)
            read -r -p "Would you like to configure custom mounts and environment variables now? (y/N): " setup_custom
            if [[ "$setup_custom" =~ ^[Yy]$ ]]; then
                prompt_ssh_agent_support
                prompt_llm_interceptor_support
                prompt_graphify_support
                prompt_matt_pocock_skills_support
                prompt_subagent_effort
                prompt_sbt_cache_support
                prompt_uv_cache_support
                prompt_custom_mounts
                prompt_env_vars
                if [ ${#CUSTOM_MOUNTS[@]} -gt 0 ] || [ ${#CUSTOM_ENV_VARS[@]} -gt 0 ] || [ "$SSH_AGENT_SUPPORT" = true ] || [ "$LLM_INTERCEPTOR_SUPPORT" = true ] || [ "$GRAPHIFY_SUPPORT" != true ] || [ "$MATT_POCOCK_SKILLS_SUPPORT" = true ] || [ -n "$SUBAGENT_EFFORT" ] || [ "$SBT_CACHE_SUPPORT" = true ] || [ "$UV_CACHE_SUPPORT" = true ]; then
                    save_config
                    print_config
                else
                    config_info "No custom configuration added."
                fi
            else
                init_config_file
                config_info "You can run setup.sh again later to configure custom mounts and environment variables."
            fi
            ;;
    esac
}
