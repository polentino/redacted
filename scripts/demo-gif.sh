#!/usr/bin/env bash
# Render a scala-cli demo script into an animated gif.
#
# The recording is scripted rather than captured live: it types `cat <file>`, prints the file with syntax
# highlighting, types `scala-cli <file>` and prints that command's real output. Timings are fixed, so the same
# inputs always give the same gif.
#
# Usage: scripts/demo-gif.sh demo/redacted-example.scala demo/redacted-example.gif [more output gifs...]
# Needs scala-cli, agg, jq, bat (`batcat` on Debian/Ubuntu) and the DejaVuSansMono Nerd Font.
set -euo pipefail

COLS=110
ROWS=34
# oh-my-zsh agnoster prompt: user icon (U+F0004) on black, path on blue, dirty git branch (U+E0A0) on yellow,
# segments joined by U+E0B0. The glyphs are UTF-8 bytes so that bash 3.2 (macOS) can read them.
USER_ICON=$'\xf3\xb0\x80\x84'
BRANCH=$'\xee\x82\xa0'
SEP=$'\xee\x82\xb0'
PROMPT=$'\e[40m\e[39m '"$USER_ICON"$' \e[44m\e[30m'"$SEP"$'\e[30m ~/projects/redacted/demo \e[43m\e[34m'"$SEP"$'\e[30m '"$BRANCH"$' main \xc2\xb1 \e[49m\e[33m'"$SEP"$'\e[39m '
FONT="DejaVuSansM Nerd Font Mono"
TYPING_DELAY_MS=60
# Catppuccin Mocha: background, foreground, then the 16 ANSI colors.
THEME=1e1e2e,cdd6f4,45475a,f38ba8,a6e3a1,f9e2af,89b4fa,f5c2e7,94e2d5,bac2de,585b70,f38ba8,a6e3a1,f9e2af,89b4fa,f5c2e7,94e2d5,a6adc8

die() { echo "error: $*" >&2; exit 1; }

[[ $# -ge 2 ]] || die "usage: $0 SCRIPT.scala OUT.gif [OUT.gif...]"
SCRIPT="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
NAME="$(basename "$SCRIPT")"
shift
for tool in scala-cli agg jq; do
  command -v "$tool" >/dev/null || die "$tool not found"
done
BAT="$(command -v bat || command -v batcat)" || die "bat not found"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
CAST="$TMP/demo.cast"
T=0 # milliseconds since the start of the recording

# Run a command attached to a terminal, so scala-cli prints its colored output.
in_pty() {
  if [[ "$(uname)" == Darwin ]]; then
    # BSD script echoes the end of stdin as a literal "^D" followed by two backspaces.
    script -q /dev/null "$@" </dev/null | sed $'1s/^\\^D\b\b//'
  else
    script -qec "$(printf '%q ' "$@")" /dev/null </dev/null
  fi
}

scala_cli_output() {
  # The first run downloads dependencies and starts the compilation server; neither belongs in the demo. It runs
  # without a terminal: `script` would take the server down with it on exit.
  mkdir "$TMP/warmup" "$TMP/fresh"
  cp "$SCRIPT" "$TMP/warmup/" && cp "$SCRIPT" "$TMP/fresh/"
  (cd "$TMP/warmup" && scala-cli run "$NAME" >/dev/null 2>&1) || die "scala-cli run $NAME failed"
  # A fresh directory has no .scala-build cache, so this run prints "Compiling project ...". Offline, because
  # everything is cached by now and scala-cli would otherwise print the Maven metadata it checks.
  (cd "$TMP/fresh" && in_pty scala-cli --power run --offline --suppress-experimental-feature-warning "$NAME")
}

# emit DELAY_MS TEXT: append an output event DELAY_MS after the previous one.
emit() {
  T=$((T + $1))
  jq -nc --argjson t "$(printf '%d.%03d' $((T / 1000)) $((T % 1000)))" --arg text "$2" '[$t, "o", $text]' >>"$CAST"
}

command_line() {
  emit 500 "$PROMPT"
  local i
  for ((i = 0; i < ${#1}; i++)); do
    emit "$TYPING_DELAY_MS" "${1:i:1}"
  done
  emit 400 $'\r\n'
}

OUTPUT="$(scala_cli_output)" || die "scala-cli run $NAME failed:"$'\n'"$OUTPUT"

jq -nc --argjson w "$COLS" --argjson h "$ROWS" \
  '{version: 2, width: $w, height: $h, env: {TERM: "xterm-256color"}}' >"$CAST"

command_line "cat $NAME"
while IFS= read -r line; do
  emit 20 "$line"$'\r\n'
done < <("$BAT" --color=always --style=plain --paging=never --theme=OneHalfDark --language=scala "$SCRIPT")

command_line "scala-cli $NAME"
while IFS= read -r line; do
  line="${line%$'\r'}"
  # Like the real run: compiling takes a while, then the program prints everything at once.
  case "$line" in
    *Compiling*) emit 300 "$line"$'\r\n' ;;
    *Compiled*) emit 2000 "$line"$'\r\n' ;;
    *) emit 0 "$line"$'\r\n' ;;
  esac
done <<<"$OUTPUT"

emit 500 "$PROMPT"
emit 4000 "" # hold the final frame

agg --quiet --font-family "$FONT" --theme "$THEME" --font-size 16 --idle-time-limit 5 --last-frame-duration 4 "$CAST" "$TMP/demo.gif"
for out in "$@"; do
  cp "$TMP/demo.gif" "$out"
  echo "wrote $out"
done
