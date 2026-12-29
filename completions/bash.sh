#!/bin/bash

# Bash completion for opencode-dockerized.sh
# Source this file in your ~/.bashrc or install system-wide

_opencode_dockerized() {
    local cur prev opts
    COMPREPLY=()
    cur="${COMP_WORDS[COMP_CWORD]}"
    prev="${COMP_WORDS[COMP_CWORD-1]}"
    opts="run tmux auth models exec batch mcp plugin stats debug build update version config sbt-cache uv-cache clean help --help -h"

    case "${prev}" in
        run|tmux|models)
            # Complete directory paths for run/tmux commands
            mapfile -t COMPREPLY < <(compgen -d -- "${cur}")
            return 0
            ;;
        config)
            # Complete config subcommands
            mapfile -t COMPREPLY < <(compgen -W "show edit path" -- "${cur}")
            return 0
            ;;
        sbt-cache|uv-cache)
            mapfile -t COMPREPLY < <(compgen -W "status seed reset" -- "${cur}")
            return 0
            ;;
        mcp)
            mapfile -t COMPREPLY < <(compgen -W "list add auth logout" -- "${cur}")
            return 0
            ;;
        plugin)
            mapfile -t COMPREPLY < <(compgen -W "list add check update remove" -- "${cur}")
            return 0
            ;;
        debug)
            mapfile -t COMPREPLY < <(compgen -W "paths config agents" -- "${cur}")
            return 0
            ;;
        *)
            ;;
    esac

    if [ "${COMP_WORDS[1]}" = "batch" ]; then
        if [ "${COMP_CWORD}" -eq 2 ]; then
            mapfile -t COMPREPLY < <(compgen -f -- "${cur}")
        else
            mapfile -t COMPREPLY < <(compgen -W "--keep-going --shared-session --agent --model --auto --archived --thinking --format --file" -- "${cur}")
        fi
        return 0
    fi

    if [ "${COMP_WORDS[1]}" = "stats" ] && [ "${COMP_CWORD}" -gt 1 ]; then
        case "${COMP_WORDS[2]}" in
            daily|monthly)
                if [ "${COMP_CWORD}" -gt 2 ]; then
                    mapfile -t COMPREPLY < <(compgen -W "--days --all --json" -- "${cur}")
                    return 0
                fi
                ;;
        esac
        local stats_opts="--days --year --all --project --models --tools --cost --full --limit --json"
        [ "${COMP_CWORD}" -eq 2 ] && stats_opts="daily monthly $stats_opts"
        mapfile -t COMPREPLY < <(compgen -W "$stats_opts" -- "${cur}")
        return 0
    fi

    mapfile -t COMPREPLY < <(compgen -W "${opts}" -- "${cur}")
    return 0
}

complete -F _opencode_dockerized opencode-dockerized.sh
complete -F _opencode_dockerized ./opencode-dockerized.sh
complete -F _opencode_dockerized opencode-dockerized
complete -F _opencode_dockerized ocd
