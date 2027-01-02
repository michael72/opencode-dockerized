# OpenCode Dockerized - Secure Sandbox Environment

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

Run OpenCode in a secure, isolated Docker container with controlled access to your projects. This setup provides OpenCode with just enough access to be useful while maintaining strong security boundaries.

## Table of Contents

- [Security Features](#-security-features)
- [Prerequisites](#-prerequisites)
- [Quick Start](#-quick-start)
- [Usage](#-usage)
- [Configuration](#-configuration)
- [Portability & Sharing](#-portability--sharing)
- [Advanced Usage](#-advanced-usage)
- [Performance Optimizations](#-performance-optimizations)
- [Testcontainers Support](#-testcontainers-support)
- [Troubleshooting](#-troubleshooting)
- [File Reference](#-file-reference)

## 🔒 Security Features

- **Isolated Environment** - OpenCode only has access to the mounted project directory
- **Read-only Configuration** - All configuration files are mounted read-only (except session storage)
- **Session Persistence** - Logs and project session data persist across container restarts
- **Non-root User** - Runs as non-root user with UID/GID matching your host user
- **Limited Blast Radius** - Commands like `rm -rf .` only affect the project directory, not your entire system

## 📋 Prerequisites

1. **Docker** installed and running
2. **Optional configuration files** (if you have them):
   - `~/.gradle/gradle.properties` - Gradle configuration
   - `~/.npmrc` - NPM configuration

**No local OpenCode installation required!** Authentication and all OpenCode operations run through Docker.

## 🚀 Quick Start

### First-Time Setup

```bash
# 1. Navigate to the setup directory
cd /path/to/opencode-dockerized

# 2. Run setup script (creates config directories, installs globally)
./setup.sh

# 3. Build the Docker image
opencode-dockerized build

# 4. Authenticate with your LLM provider (no local OpenCode needed!)
opencode-dockerized auth

# 5. Run OpenCode in your project (from any directory!)
opencode-dockerized run
# or
opencode-dockerized run /path/to/your/project
```

### Authentication

**No local OpenCode installation required!** You can authenticate directly through Docker:

```bash
# Authenticate with your LLM provider (Anthropic, OpenAI, etc.)
./opencode-dockerized.sh auth

# This will:
# - Run 'opencode auth login' inside the container
# - Save credentials to ~/.local/share/opencode on your host
# - Make authentication available to all future OpenCode runs
```

Your authentication is stored on the host machine and persists across container restarts.

### Daily Usage

```bash
# Run in current directory (works from anywhere after setup)
opencode-dockerized run

# Run in specific project
opencode-dockerized run ~/projects/my-app

# Check version
opencode-dockerized version

# Update OpenCode
opencode-dockerized update
```

### Global Installation

The `setup.sh` script offers to install `opencode-dockerized` globally by creating a symlink in `~/.local/bin`. This means you can run `opencode-dockerized` from any directory without navigating to the project first.

See [SETUP.md](SETUP.md) for every choice `setup.sh` offers and the security implications of each.

If you skipped global installation during setup, you can do it manually:

```bash
# Create symlink (one-time)
mkdir -p ~/.local/bin
ln -sf /path/to/opencode-dockerized/opencode-dockerized.sh ~/.local/bin/opencode-dockerized

# Ensure ~/.local/bin is in PATH (add to ~/.bashrc or ~/.zshrc if not)
export PATH="$HOME/.local/bin:$PATH"
```

### Create an Alias (Alternative)

If you prefer aliases over the global symlink:

```bash
# For Bash users - add to ~/.bashrc
echo "alias ocd='/path/to/opencode-dockerized/opencode-dockerized.sh'" >> ~/.bashrc
echo "alias ocdr='/path/to/opencode-dockerized/opencode-dockerized.sh run'" >> ~/.bashrc
source ~/.bashrc

# For Zsh users - add to ~/.zshrc
echo "alias ocd='/path/to/opencode-dockerized/opencode-dockerized.sh'" >> ~/.zshrc
echo "alias ocdr='/path/to/opencode-dockerized/opencode-dockerized.sh run'" >> ~/.zshrc
source ~/.zshrc

# Then use it anywhere
cd ~/my-project
ocd run
```

### Shell Completion (Optional)

Autocompletion support is available for both Bash and Zsh:

**For Bash:**
```bash
# Source the completion file
source /path/to/opencode-dockerized/completions/bash.sh

# Or add to ~/.bashrc for permanent installation
echo "source /path/to/opencode-dockerized/completions/bash.sh" >> ~/.bashrc
```

**For Zsh:**
```bash
# Source the completion file
source /path/to/opencode-dockerized/completions/zsh.sh

# Or add to ~/.zshrc for permanent installation
echo "source /path/to/opencode-dockerized/completions/zsh.sh" >> ~/.zshrc

# For system-wide installation (requires sudo)
sudo cp /path/to/opencode-dockerized/completions/zsh.sh /usr/local/share/zsh/site-functions/_opencode-dockerized
```

After installation, you'll get:
- Command completion (`run`, `build`, `update`, `version`, `auth`, `models`, `exec`, `batch`, `mcp`, `plugin`, `stats`, `debug`, `config`, `clean`, `help`)
- Subcommand completion for `config` (`show`, `edit`, `path`)
- Directory completion for the `run` command
- Helpful descriptions for each command
- Works with `opencode-dockerized.sh`, the global `opencode-dockerized` command, and the `ocd` alias

## 📖 Usage

### Available Commands

```bash
opencode-dockerized build          # Build Docker image
opencode-dockerized auth           # Authenticate with LLM provider
opencode-dockerized run [DIR]      # Run OpenCode (default: current dir)
opencode-dockerized tmux [DIR]     # Same, inside a tmux session (review sessions)
opencode-dockerized models         # List available models
opencode-dockerized exec "..."     # Non-interactive prompt
opencode-dockerized batch FILE     # Run several prompts/agents in turn (see Batch Runs)
opencode-dockerized mcp list       # MCP servers and their status
opencode-dockerized plugin list    # Loaded plugins
opencode-dockerized stats --days 7 # Usage statistics
opencode-dockerized stats daily    # Sessions and tokens per day (see Usage Reports)
opencode-dockerized stats monthly  # Sessions and tokens per month
opencode-dockerized debug paths    # Resolved data/config/cache paths
opencode-dockerized update         # Update OpenCode version
opencode-dockerized version        # Show version
opencode-dockerized config show    # Show parsed configuration
opencode-dockerized config edit    # Edit config in $EDITOR
opencode-dockerized config path    # Print config file path
opencode-dockerized clean          # Remove the Docker image
opencode-dockerized help           # Show help
```

### Dry Run Mode

Preview the `docker run` command without executing it:

```bash
DRY_RUN=true opencode-dockerized run /path/to/project
```

This prints the full Docker command with all volume mounts, environment variables, and flags — useful for debugging configuration issues.

### Usage Reports

`stats daily` and `stats monthly` list sessions, subagent sessions, tokens and cost per
period, in your host's timezone. They cover all projects.

```bash
opencode-dockerized stats daily             # Last 30 days
opencode-dockerized stats daily --days 7    # Last 7 days (0 = today)
opencode-dockerized stats monthly           # Whole history
opencode-dockerized stats daily --all --json
```

A session counts in every period it was active in, so the rows can add up to more sessions
than the total. Tokens OpenCode spends in the background (e.g. generating session titles)
are not included. The reports read OpenCode's session database directly, so a future
OpenCode version that changes its layout may break them.

### Batch Runs

`batch` runs several prompts non-interactively, one after another, each with its own agent
(and optionally model). All steps run in **one** container against **one** private OpenCode
server, so the container and server start only once. A batch file is plain text: each step
starts with an `@step` line, and the lines up to the next `@step` are its message (Markdown
included). Lines before the first `@step` are ignored.

```text
@step agent=plan session=feature
Write an implementation plan for the TODO in src/auth.ts into PLAN.md.

@step agent=build session=feature model=anthropic/claude-sonnet-5-5
Implement PLAN.md and run the tests.

@step agent=build
Review the uncommitted changes and list problems in REVIEW.md.
```

```bash
cd /path/to/project
opencode-dockerized batch steps.md --auto                 # stop at the first failing step
opencode-dockerized batch steps.md --auto --keep-going    # run all steps regardless
DRY_RUN=true opencode-dockerized batch steps.md --auto    # show each step's 'opencode run'
```

Step keys (`key=value`, values without spaces):

| Key | Meaning |
|-----|---------|
| `agent=NAME` | Agent for this step (`--agent`) |
| `model=PROVIDER/MODEL[#VARIANT]` | Model for this step (`--model`) |
| `session=LABEL` | Steps with the same label continue one conversation; steps without a label each get a new session |
| `file=PATH` | Attach a file (relative to the project directory); may be repeated |

Options after the file name:

- `--keep-going` — run the remaining steps after a step fails (default: skip them)
- `--shared-session` — steps without `session=` all share one session
- `--agent NAME`, `--model MODEL` — defaults for steps without `agent=`/`model=`
- anything else is passed to every step's `opencode run`, e.g. `--auto`, `--archived`,
  `--thinking`, `--format json`. `--session`, `--continue`, `--fork` and `--title` are refused:
  `batch` sets sessions and titles itself (titles: `<file>: step N` or `<file>: <label>`)

Notes:

- The project directory is the current directory, as for `exec`; the batch file can live anywhere.
- No one can answer permission prompts, so pass `--auto` for steps that edit files or run
  commands. The container sandbox is what keeps that acceptable.
- Steps without a shared session hand their work on through files in the project (e.g. `PLAN.md`).
- Progress and a summary go to stderr, so `--format json` output on stdout stays parsable. The exit
  status is that of the first failing step (130 when interrupted with Ctrl-C or `docker stop`,
  which ends the running step and skips the rest).
- See [`examples/batch.example.md`](examples/batch.example.md).

### Alternative Runners

**Simple Runner**:
```bash
./run-simple.sh /path/to/your/project
```

### Inside the Container

Once OpenCode starts:

```bash
# Initialize OpenCode for the project
/init

# Ask questions about your code
How is authentication handled in @src/auth.ts

# Make changes
Add error handling to the login function

# Create plans before implementing
<TAB>  # Switch to Plan mode
Let's add a new feature for user profiles
```

#### tmux session

`ocd tmux [DIR]` is `run` with a tmux wrapper: OpenCode starts inside a tmux session named
`opencode` in the container, and the session ends when OpenCode exits. Use it for review
sessions where you want a shell next to OpenCode, e.g. for `git diff` / `git log` paged through
[git-delta](https://github.com/dandavison/delta). Plain `run` does not use tmux.

| Keys | Action |
|------|--------|
| `Ctrl-b c` | New window with a shell (same project directory) |
| `Ctrl-b n` / `Ctrl-b p` | Next / previous window |
| `Ctrl-b d` | Detach — this stops the container, as nothing stays attached |

The settings in `/etc/tmux.conf` are tuned for the TUI: no Esc delay, truecolor, mouse passed
through to OpenCode (hold Shift to select text natively in most terminals), and OSC 52 clipboard.
If you already run tmux on the host, this is a tmux inside a tmux: press `Ctrl-b` twice to
send the prefix to the inner one.

tmux is built from source with **Sixel** support (Debian's package has none), so graphical output
such as PlantUML diagrams from `pumlcli` can be shown in a pane. It needs a Sixel-capable host
terminal (e.g. WezTerm, foot, Konsole, mlterm, Windows Terminal, recent xterm with `-ti vt340`);
tmux detects this itself. Terminal definitions for WezTerm, Alacritty, mlterm etc.
come from `ncurses-term` (`foot` is compiled in the Dockerfile, bookworm lacks it); for an unknown `TERM` the entrypoint falls back to `xterm-256color`
(tmux would otherwise fail with *missing or unsuitable terminal*). Check with `tmux display -p '#{client_termfeatures}'` inside the
session; `sixel` must be listed.

#### Diffs with git-delta

git in the container pages through `delta-auto` (set in `/etc/gitconfig`; a `core.pager` in your
own `~/.gitconfig` takes precedence). It shows a diff **side-by-side** only when that helps and
**unified** otherwise:

| Side-by-side when all of these hold | Default | Override |
|---|---|---|
| The smaller of added / removed lines is at least this share of all changed lines (so pure additions, deletions or "mostly new code" stay unified) | 25 % | `DELTA_AUTO_MIN_SHARE` |
| The terminal is at least this wide | 160 columns | `DELTA_AUTO_MIN_COLUMNS` |
| At most this many lines changed (a long `git log -p` reads better unified) | 2000 | `DELTA_AUTO_MAX_LINES` |

`DELTA_SIDE_BY_SIDE=1 git diff` (or `=0`) forces a view. The decision covers the whole output of one
git command, not each file. Also set: `interactive.diffFilter = delta --color-only` (colored
`git add -p`) and `delta.navigate = true` (`n` / `N` jump between files).

To draw a diagram, run `puml-show` in a shell window (`Ctrl-b c`):

```bash
puml-show docs/architecture.puml          # Sixel image in the terminal
puml-show -w 1200 docs/architecture.puml  # scaled to 1200 px wide (-H: height)
cat diagram.puml | puml-show              # from STDIN
puml-show -a diagram.puml                 # ASCII art instead (pumlcli -t txt)
```

It renders through `pumlcli` as PNG and converts it with `img2sixel`. If the tmux client does not
report Sixel support it falls back to ASCII art; `-s` forces Sixel. Outside tmux, Sixel is assumed.

[D2](https://d2lang.com) diagrams work the same way with `d2-show`:

```bash
d2-show docs/architecture.d2              # Sixel image in the terminal
d2-show -w 1200 -l elk docs/flow.d2       # scaled, ELK layout instead of dagre
echo 'a -> b: hello' | d2-show            # from STDIN
d2-show -a docs/architecture.d2           # ASCII art instead (d2 txt output)
d2-show -d docs/architecture.d2           # dark theme (200), unless the source sets one
```

It renders the root board with `d2` to SVG, rasterizes it with `rsvg-convert` (d2's own PNG
export would need a Chromium download) and converts it with `img2sixel`; the Sixel / ASCII
fallback is the same as for `puml-show`. See [D2 Diagrams](#d2-diagrams-d2-skill) for the skill. tmux reports success however OpenCode exits, so `ocd tmux`
cannot show OpenCode's exit status.

## 🔧 Configuration

### Environment Variables

Create a `.env` file (copy from `examples/.env.example`):

```bash
# Project directory to work on
PROJECT_DIR=/home/youruser/projects/myproject

# User/Group IDs (auto-detected by default)
HOST_UID=1000
HOST_GID=1000

# Terminal type
TERM=xterm-256color
```

### Volume Mounts

| Host Path | Container Path | Mode | Purpose |
|-----------|---------------|------|---------|
| `$PROJECT_DIR` | `$PROJECT_DIR` (with `$HOME` stripped) | read-write | Your project files |
| `~/.config/opencode/` | `/home/coder/.config/opencode/` | read-only | OpenCode & oh-my-opencode config, skills, commands, agents |
| `~/.config/opencode/cli.json` | `/home/coder/.config/opencode/cli.json` | read-write | OpenCode V2 terminal client settings |
| `~/.local/share/opencode/` | `/home/coder/.local/share/opencode/` | read-write | Auth database, logs, sessions, storage |
| `~/.local/state/opencode/` | `/home/coder/.local/state/opencode/` | read-write | Selected model, prompt history, locks |
| `~/.cache/opencode/` | `/home/coder/.cache/opencode/` | read-write | Provider package cache |
| `~/.cache/oh-my-opencode/` | `/home/coder/.cache/oh-my-opencode/` | read-write | Oh My OpenCode cache |
| `~/.gradle/gradle.properties` | `/home/coder/.gradle/gradle.properties` | read-only | Gradle config (optional) |
| `~/.npmrc` | `/home/coder/.npmrc` | read-only | NPM config (optional) |
| `~/.mcp-auth/` | `/home/coder/.mcp-auth/` | read-only | MCP authentication (optional) |

#### Migrating V1 `tui.json` settings

OpenCode V2 replaces V1's `tui.json(c)` with a single global `~/.config/opencode/cli.json`
([migration guide](https://opencode.ai/v2/docs/migrate-v1/#terminal-client-configuration)).
V2 only migrates `tui.json` automatically when `cli.json` does not exist yet, but the wrapper
creates an empty `cli.json` before the first run so it can be mounted read-write over the
read-only config directory. **The wrapper therefore never starts this migration on its own.**

To keep your V1 terminal settings, do one of the following before (or after) your first run:

- Run a native V2 `opencode` once on the host with no `cli.json` present, and let it migrate `tui.json`.
- Or move the settings into `~/.config/opencode/cli.json` by hand, following the
  [CLI settings reference](https://opencode.ai/v2/docs/cli/config/).

Project-local `tui.json` files are not migrated; V2 client settings are global only.

### Custom Global Configuration (Optional)

**Advanced Users:** You can configure custom volume mounts and environment variables to be automatically mounted in the container for all projects. This is useful for:

- **SSH agent forwarding**: Enable `setting.ssh_agent_support=true` for secure git over SSH (recommended)
- **Global git configuration**: Mount `~/.gitconfig` and global gitignore
- **Environment variables**: Pass API keys and other credentials

#### Getting Started with Custom Global Config

```bash
# During setup, you'll be prompted to add custom mounts and env vars
./setup.sh

# Or manually edit the config file
~/.config/opencode-dockerized/config
```

#### Config Format

Configuration is stored in `~/.config/opencode-dockerized/config` (INI format):

```ini
# Settings (built-in features)
# Format: setting.<name>=<value>
setting.ssh_agent_support=true
setting.llm_interceptor_support=false
setting.llm_interceptor_port=9090
setting.graphify_support=true
setting.matt_pocock_skills_support=false
setting.subagent_effort=
setting.sbt_cache_support=false
setting.sbt_cache_dir=~/.cache/opencode-dockerized
setting.uv_cache_support=false
setting.uv_cache_dir=~/.cache/opencode-dockerized

# Custom volume mounts (read-only by default)
# Format: mount.<name>=<host_path>:<container_path>[:rw]
mount.gitconfig=~/.gitconfig:/home/coder/.gitconfig

# Environment variables to pass from host to container
# Format: env.<name>=<VARIABLE_NAME>
env.aws_bedrock=AWS_BEARER_TOKEN_BEDROCK
env.context7=CONTEXT7_API_KEY
```

#### Examples

**Example 1: Git configuration with SSH agent forwarding (Recommended)**
```ini
setting.ssh_agent_support=true
mount.gitconfig=~/.gitconfig:/home/coder/.gitconfig
```

**Example 2: API keys and credentials**
```ini
env.aws_bedrock=AWS_BEARER_TOKEN_BEDROCK
env.context7=CONTEXT7_API_KEY
```

**Note:** 
- **SSH Agent Support**: Use `setting.ssh_agent_support=true` instead of manually mounting `~/.ssh` or passing `SSH_AUTH_SOCK`
- Mounts are **read-only by default** (append `:rw` for read-write)
- Paths use `~` which is expanded to your home directory at runtime
- Environment variables must be set in your host environment to be passed
- Re-run `./setup.sh` anytime to update your custom configuration

## 🌍 Portability & Sharing

**This setup is fully portable!** It uses `$HOME` instead of hardcoded paths and works across different users and systems.

### How to Share

**Method 1: Git Repository (Recommended)**

```bash
git init
git add .
git commit -m "Initial OpenCode Docker setup"
git remote add origin <your-repo-url>
git push -u origin main
```

Users can then:
```bash
git clone <your-repo-url>
cd opencode-dockerized
./setup.sh              # Sets up config + installs globally
opencode-dockerized build
opencode-dockerized run
```

**Method 2: Archive Distribution**

```bash
tar -czf opencode-docker.tar.gz opencode-dockerized/
```

Users extract and run:
```bash
tar -xzf opencode-docker.tar.gz
cd opencode-dockerized
./setup.sh              # Sets up config + installs globally
opencode-dockerized build
```

**Method 3: Docker Hub**

```bash
docker build -t yourusername/opencode-dockerized:latest .
docker push yourusername/opencode-dockerized:latest
```

Update scripts to use `yourusername/opencode-dockerized:latest`

### Platform Compatibility

- **Linux**: Works out of the box
- **macOS**: Works with Docker Desktop
- **Windows (WSL2)**: Works in WSL2 terminal
- **Windows (Native)**: Use WSL2 instead

### What to Share

✅ Safe to share:
- Dockerfile
- Shell scripts
- Documentation
- .gitignore

❌ Never share:
- `.env` file with secrets
- Personal `auth.json`
- Personal `opencode.json` (may contain API keys)
- Personal `.gradle/gradle.properties`
- Personal `.npmrc`

## 🔍 Advanced Usage

### Oh My OpenCode Support

The container includes full support for [Oh My OpenCode](https://github.com/code-yeongyu/oh-my-opencode), the popular OpenCode plugin that provides specialized agents, LSP/AST tools, and productivity features.

**Pre-installed tools for oh-my-opencode:**
- **Bun** - Fast JavaScript runtime (preferred by oh-my-opencode)
- **ast-grep** - AST-aware code search and replace
- **tmux** - Terminal multiplexer for background agents and interactive sessions
- **lsof** - Port detection for tmux integration

**To use oh-my-opencode:**

1. Install the plugin on your host:
   ```bash
   bunx oh-my-opencode install
   ```

2. Your config at `~/.config/opencode/` is automatically mounted (read-only)

3. The cache directory `~/.cache/oh-my-opencode/` is mounted for persistence

**Features that work in Docker:**
- ✅ Sisyphus orchestrator agent
- ✅ Background agents (explore, librarian, oracle)
- ✅ AST-grep search/replace tools
- ✅ LSP tools (if language servers are installed)
- ✅ Tmux integration for interactive sessions
- ✅ All built-in skills and commands

For more information, see the [Oh My OpenCode documentation](https://github.com/code-yeongyu/oh-my-opencode).

### Graphify Support

The image ships [graphify](https://pypi.org/project/graphifyy/), which builds a code
knowledge graph the `graphify` OpenCode skill queries to navigate a codebase. Unlike the
other integrations it is **enabled by default**.

On every launch the entrypoint either

- registers the skill project-scoped (`.opencode/skills/graphify/`, inside the writable
  project mount) and builds the graph for the first time, or
- re-registers it when the image ships a newer graphify than the stamp in
  `.opencode/skills/graphify/.graphify_version`, then refreshes the graph, or
- refreshes an existing graph incrementally (`graphify . --update`).

It then generates the report and the slash command, neither of which the graphify CLI
produces on its own:

- **`graphify-out/GRAPH_REPORT.md`** (plus `graph.html`) via `graphify cluster-only .
  --no-label`. A build stops at `graph.json` and `.graphify_analysis.json`; the
  human-readable report only comes from the clustering step. `--no-label` leaves
  communities as `Community N` rather than calling an LLM to name them, so startup needs
  no API key, spends no tokens and makes no network calls — the same reason the build
  runs with `--code-only`. Run `graphify label .` inside the container to name them once
  a provider is configured.
- **`/graphify`** via `.opencode/command/graphify.md`. `graphify opencode install` writes
  a *skill*, which the model may call as a tool, but OpenCode reads slash commands from
  `{command,commands}/**/*.md` — so nothing registers `/graphify` on its own. The file is
  written once and your edits to it are kept; delete it to get the default back. It has
  to live in the project because `~/.config/opencode` is mounted read-only.

OpenCode V2 plugins must `export default { id, setup }`, but `graphify opencode install`
still writes the V1 form (`.opencode/plugins/graphify.js` plus a `"plugin"` entry in
`.opencode/opencode.json`), which V2 reports as "Plugin must export a default definition
with an id and an effect or setup function". On every launch the entrypoint therefore
rewrites that file as a V2 plugin (same reminder, hooked on the `shell` tool) and removes the
now-redundant `"plugin"` entry — V2 discovers `.opencode/plugins/*.js` on its own and would
otherwise try to install the path as an npm package. A JSONC `opencode.json` is left alone
with a hint.

All steps are non-fatal: a failure prints a hint and OpenCode starts anyway.

**To disable it** (e.g. for a huge repository where the initial build is slow, or when you
do not want `.opencode/skills/graphify/` written into the project), answer "n" when
`./setup.sh` asks, or set it manually in `~/.config/opencode-dockerized/config`:

```ini
setting.graphify_support=false
```

With graphify disabled nothing is registered and no graph is built or updated. The setting
reaches the container as the `GRAPHIFY_SUPPORT` environment variable, which the entrypoint
checks before touching graphify at all.

Everything graphify writes is project-local and regenerable, so it is usually worth adding
to the project's `.gitignore`:

```gitignore
/graphify-out/
/.opencode/command/graphify.md
/.opencode/plugins/graphify.js
/.opencode/opencode.json
/.opencode/skills/graphify/
```

### Private sbt Cache (Scala projects)

Containers run with `--rm`, so sbt would start cold on every launch: it re-boots, re-resolves
dependencies and recompiles the Zinc compiler bridge, which can add tens of seconds before the
first `sbt test` even starts. Mounting your host's `~/.sbt` read-write would fix that, but then
the container could plant a global sbt plugin or a tampered jar that your host sbt later runs.
This opt-in setting keeps **private, initially empty cache directories** instead:

```ini
setting.sbt_cache_support=true
setting.sbt_cache_dir=~/.cache/opencode-dockerized   # optional, this is the default
```

or answer "y" when `./setup.sh` asks. The setting is global, but the mounts are only added for
sbt projects: the project directory must contain `build.sbt` (or any other `*.sbt` file) or
`project/build.properties`. Other projects are left alone and never get the directories created.
On the first sbt session, empty `sbt/`, `coursier/` and `ivy2/` directories are created below
`sbt_cache_dir` and mounted read-write at `/home/coder/.sbt`, `/home/coder/.cache/coursier` and
`/home/coder/.ivy2`. Nothing is copied from the host (your own caches are usually large and full
of artifacts of unrelated projects) and nothing is ever copied back to it: the first session
downloads what it needs, and later sessions reuse it.

```bash
./opencode-dockerized.sh sbt-cache status   # enabled? where? how big?
./opencode-dockerized.sh sbt-cache seed     # create the empty directories now instead of on first run
./opencode-dockerized.sh sbt-cache reset    # empty the directories, keeping them in place
```

Things to know:

- Because the private `~/.sbt` starts empty, your host's sbt configuration is not visible in the
  container: no `1.0/credentials`, `repositories` file or global plugins. Builds that need a
  private repository must be configured in the project itself or inside the private directory
  (`<sbt_cache_dir>/sbt`). The flip side is that your credentials are not exposed to the agent.
- Directories left over from an earlier version that copied the host's caches are kept as they
  are. Run `sbt-cache reset` to empty them.
- This does not change the project's shared `target/` directory. If the container's JDK
  (Temurin 21) differs from the host's, Zinc may still recompile when you switch sides.

### Private uv Cache (Python projects)

Containers run with `--rm`, so `uv sync` / `uv run` download every wheel again on each launch (the
project environment lives inside the container at `/home/coder/.venv`). Mounting your host's
`~/.cache/uv` read-write would fix that, but then the container could plant a tampered wheel that
your host uv later installs. This opt-in setting keeps a **private, initially empty cache directory** instead:

```ini
setting.uv_cache_support=true
setting.uv_cache_dir=~/.cache/opencode-dockerized   # optional, this is the default
```

or answer "y" when `./setup.sh` asks. The mount is only added for Python projects: the project
directory must contain `pyproject.toml`, `uv.lock`, `requirements.txt`, `setup.py`, `setup.cfg` or
`Pipfile`. On the first such session, an empty `uv/` directory is created below `uv_cache_dir`
and mounted read-write at `/home/coder/.cache/uv`. Nothing is copied from the host's uv cache and
nothing is ever copied back to it: the first session downloads what it needs, and later
sessions reuse it.

```bash
./opencode-dockerized.sh uv-cache status   # enabled? where? how big?
./opencode-dockerized.sh uv-cache seed     # create the empty directory now instead of on first run
./opencode-dockerized.sh uv-cache reset    # empty the directory, keeping it in place
```

Things to know:

- The packages are still installed into the (fresh) environment of each container, but from the
  cache instead of the network. The container sets `UV_LINK_MODE=copy`, because the cache and the
  environment are on different filesystems and cannot be hardlinked.
- A directory left over from an earlier version that copied the host's cache is kept as it is.
  Run `uv-cache reset` to empty it. The Python interpreters and tools baked into the image
  (`~/.local/share/uv`) are not affected.

### Matt Pocock's Agent Skills

The image also stages [Matt Pocock's agent skills](https://github.com/mattpocock/skills) —
a set of engineering and productivity disciplines (`grilling`, `tdd`, `code-review`,
`domain-modeling`, `to-spec`, `to-tickets`, `triage`, …). They are **opt-in**:

```ini
setting.matt_pocock_skills_support=true
```

or answer "y" when `./setup.sh` asks. The setting reaches the container as the
`MATT_POCOCK_SKILLS_SUPPORT` environment variable, which the entrypoint checks before
touching anything.

When enabled, the entrypoint copies the skills to `~/.agents/skills/` inside the
container on every launch. That path matters: OpenCode scans
`~/.agents/skills/**/SKILL.md` and `~/.claude/skills/**/SKILL.md` globally, on top of the
project-local `.opencode/`, `.claude/` and `.agents/` directories. `~/.config/opencode` is
mounted read-only, so `~/.agents` is the only *global* skill location the container can
write to — the skills themselves never touch the project, unlike the project-scoped
registration graphify needs. The container runs with `--rm`, so the copy is fresh on every
launch and nothing is left behind on the host. If you have your own `~/.agents/skills/`
on the host, its skills are mounted read-only one by one next to the copied ones (a host
skill with the same name as a Matt Pocock skill wins).

OpenCode does register every discovered skill as a command of its own name, so typing a
skill name in full always works. Its TUI, however, skips skill-sourced entries when it
builds the `/` autocomplete list, so a skill never *appears* in the menu — you have to
know the name already. The entrypoint therefore also writes a one-line wrapper command
into the project's `.opencode/command/` for each skill upstream marks
`disable-model-invocation` (its flag for "only the human invokes this" — 22 of the 37,
`setup-matt-pocock-skills` among them). Those show up in the menu like any other command.
The model-invoked skills are deliberately left out: the model reaches them through the
`skill` tool on its own, and 15 more entries would bury the built-in commands.

```bash
# Once per repository — sets up the issue tracker, triage labels and domain doc layout
# that the engineering skills read from
/setup-matt-pocock-skills

# Then, e.g.
/grill-me
/to-tickets
/triage

# Model-invoked skills have no menu entry, but still run when typed in full
/tdd
/code-review
```

The wrappers live in the project rather than under `$HOME` for a practical reason:
OpenCode treats every config directory as an npm root and background-installs
`@opencode-ai/plugin` (~60 MB) into it. In a `--rm` container a `~/.opencode` would
re-download that on every launch, while the project directory keeps it. Each file is
written only if missing, so your edits survive; delete one to get the default back. They
are regenerable, so they belong in the project's `.gitignore` next to graphify's:

```gitignore
/.opencode/command/
```

The skills are installed at **build** time with the upstream installer
(`npx skills@latest add mattpocock/skills --skill '*' --agent opencode --global`), so they
are pinned to whatever the repository's default branch had when the image was built.
`./opencode-dockerized.sh update` refreshes them along with OpenCode; a plain `build` reuses
the cached layer.

**Alternative without rebuilding the image:** run the same installer on the host, then mount
the result. `skills --global` always writes to `~/.agents/skills` on the host, which is not
mounted by default, so add the mount yourself:

```ini
mount.agent_skills=~/.agents:/home/coder/.agents
```

That route also lets you install only some of the skills (`--skill tdd --skill code-review`)
and update them with `npx skills@latest update` without a rebuild.

### Subagent Effort

By default an OpenCode subagent (`explore`, `general`, your own) runs with the main session's
model **and** reasoning effort. To run all subagents at a lower effort:

```ini
setting.subagent_effort=low
```

or enter `low` when `./setup.sh` asks. The value is the name of a model variant. Leave it empty
to keep OpenCode's default. The image must have been built with this feature, so run
`./opencode-dockerized.sh build` once after updating this repository.

- The main session keeps the effort you selected.
- A model that does not offer the variant is left alone, so its subagents inherit as before.
- It overrides a variant set on an individual agent (`"model": "provider/model#high"`). For
  different efforts per agent, leave the setting empty and use `#variant` in each agent's `model`.
- OpenCode has no setting for this, so the entrypoint installs a small plugin
  (`subagent-effort.ts`) into the container's `/etc/opencode/plugins/`. Your own config and the
  project are not touched. The plugin uses the hook `experimental.model.resolve` (tested with
  OpenCode 2.7.0), which a later release may change.

The model that writes session titles is separate, and OpenCode does have a config option for it. In
`~/.config/opencode/opencode.json`, use any `provider/model` with an optional `#variant`, including a
local model:

```json
{
  "agents": {
    "title": { "model": "ollama/gemma3:4b" }
  }
}
```

A local server on the host's loopback address is reachable, because the container uses the host network.

### D2 Diagrams (d2-skill)

The image ships the [D2](https://github.com/d2lang/d2) CLI (`d2`, latest release at build time)
and `rsvg-convert`, which is everything the [d2 skill](https://github.com/michael72/d2-skill)
needs: SVG and ASCII (`txt`) come from `d2` itself, PNG from `rsvg-convert` (the skill's
`d2render` rasterizes the SVG with it, as `d2`'s own PNG export would want to download
Chromium). The `dagre` and `elk` layout engines are built into `d2`; `tala` is not included.

The skill itself is not baked into the image — install it on the host in one of the skill
directories the container mounts (read-only), for example:

```bash
git clone https://github.com/michael72/d2-skill.git /tmp/d2-skill
mkdir -p ~/.config/opencode/skills
cp -r /tmp/d2-skill/skills/d2-skill ~/.config/opencode/skills/d2-skill
```

`~/.agents/skills/` and `~/.claude/skills/` work as well. `cp -r` keeps the executable bit of
`scripts/d2render`, which the skill calls. Updating the skill is a `git pull` and copy again, no
rebuild. To update `d2` itself run `./opencode-dockerized.sh update`; to pin a version build with
`--build-arg D2_VERSION=v0.10.1`. Render results interactively with [`d2-show`](#tmux-session).

### LLM Traffic Interception (llm-interceptor)

Capture the prompts and responses OpenCode exchanges with LLM providers using
[llm-interceptor](https://pypi.org/project/llm-interceptor/) (`lli`), a mitmproxy-based recorder.

**`lli` runs on the host, not in the container.** `lli watch` is an interactive TUI — you press
Enter to start and stop a capture — so it cannot share the container's terminal with OpenCode, and
it has no daemon mode. Running it on the host also means captured traces survive `docker run --rm`,
and host and container share one mitmproxy CA. Since containers already run with `--network host`,
the container reaches it on plain loopback.

**Setup:**

1. Install and start `lli` on the host, in its own terminal:
   ```bash
   uv tool install llm-interceptor
   lli watch                       # generates ~/.mitmproxy on first run
   ```

2. Enable it during setup, or set it manually in `~/.config/opencode-dockerized/config`:
   ```ini
   setting.llm_interceptor_support=true
   setting.llm_interceptor_port=9090
   # when using a local LLM additional set:
   setting.llm_interceptor_capture_local=true
   ```

3. Launch OpenCode as usual. On startup the container mounts `~/.mitmproxy` read-only, installs the
   CA into its trust store, and exports `HTTP_PROXY`/`HTTPS_PROXY`/`NO_PROXY` plus
   `NODE_EXTRA_CA_CERTS`, `SSL_CERT_FILE` and `REQUESTS_CA_BUNDLE`.

**Notes:**

- `HTTP_PROXY` and `HTTPS_PROXY` are not two ports or two protocols — both point at the *same*
  proxy endpoint. `HTTP_PROXY` is used for `http://` targets, `HTTPS_PROXY` for `https://` targets
  (tunnelled to that same port via `CONNECT`).
- If you *only* talk to a local model over plain HTTP (e.g. `llama-server`), `HTTP_PROXY` alone is
  enough and the CA is irrelevant — there is no TLS to intercept. The CA only matters for
  `https://` providers.
- The mitmproxy CA is deliberately **not** baked into the image. Doing so would ship the matching
  private key inside the image, and it would not be the CA the running proxy actually presents.

#### Capturing a local model (llama-server, ollama)

A local model needs **two** separate things, and missing either one produces the same symptom —
nothing in `traces/`:

**1. The traffic has to reach the proxy.** Loopback is exempted from the proxy by default, so the
container's `pumlsrv` keeps working when `lli` is not running. That exemption is host-based, not
port-based, so it covers your local model too. Turn it off:

```ini
setting.llm_interceptor_capture_local=true
```

The trade-off is that `pumlsrv` is then routed through the proxy as well, so it needs `lli watch`
running. Alternatively leave this off and point OpenCode at the host's LAN address instead of
`127.0.0.1`. Fine-tune with `LLM_INTERCEPTOR_NO_PROXY` if you need something in between.

OpenCode's own client talks to its server over HTTP on loopback too. With loopback proxied, that
link would go through `lli` and the TUI would show *"Connection lost… Reconnecting to the server
automatically."* To avoid it, `capture_local=true` makes the wrapper start OpenCode's private server
on `127.0.0.2` (the rest of `127.0.0.0/8` is loopback as well) and attach with `--server`, while the
entrypoint always lists `127.0.0.2` in `NO_PROXY`. Your local model on `127.0.0.1`/`localhost` stays
proxied. Don't point a local model at `127.0.0.2`, or its traffic will bypass the proxy.

**2. `lli` has to decide to record it.** `lli` is not a general traffic recorder — it only writes a
session when the URL matches its filter, which by default is a regex allowlist of hosted providers:

```
api.anthropic.com   api.openai.com   generativelanguage.googleapis.com
api.together.xyz    api.groq.com     api.mistral.ai
api.cohere.ai       api.deepseek.com
```

Anything else is proxied and shown in `lli`'s request summary, but never written to `traces/` —
which looks exactly like interception being broken. Local endpoints need an explicit glob, and
`--include` is repeatable:

```bash
lli watch --include "*127.0.0.1*" --include "*localhost*"
```

This is also why `openrouter.ai`, GitHub Copilot, Azure OpenAI and Bedrock produce nothing by
default — they are not in the built-in list either.

### Python Development with uv

The container includes [uv](https://docs.astral.sh/uv/), a fast Python package manager and project manager. Use it for:

```bash
# Inside the container or via OpenCode commands
uv init my-project              # Create a new Python project
uv add requests                 # Add dependencies
uv run python script.py         # Run scripts in isolated environment
uv pip install package          # Install packages (pip-compatible)
uv venv                         # Create virtual environments
uv python install 3.12          # Install specific Python versions
```

**Benefits:**
- ✅ 10-100x faster than pip
- ✅ Deterministic dependency resolution
- ✅ Built-in virtual environment management
- ✅ Works seamlessly with existing pip workflows

For more information, see the [uv documentation](https://docs.astral.sh/uv/).

### Adding Additional Tools

Edit `Dockerfile`:

```dockerfile
RUN apt-get update && apt-get install -y \
    git \
    curl \
    bash \
    ca-certificates \
    python3 \
    python3-pip \
    jq \
    && rm -rf /var/lib/apt/lists/*
```

### Using Different Base Images

```dockerfile
# For Alpine (smaller size)
FROM node:20-alpine

# For specific Node version
FROM node:22-slim

# For Ubuntu-based
FROM ubuntu:22.04
# (then install Node.js manually)
```

## 🐛 Troubleshooting

### Permission Denied on Scripts

```bash
chmod +x opencode-dockerized.sh run-simple.sh setup.sh entrypoint.sh
```

### Config Files Not Found

```bash
# Run setup script
./setup.sh

# Or manually create
mkdir -p ~/.config/opencode ~/.local/share/opencode
echo '{}' > ~/.config/opencode/opencode.json  # or opencode.jsonc
```

### Invalid JSON in `opencode.json`

OpenCode V2 silently ignores a config file with a JSON syntax error, so custom providers and
models, permissions and MCP servers in it just disappear. The container therefore checks
`~/.config/opencode/opencode.json(c)` before every OpenCode command (for `run` and `tmux` also
`opencode.json(c)` in the project and its `.opencode` directory) and stops with the line and
column of the error. Comments and trailing commas are allowed.

### Permission Issues with Files

```bash
# Check if UID/GID match
echo "UID: $(id -u), GID: $(id -g)"

# Rebuild image
opencode-dockerized build
```

### Container Won't Start

```bash
# Check Docker is running
docker info

# View container logs
docker logs opencode-dockerized

# Remove and rebuild
docker rm -f opencode-dockerized
opencode-dockerized build
```

### foot Terminal Crashes on `run`

With foot 1.25.0 and OpenCode v2.3.2, `ocd run` crashes foot itself with
`xsnprintf: No buffer space available (xsnprintf.c:42)`; `TERM=xterm-256color` does not help.
The trigger is the kitty notification query (OSC 99 with `p=?`) that OpenCode's TUI sends at
startup — a foot bug, reproducible without OpenCode: `printf '\e]99;i=x:p=?;\e\\'`.
Use `ocd tmux` instead: tmux does not pass that query on to foot, so foot works fine (including
Sixel).

### OpenCode Not Updating

```bash
# Force rebuild without cache
docker build --no-cache -t opencode-dockerized:latest .

# Or use update command
opencode-dockerized update
```

## 📁 File Reference

### Core Files

- **`Dockerfile`** - Container image definition (Debian + Node.js/NVM + Java/SDKMAN + Bun + OpenCode)
- **`entrypoint.sh`** - UID/GID mapping for file permissions
- **`check-opencode-config.py`** - Installed in the image: stops the start if an `opencode.json(c)` has a JSON syntax error
- **`puml-show.sh`** / **`d2-show.sh`** - Installed in the image as `puml-show` / `d2-show`: render PlantUML / D2 diagrams in the terminal (Sixel, ASCII fallback)

### User Scripts

- **`opencode-dockerized.sh`** - Main wrapper with all features (build, run, auth, update, version, config, clean, help)
- **`run-simple.sh`** - Simplified runner script
- **`setup.sh`** - First-time initialization (creates config directories, prompts for custom config)

### Shared Modules

- **`subagent-effort.ts`** - OpenCode plugin behind `setting.subagent_effort`, installed by the entrypoint when the setting is on
- **`config-lib.sh`** - Shared configuration library (sourced by other scripts, handles mounts and env vars)

### Shell Completion (`completions/`)

- **`completions/bash.sh`** - Bash shell completion script
- **`completions/zsh.sh`** - Zsh shell completion script

### Examples (`examples/`)

- **`examples/.env.example`** - Template for environment variables
- **`examples/config.example`** - Example custom configuration file
- **`examples/batch.example.md`** - Example batch file for the `batch` command

### Configuration
- **`.gitignore`** - Excludes sensitive files from Git
- **`.dockerignore`** - Excludes non-essential files from Docker build context

### How It Works

1. **Base Image**: Uses Debian Bookworm slim for minimal footprint
2. **Docker CLI Only**: Installs only Docker CLI (uses host's Docker daemon via socket)
3. **Development Tools**: Includes Node.js (via NVM), Java (via SDKMAN), Python tooling (via uv), Bun, ast-grep, tmux, Git, git-delta, bat (`batcat`), and essential CLI tools
4. **OpenCode Installation**: Installs latest OpenCode V2 (`@opencode/cli`) via npm
5. **Oh My OpenCode Support**: Pre-configured with tools needed for oh-my-opencode plugin (ast-grep, tmux, bun)
6. **User Management**: Creates non-root `coder` user with UID/GID matching
7. **Entrypoint**: Adjusts permissions and switches to non-root user
8. **Volume Mounting**: Mounts only necessary directories with appropriate permissions

### The Blast Radius Concept

If OpenCode runs a dangerous command like `rm -rf .`:

- ❌ **Without Docker**: Could delete your entire home directory
- ✅ **With Docker**: Only affects the mounted project directory

This significantly reduces risk while maintaining full functionality.

## 📚 Additional Resources

- [OpenCode Documentation](https://opencode.ai/docs)
- [OpenCode GitHub Repository](https://github.com/sst/opencode)
- [Docker Security Best Practices](https://docs.docker.com/engine/security/)

## ⚠️ Important Notes

1. **Docker Socket**: Container uses host's Docker daemon via mounted socket (no privileged mode needed)
2. **Network Access**: Container uses host network mode by default for convenience
3. **Configuration Updates**: Config files are read-only. Modify on host and restart container
4. **Persistent Data**: Only files in mounted project directory persist
5. **Not a Replacement for Caution**: Review OpenCode's actions, especially with `--allow-all-tools`

## 🚀 Performance Optimizations

This setup is optimized for minimal overhead:

- **Docker CLI Only**: Only installs Docker CLI (not the full daemon), saving ~200MB
- **Host Docker Daemon**: Uses your existing Docker daemon via socket mounting
- **No Privileged Mode**: No need for `--privileged` flag or Docker-in-Docker
- **Shared Resources**: Shares Docker images/containers with host (no duplication)
- **Fast Startup**: No daemon initialization delay

## 🧪 Testcontainers Support

**Full Testcontainers support is included!** Your integration tests can spin up Docker containers.

### How It Works

When you run tests with Testcontainers (Java, Node.js, Python, etc.):

1. Testcontainers library detects the Docker socket at `/var/run/docker.sock`
2. Containers are created on your **host's Docker daemon** (not inside the OpenCode container)
3. Test containers appear in `docker ps` on your host machine
4. Containers are automatically cleaned up after tests complete

### Example Use Cases

```java
// Java/Spring Boot with Testcontainers
@Container
static PostgreSQLContainer<?> postgres = new PostgreSQLContainer<>("postgres:15-alpine");

@Container
static GenericContainer<?> redis = new GenericContainer<>("redis:7-alpine")
    .withExposedPorts(6379);
```

```javascript
// Node.js with Testcontainers
const { GenericContainer } = require("testcontainers");

const container = await new GenericContainer("postgres:15-alpine")
  .withExposedPorts(5432)
  .start();
```

### Benefits

✅ **Works out of the box** - No special configuration needed  
✅ **Fast performance** - Containers run directly on host (no nested virtualization)  
✅ **Shared images** - Downloaded images are shared with your host Docker  
✅ **Easy debugging** - Use `docker ps` and `docker logs` on your host to inspect test containers  
✅ **Network access** - Test containers can communicate with your application  

### Important Notes

- Test containers run on the **host**, not inside the OpenCode container
- Cleanup happens automatically via Testcontainers' cleanup hooks
- Volume mounts in test containers use host paths, not container paths
- Network modes (bridge, host) work as expected

## 📄 License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

### Third-Party Software

This project uses and packages the following third-party software:

- **[OpenCode](https://github.com/sst/opencode)** - Apache 2.0 License (packaged in container)
- **[Oh My OpenCode](https://github.com/code-yeongyu/oh-my-opencode)** - MIT License (optional plugin support)
- **Docker CLI** - Apache 2.0 License (packaged in container)
- **Node.js** - MIT License (packaged in container)
- **Bun** - MIT License (packaged in container)
- **ast-grep** - MIT License (packaged in container)

Each component retains its original license. This wrapper script and configuration are provided under the MIT License.

## 🤝 Contributing

Contributions are welcome! Here's how you can help:

1. **Fork the repository**
2. **Create a feature branch** (`git checkout -b feature/amazing-feature`)
3. **Make your changes** and test them
4. **Commit your changes** (`git commit -m 'Add amazing feature'`)
5. **Push to the branch** (`git push origin feature/amazing-feature`)
6. **Open a Pull Request**

### Guidelines

- Follow existing shell script style (see [AGENTS.md](AGENTS.md) for conventions)
- Test changes with both `opencode-dockerized.sh` and `run-simple.sh`
- Update documentation for new features
- Keep security as a priority

### Reporting Issues

Found a bug or have a suggestion? Please [open an issue](../../issues) with:
- Clear description of the problem/suggestion
- Steps to reproduce (for bugs)
- Your environment (OS, Docker version)

---

**Made with 🔒 by developers who like AI but trust carefully**
