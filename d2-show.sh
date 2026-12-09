#!/bin/bash
set -e  # Exit on first error

# d2-show — render a D2 diagram directly in the terminal.
# Installed in the image as /usr/local/bin/d2-show.
#
# Renders with the d2 CLI to SVG, rasterizes it with rsvg-convert (d2's own PNG
# export would need a Chromium download) and converts the PNG to Sixel graphics
# with img2sixel. Without Sixel support (e.g. a tmux client whose terminal does
# not report it) it falls back to d2's ASCII-art 'txt' output.

usage() {
    cat <<EOF
Usage: d2-show [-w WIDTH] [-H HEIGHT] [-l LAYOUT] [-d] [-s|-a] [file.d2]

Render a D2 diagram in the terminal as Sixel graphics.
Reads D2 source from file.d2 or, if omitted, from STDIN.

  -w WIDTH    scale the image to WIDTH pixels (keeps the aspect ratio)
  -H HEIGHT   scale the image to HEIGHT pixels (keeps the aspect ratio)
  -l LAYOUT   layout engine, e.g. dagre or elk (default: \$D2_LAYOUT or dagre)
  -d          dark theme (d2 theme 200) instead of the default theme
  -s          force Sixel output, skip the terminal support check
  -a          force ASCII-art output (d2 txt output)
  -h          show this help

Only the root board is rendered. A theme set in the source wins over -d.
Sixel needs a capable terminal. Inside tmux the outer terminal must report
Sixel support; check with: tmux display -p '#{client_termfeatures}'

Examples:
  d2-show docs/architecture.d2
  d2-show -w 1200 -l elk docs/architecture.d2
  echo 'a -> b: hello' | d2-show
EOF
}

# Best-effort check whether Sixel graphics will reach the screen.
# Inside tmux the tmux client knows the outer terminal's features; outside of
# tmux there is no cheap, reliable query, so Sixel is assumed.
sixel_supported() {
    if [ -n "$TMUX" ]; then
        local features
        features=$(tmux display -p '#{client_termfeatures}' 2>/dev/null || true)
        [[ ",$features," == *",sixel,"* ]]
        return
    fi
    return 0
}

main() {
    local mode=auto
    local dark=false
    local layout="${D2_LAYOUT:-}"
    local -a scale_args=()
    local opt
    while getopts ":w:H:l:dsah" opt; do
        case "$opt" in
            w) scale_args+=(-w "$OPTARG") ;;
            H) scale_args+=(-h "$OPTARG") ;;
            l) layout="$OPTARG" ;;
            d) dark=true ;;
            s) mode=sixel ;;
            a) mode=ascii ;;
            h) usage; exit 0 ;;
            :) echo "d2-show: option -$OPTARG needs a value" >&2; usage >&2; exit 1 ;;
            *) echo "d2-show: unknown option -$OPTARG" >&2; usage >&2; exit 1 ;;
        esac
    done
    shift $((OPTIND - 1))

    if [ $# -gt 1 ]; then
        usage >&2
        exit 1
    fi

    if ! command -v d2 >/dev/null 2>&1; then
        echo "d2-show: d2 not found — rebuild the image with './opencode-dockerized.sh build'" >&2
        exit 1
    fi

    # (global, not local: the EXIT trap runs after main has returned)
    WORK_DIR=$(mktemp -d)
    trap 'rm -rf "$WORK_DIR"' EXIT

    local src
    if [ $# -eq 1 ]; then
        if [ ! -f "$1" ]; then
            echo "d2-show: file not found: $1" >&2
            exit 1
        fi
        # Keep the file in place, so relative imports and icon paths resolve
        src="$1"
    else
        src="$WORK_DIR/input.d2"
        cat > "$src"
    fi

    if [ "$mode" = auto ]; then
        if sixel_supported; then
            mode=sixel
        else
            echo "d2-show: terminal does not report Sixel support, showing ASCII art (-s forces Sixel)" >&2
            mode=ascii
        fi
    fi

    local -a d2_args=(--target "")
    if [ -n "$layout" ]; then
        d2_args+=(--layout "$layout")
    fi
    # A theme set in the source (theme-id / dark-theme-id) wins over -d
    if [ "$dark" = true ] && ! grep -qE '^[[:space:]]*(theme-id|dark-theme-id)[[:space:]]*:' "$src"; then
        d2_args+=(--theme 200)
    fi

    local ext=svg
    if [ "$mode" = ascii ]; then
        ext=txt
    fi
    local out="$WORK_DIR/out.$ext"
    # </dev/null: never block on an interactive d2 prompt
    if ! d2 "${d2_args[@]}" "$src" "$out" </dev/null >"$WORK_DIR/d2.log" 2>&1; then
        cat "$WORK_DIR/d2.log" >&2
        exit 1
    fi
    if [ ! -s "$out" ]; then
        echo "d2-show: d2 produced no output" >&2
        exit 1
    fi

    if [ "$mode" = ascii ]; then
        cat "$out"
        return
    fi

    local png="$WORK_DIR/out.png"
    rsvg-convert -f png -o "$png" "$out"
    img2sixel "${scale_args[@]}" "$png"
}

main "$@"
