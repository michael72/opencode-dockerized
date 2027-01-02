# Agent Guidelines for OpenCode Dockerized

## Project Overview

Shell script-based Docker wrapper for running [OpenCode](https://opencode.ai) in secure, isolated containers. Sandboxes OpenCode so its blast radius is limited to the mounted project directory. Supports the [Oh My OpenCode](https://github.com/code-yeongyu/oh-my-opencode) plugin. All source is Bash shell scripts and a Dockerfile, plus two Python scripts (`usage-report.py`, `check-opencode-config.py`) and one OpenCode plugin (`subagent-effort.ts`) — no compiled code, no package manager files.

**Key files:**
- `opencode-dockerized.sh` — Main wrapper (build, run, tmux, auth, models, exec, mcp, plugin, stats, debug, update, config, clean commands)
- `config-lib.sh` — Shared library sourced by other scripts (config parsing, mount/env arg building, shared volume logic, interactive prompts). **Not executable directly.**
- `Dockerfile` — Container image (Debian bookworm-slim + Node.js/NVM + Java 21/SDKMAN + Bun + git-delta + bat + tmux with Sixel (built from source in a `tmux-build` stage) + d2 (D2 diagram CLI, release archive) + rsvg-convert + OpenCode V2 (`@opencode/cli`)). Also stages [Matt Pocock's skills](https://github.com/mattpocock/skills) under `/opt/matt-pocock-skills/.agents/skills`; `entrypoint.sh` copies them to `~/.agents/skills` and writes `.opencode/command/*.md` wrappers for the user-invoked ones when `setting.matt_pocock_skills_support` is on
- `entrypoint.sh` — Container entrypoint (UID/GID mapping, Docker socket permissions)
- `setup.sh` — First-time config directory initialization
- `SETUP.md` — User-facing guide to every `setup.sh` choice and its security implications. Update it when a prompt, setting, mount, or Dockerfile download changes
- `puml-show.sh` — Installed in the image as `/usr/local/bin/puml-show`: renders PlantUML in the terminal via `pumlcli -t png` + `img2sixel` (falls back to `pumlcli -t txt` when tmux reports no Sixel support)
- `d2-show.sh` — Installed in the image as `/usr/local/bin/d2-show`: renders D2 in the terminal via `d2` → SVG → `rsvg-convert` → `img2sixel` (falls back to d2's `txt` ASCII output when tmux reports no Sixel support). `d2` + `rsvg-convert` are also what the [d2 skill](https://github.com/michael72/d2-skill)'s `d2render` needs
- `delta-auto.sh` — Installed in the image as `/usr/local/bin/delta-auto` and set as `core.pager` in `/etc/gitconfig`: runs delta `--side-by-side` only if the smaller of added/removed lines is ≥ 25% of the changes, the terminal is ≥ 160 columns and ≤ 2000 lines changed; unified otherwise (`DELTA_SIDE_BY_SIDE=1|0` forces)
- `subagent-effort.ts` — OpenCode V2 plugin behind `setting.subagent_effort`, staged in the image under `/opt/opencode-plugins`; `entrypoint.sh` copies it to `/etc/opencode/plugins/subagent-effort/index.ts` when the setting is non-empty. Uses the experimental hook `experimental.model.resolve` to set the variant of sessions that have a parent
- `check-opencode-config.py` — Installed in the image as `/usr/local/bin/check-opencode-config`: `entrypoint.sh` runs it on the global and project `opencode.json(c)` before any `opencode` command and exits on a JSON syntax error, because OpenCode V2 silently ignores such a file. Accepts JSONC like OpenCode (comments, trailing commas); prints positions only, never content. Stdlib-only, Python 3.11 compatible
- `usage-report.py` — Report behind `stats daily|monthly` (sessions/tokens per period, read-only from OpenCode's SQLite database). Not in the image: the wrapper bypasses the entrypoint and passes its content to the container's `/usr/bin/python3 -I -c` (no network, only the data directory mounted), so it must stay stdlib-only and Python 3.11 compatible (that Python is a dependency of the `software-properties-common` package)
- `run-simple.sh` — Simplified alternative runner (uses shared logic from config-lib.sh)
- `config.example` — Example user config (INI-style), in `examples/`
- `batch.example.md` — Example batch file for the `batch` command, in `examples/`
- `.dockerignore` — Excludes non-essential files from Docker build context
- Completion scripts: `completions/{bash,zsh}.sh`

## Build / Test / Lint Commands

```bash
# Core operations
./opencode-dockerized.sh build          # Build Docker image (uses layer cache)
./opencode-dockerized.sh run [DIR]      # Run OpenCode (default: current dir)
./opencode-dockerized.sh tmux [DIR]     # Same as run, but inside a tmux session in the container
./opencode-dockerized.sh auth           # Authenticate OpenCode
./opencode-dockerized.sh models [DIR]   # List models available to configured providers
./opencode-dockerized.sh exec MSG       # Non-interactive prompt (opencode run)
./opencode-dockerized.sh batch FILE     # Run the @step prompts of FILE in turn (one container, one server)
./opencode-dockerized.sh mcp [ARGS]     # Manage MCP servers (default: list)
./opencode-dockerized.sh plugin [ARGS]  # Manage plugins (default: list)
./opencode-dockerized.sh stats [OPTS]   # Usage statistics
./opencode-dockerized.sh stats daily|monthly [--days N|--all] [--json]  # Sessions/tokens per day or month
./opencode-dockerized.sh debug [ARGS]   # Debug tools (default: paths)
./opencode-dockerized.sh update         # Update OpenCode (cache-busting rebuild)
./opencode-dockerized.sh version        # Show OpenCode version
./opencode-dockerized.sh config show    # Show parsed configuration
./opencode-dockerized.sh config edit    # Edit config in $EDITOR
./opencode-dockerized.sh config path    # Print config file path
./opencode-dockerized.sh sbt-cache [status|seed|reset]  # Manage the private sbt/Coursier/Ivy caches
./opencode-dockerized.sh uv-cache [status|seed|reset]   # Manage the private uv package cache
./opencode-dockerized.sh clean          # Remove Docker image
./opencode-dockerized.sh help           # Show help
DRY_RUN=true ./opencode-dockerized.sh run  # Print docker command without running

# Validation (no test framework exists — these are the only checks)
bash -n script.sh                       # Syntax-check one script
bash -n *.sh                            # Syntax-check all scripts
shellcheck script.sh                    # Lint one script (shellcheck not in repo; install separately)
shellcheck *.sh                         # Lint all scripts

# Docker operations
docker build -t opencode-dockerized:latest .                    # Manual build
docker build --no-cache -t opencode-dockerized:latest .         # Force rebuild (no cache)
docker run --rm opencode-dockerized:latest opencode --version   # Verify version
```

There are **no automated tests** — validate changes with `bash -n` and `shellcheck`.

## Code Style Guidelines

### File Header

Every executable shell script starts with:
```bash
#!/bin/bash
set -e  # Exit on first error
```

**Exception:** `config-lib.sh` is a library file sourced by callers — it must **not** use `set -e` to avoid affecting callers' error handling.

### Script Initialization

Resolve own directory (following symlinks), then source shared module:
```bash
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
source "$SCRIPT_DIR/config-lib.sh"
```

### Naming Conventions

| Type              | Convention         | Examples                                      |
|-------------------|--------------------|-----------------------------------------------|
| Shell scripts     | kebab-case.sh      | `opencode-dockerized.sh`, `run-simple.sh`     |
| Functions         | snake_case         | `check_docker()`, `build_image()`             |
| Constants         | UPPER_SNAKE        | `IMAGE_NAME`, `SCRIPT_DIR`, `CONFIG_DIR`      |
| Local variables   | lower_snake        | `project_dir`, `container_name`               |
| Global arrays     | UPPER_SNAKE        | `CUSTOM_MOUNTS=()`, `DOCKER_MOUNT_ARGS=()`   |
| Booleans          | UPPER_SNAKE=false  | `SSH_AGENT_SUPPORT=false`, `GRAPHIFY_SUPPORT=true` |
| Docker images     | kebab-case:tag     | `opencode-dockerized:latest`                  |
| Container names   | kebab-case-suffix  | `opencode-myproject-abc123`                   |

### Variable Handling

- **Always quote variables:** `"$variable"` not `$variable`
- **Command substitution:** `$()` not backticks
- **Declare and assign separately:** `local dir_name; dir_name=$(...)` (SC2155)
- **Absolute paths:** `SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"`
- **Defaults with `:=`:** `CONFIG_DIR="${CONFIG_DIR:-$HOME/.config/opencode-dockerized}"`
- **Color defaults in modules:** `: "${RED:='\033[0;31m'}"` (avoid overwriting caller-defined values)
- **Use arrays for Docker args:** Never build docker args as strings — use arrays and `"${array[@]}"`

### Color Output / Logging

```bash
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
print_error()   { echo -e "${RED}✗${NC} $1"; }
print_success() { echo -e "${GREEN}✓${NC} $1"; }
print_warning() { echo -e "${YELLOW}⚠${NC} $1"; }
print_info()    { echo -e "${BLUE}ℹ${NC} $1"; }
```

In `config-lib.sh`, use fallback wrappers that delegate to caller's functions if defined:
```bash
config_info() {
    if type print_info >/dev/null 2>&1; then print_info "$1"
    else echo -e "${BLUE}ℹ${NC} $1"; fi
}
```

### Error Handling

- Check prerequisites before operations (e.g., `check_docker`, `check_image` before Docker commands)
- Validate project directory exists before `cd`: `if [ ! -d "$dir" ]; then print_error ...; exit 1; fi`
- Print explicit error with `print_error()` then `exit 1`
- Suppress expected failures: `2>/dev/null || true`
- Graceful fallback in parsers: `load_config || return 0`
- Wrap `docker run` in error-handling: `if ! docker run ...; then print_error ...; exit 1; fi`
- Always use `read -r` to prevent backslash interpretation (SC2162)
- Validate env var names from config: `[[ "$var_name" =~ ^[A-Z_][A-Z0-9_]*$ ]]`

### Shared Logic (config-lib.sh)

All volume mount logic lives in `config-lib.sh` to eliminate duplication:
- `build_standard_volume_args "$project_dir" [include_docker_socket]` — populates `VOLUME_ARGS` array
- `build_common_docker_args` — populates `DOCKER_COMMON_ARGS` array (--rm, --network host, UID/GID, TERM)
- `ensure_opencode_dirs` — creates required host directories
- `check_image "$IMAGE_NAME"` — validates Docker image exists
- `sanitize_container_name "$name"` — strips invalid Docker container name characters
- `generate_random_suffix` — produces random hex for unique container names
- `build_standalone_cmd opencode ... --standalone ...` — populates `STANDALONE_CMD`. Every command that uses `--standalone` goes through it: while `llm_interceptor_capture_local=true` loopback is proxied, so the private server is started on `$PRIVATE_SERVER_HOST` (`127.0.0.2`, always in the container's `NO_PROXY`) and the client attached with `--server`. Otherwise the command is unchanged
- `PRIVATE_SERVER_START` — in-container snippet that starts a private `opencode serve` on `$PRIVATE_SERVER_HOST` and waits until it is ready (sets `$url`). `PRIVATE_SERVER_SCRIPT` (one command, used by `models`/`stats`) and `BATCH_SCRIPT` (`batch`: runs each step's `opencode run --server "$url"`, stops on the first failure unless `--keep-going`, prints a summary) start with it
- `parse_batch_file FILE PROJECT_DIR AGENT MODEL SHARED_SESSION [run_args...]` — parses a batch file (`@step key=value ...` lines, message below) into `BATCH_STEPS`/`BATCH_STEP_COUNT` and validates it on the host. Steps with the same `session=` label get one explicit `--session ses_ocdbatch...` ID (V2 creates a session on first use for any ID that starts with `ses`)
- `host_timezone` — prints the host's timezone name (the container runs in UTC); used by `stats daily|monthly`
- `wrap_in_tmux` — prefixes `STANDALONE_CMD` with `tmux new-session -s opencode --`. Called only by the `tmux` command (`run` with a tmux wrapper); `run`, `run-simple.sh` and scripted commands don't use it. tmux settings are in `/etc/tmux.conf`, written by the Dockerfile

### Main Entry Point Pattern

```bash
main() {
    check_docker
    local command="${1:-run}"
    shift || true
    case "$command" in
        run)    check_config; run_opencode "$@" ;;
        build)  build_image ;;
        config) show_config "$@" ;;
        clean)  clean_image ;;
        help|--help|-h) show_help ;;
        *)      print_error "Unknown command: $command"; show_help; exit 1 ;;
    esac
}
main "$@"
```

### Config File Format

INI-style (`key.name=value`), parsed with `while IFS='=' read -r key value` loops:
```ini
setting.ssh_agent_support=true
setting.llm_interceptor_support=false
setting.llm_interceptor_port=9090
setting.llm_interceptor_capture_local=false
setting.graphify_support=true
setting.matt_pocock_skills_support=false
setting.subagent_effort=
setting.sbt_cache_support=false
setting.sbt_cache_dir=~/.cache/opencode-dockerized
setting.uv_cache_support=false
setting.uv_cache_dir=~/.cache/opencode-dockerized
mount.gitconfig=~/.gitconfig:/home/coder/.gitconfig
env.aws_bedrock=AWS_BEARER_TOKEN_BEDROCK
```

Boolean settings default to `false` and are only enabled by an exact `=true`. Opt-out
settings invert that: they default to `true` and are only disabled by an exact `=false`
(`setting.graphify_support`). Each new setting needs wiring in five places in
`config-lib.sh`: the globals block, `load_config`, `save_config`, `init_config_file`, and
a `prompt_*` function registered in `interactive_config_setup`. Settings the entrypoint
acts on also need an `-e` entry in `build_common_docker_args`.

### Dockerfile Conventions

- Base image: `debian:bookworm-slim` (pinned, not `latest`)
- Parameterize tool versions via `ARG`: `ARG NVM_VERSION=v0.40.1`, `ARG JAVA_VERSION=21.0.5-tem`
- Clean apt cache in same RUN layer: `&& rm -rf /var/lib/apt/lists/*`
- Install Docker CLI only (`docker-ce-cli`), never the daemon
- System packages as root; dev tools (NVM, SDKMAN, uv, Bun) as non-root `coder` user
- Non-root user: `useradd -m -s /bin/bash -u 1000 coder`
- Create NVM default symlink for PATH: `ln -sf $(dirname $(which node)) $NVM_DIR/default`
- Cache-busting `ARG OPENCODE_BUILD_TIME` only used by `update`, not regular `build`
- Use official installers from trusted sources

### Security Rules

- Config files mounted read-only (`:ro`); data directories read-write
- **Never commit:** `.env`, `auth.json`, `*.pem`, `*.key`, credentials
- Docker socket: mount host socket, no privileged mode, handle GID dynamically in entrypoint
- Run as non-root `coder` inside container; map UID/GID to match host via `entrypoint.sh`
- Use `--rm` for automatic container cleanup; `--network host` for simplicity
- Custom user mounts default to read-only
- Only pass environment variables explicitly listed in config
- Container names sanitized to prevent injection via directory names

## Volume Mounts Reference

| Host Path | Container Path | Mode | Purpose |
|-----------|---------------|------|---------|
| `$PROJECT_DIR` | `$PROJECT_DIR` (with `$HOME` stripped) | rw | Project files |
| `~/.config/opencode/` | `/home/coder/.config/opencode/` | ro | Config, skills, agents (rw during `auth`) |
| `~/.config/opencode/cli.json` | `/home/coder/.config/opencode/cli.json` | rw | V2 terminal client settings, layered over the ro config mount |
| `~/.local/share/opencode/` | `/home/coder/.local/share/opencode/` | rw | Auth database, sessions |
| `~/.local/state/opencode/` | `/home/coder/.local/state/opencode/` | rw | Selected model, prompt history, locks |
| `~/.cache/opencode/` | `/home/coder/.cache/opencode/` | rw | Provider cache |
| `~/.cache/oh-my-opencode/` | `/home/coder/.cache/oh-my-opencode/` | rw | Plugin cache |
| `~/.gradle/` | `/home/coder/.gradle/` | rw | Gradle dependency + wrapper cache |
| `~/.gradle/gradle.properties` | `/home/coder/.gradle/gradle.properties` | ro | Credentials, layered over the cache mount |
| `~/.m2/` | `/home/coder/.m2/` | rw | Maven repository |
| `~/.npm/` | `/home/coder/.npm/` | rw | npm cache for `npx`-based local MCP servers |
| `~/.bun/install/cache/` | `/home/coder/.bun/install/cache/` | rw | Bun install cache |
| `~/.claude/` | `/home/coder/.claude/` | ro | Claude Code compat: CLAUDE.md rules, skills/ |
| `~/.agents/` | `/home/coder/.agents/` | ro | Agent-compatible skills (skills/<name>/SKILL.md). With `setting.matt_pocock_skills_support` on, each `~/.agents/skills/<name>/` is mounted ro individually instead, so the entrypoint can add the staged skills next to them (a host skill of the same name wins) |
| `$SBT_CACHE_DIR/sbt` | `/home/coder/.sbt` | rw | With `setting.sbt_cache_support`, and only when the project is an sbt build (`is_sbt_project`): private `~/.sbt` that starts empty (never the host's own directory, nothing is copied from it) |
| `$SBT_CACHE_DIR/coursier` | `/home/coder/.cache/coursier` | rw | Same setting: private, initially empty Coursier cache |
| `$SBT_CACHE_DIR/ivy2` | `/home/coder/.ivy2` | rw | Same setting: private, initially empty `~/.ivy2`. `SBT_CACHE_DIR` defaults to `~/.cache/opencode-dockerized` (`setting.sbt_cache_dir`) |
| `$UV_PRIVATE_CACHE_DIR/uv` | `/home/coder/.cache/uv` | rw | With `setting.uv_cache_support`, and only when the project is a Python project (`is_python_project`): private uv cache that starts empty (never the host's own directory, nothing is copied from it). Also sets `UV_LINK_MODE=copy`. `UV_PRIVATE_CACHE_DIR` defaults to `~/.cache/opencode-dockerized` (`setting.uv_cache_dir`); the interpreters/tools in the image's `~/.local/share/uv` are not touched |
| `/var/run/docker.sock` | `/var/run/docker.sock` | rw | Docker socket |
