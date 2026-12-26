#!/bin/sh
# End-to-end test on a throwaway Rex server: rex-voice reads a pane aloud,
# pauses, resumes, skips and stops, auto-reads a reply from a stand-in
# Claude Code, works its buttons, hears a spoken request with Talk and types
# it into a pane, then does the same for a stand-in phone, with Rex Speaker
# and with the page (tests/phone.lua).
# Run it against each Rex version you want to support:
#
#   REXVOICE_E2E_DEVICE="BlackHole 2ch" sh tests/e2e.sh [path/to/rex]
#
# Speech goes to REXVOICE_E2E_DEVICE, which should be a silent virtual output
# such as BlackHole or Soundflower, so the test makes no sound. Talk records
# REXVOICE_E2E_MIC (default: the input of the same name, which hears that
# output), so no real microphone is used; it's skipped until whisper is set
# up (scripts/get-whisper.sh). macOS only. Your own Rex server, config and
# rex-voice state are left alone.

set -u
here=$(cd "$(dirname "$0")/.." && pwd)
rex=${1:-$(command -v rex)}
device=${REXVOICE_E2E_DEVICE:-}
mic=${REXVOICE_E2E_MIC:-$device}
if [ -z "$device" ]; then
  echo "set REXVOICE_E2E_DEVICE to a silent output device, such as \"BlackHole 2ch\"" >&2
  exit 2
fi
if ! say -a "$device" "" 2>/dev/null; then
  echo "no output device named \"$device\" (say -a '?' lists them)" >&2
  exit 2
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/rvx.XXXXXX")
mkdir -p "$tmp/bin" "$tmp/state" "$tmp/xdg" "$tmp/claude/sessions" "$tmp/proj"
ln -s "$rex" "$tmp/bin/rex"
cat > "$tmp/init.lua" <<EOF
package.path = "$here/lua/?.lua;$here/lua/?/init.lua;" .. package.path
require("rex-voice").setup({ look = "text", device = "$device", mic = "$mic", claude_dir = "$tmp/claude", commands = "all" })
EOF

# Everything below talks to the throwaway server only.
unset REX_BLOCK REX_SESSION REX_CLIENT
export REX_SERVER="unix://$tmp/s.sock" XDG_STATE_HOME="$tmp/xdg" REX_BIN_DIR="$tmp/bin"
r() { "$rex" --autostart=false "$@"; }

"$rex" server run --listen "$REX_SERVER" --state-dir "$tmp/state" --config "$tmp/init.lua" \
  --restore=false >"$tmp/server.log" 2>&1 &
server=$!
cleanup() {
  r server stop >/dev/null 2>&1
  wait "$server" 2>/dev/null
  rm -rf "$tmp"
}
trap cleanup EXIT
i=0
while [ ! -S "$tmp/s.sock" ] && [ $i -lt 40 ]; do sleep 0.25; i=$((i + 1)); done

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "PASS  $1"; }
bad() { fail=$((fail + 1)); echo "FAIL  $1"; }
expect() { if "$@" 2>/dev/null; then ok "$name"; else bad "$name"; fi; }

label() {
  r do -s "$ses" -e "for _, b in ipairs(rex.call('session.list_blocks', { session_id = '$ses' }).blocks) do
    if b.block_id == '$1' then return b.label end end" 2>/dev/null | tr -d '"'
}
# Wait up to 10 s for a pane's label to match a shell pattern.
label_is() {
  n=0
  while [ $n -lt 40 ]; do
    case "$(label "$1")" in $2) return 0 ;; esac
    sleep 0.25
    n=$((n + 1))
  done
  echo "      label is \"$(label "$1")\", wanted $2"
  return 1
}
speaking_to_device() { ps -axo command | grep "^say " | grep -q -- "-a $device"; }
act() { r do "$@" --json 2>&1 | tr -d '\n '; }
has() { case "$1" in *"$2"*) return 0 ;; esac; echo "      got $1"; return 1; }

echo "rex-voice e2e on $(r version | head -1), speaking into \"$device\""

ses=$(r new e2e)
blk=$(r run -s "$ses" --label demo --focus=false -- sh -c \
  'printf "The first paragraph.\n\nThe second paragraph, a little longer than the first.\n\nThe third paragraph.\n"; sleep 600')
sleep 1

out=$(act voice_read -s "$ses" -b "$blk" mode=screen)
name="read the pane"; expect has "$out" '"played_on":"server"'
name="label shows progress"; expect label_is "$blk" "▶ 1/3*"
name="speech goes to the chosen output"; expect speaking_to_device
name="pause"; act voice_read -s "$ses" -b "$blk" >/dev/null; expect label_is "$blk" "⏸ 1/3*"
name="resume"; act voice_read -s "$ses" -b "$blk" >/dev/null; expect label_is "$blk" "▶ 1/3*"
name="next section"; act voice_next -s "$ses" -b "$blk" >/dev/null; expect label_is "$blk" "▶ 2/3*"
name="stop gives the label back"; act voice_stop -s "$ses" -b "$blk" >/dev/null; expect label_is "$blk" "demo"

# More than Rex sends at once.
big=$(r run -s "$ses" --label big --focus=false -- sh -c \
  'yes "A line of a very long log, one of many that look alike." | head -n 30000; printf "\nThe last line.\n"; sleep 600')
sleep 2
name="a pane with megabytes of output: its screen"; expect has "$(act voice_read -s "$ses" -b "$big" mode=screen)" '"ok":true'
act voice_stop >/dev/null
name="and all of it, as far as that goes"; expect has "$(act voice_read -s "$ses" -b "$big" mode=all)" '"ok":true'
act voice_stop >/dev/null
r block close -s "$ses" "$big" >/dev/null 2>&1

# The buttons: a strip that takes clicks and works the pane last in use.
click() { r block call -s "$ses" -b "$bar" write "{\"data\":\"\\u001b[<0;$1;$2M\"}" >/dev/null 2>&1; }
page_has() { n=0; while [ $n -lt 40 ]; do r capture -s "$ses" -b "$bar" 2>/dev/null | grep -q "$1" && return 0; sleep 0.25; n=$((n + 1)); done; r capture -s "$ses" -b "$bar"; return 1; }
out=$(act voice_bar -s "$ses" -b "$blk")
bar=$(printf '%s' "$out" | sed -n 's/.*"block":"\([^"]*\)".*/\1/p')
name="the buttons open"; expect page_has "Play"
name="with room for everything"; expect page_has "Type a message"
# Its box: what's typed there goes to the pane it's for.
r send -s "$ses" -b "$bar" "typed in the box" >/dev/null 2>&1
name="typing goes into its box"; expect page_has "typed in the box"
r send -s "$ses" -b "$bar" "$(printf '\025')" >/dev/null 2>&1
# As low as Rex makes it, it's a strip.
strip() { r block call -s "$ses" -b "$bar" resize '{"columns":100,"rows":3}' >/dev/null 2>&1; }
strip
name="three rows are a strip of buttons"; expect page_has "▲"
sleep 1
click 5 2
name="click play: it reads the pane"; expect label_is "$blk" "▶ 1/*"
name="play turns into pause"; expect page_has "Pause"
click 17 2
name="click next"; expect label_is "$blk" "▶ 2/*"
click 5 2
name="click pause"; expect label_is "$blk" "⏸ 2/*"
other=$(r run -s "$ses" -b "$blk" --split=right --label other -- sh -c 'printf "Another pane.\n"; exec cat')
sleep 1
click 5 2
name="click play: it reads the pane last in use"; expect label_is "$other" "▶ 1/*"
act voice_stop -s "$ses" -b "$other" >/dev/null
r block close -s "$ses" "$other" >/dev/null 2>&1
act voice_bar -s "$ses" -b "$blk" >/dev/null
name="the buttons close"; expect test -z "$(r do -s "$ses" -e "for _, b in ipairs(rex.call('session.list_blocks', { session_id = '$ses' }).blocks) do if b.label == 'rex-voice' then return b.block_id end end" 2>/dev/null)"

# The voice pane, in a tab of its own. It stays when the pane it was opened from closes.
gone=$(r run -s "$ses" --label gone --focus=false -- sh -c 'printf "Soon gone.\n"; exec cat')
sleep 1
out=$(act voice_pane -s "$ses" -b "$gone")
bar=$(printf '%s' "$out" | sed -n 's/.*"block":"\([^"]*\)".*/\1/p')
name="the voice pane opens"; expect page_has "Type a message"
out=$(act voice_pane -s "$ses" -b "$gone")
name="only once"; expect has "$out" '"already":true'
r block close -s "$ses" "$gone" >/dev/null 2>&1
sleep 1
name="it outlives the pane it was opened from"; expect page_has "Type a message"
r block close -s "$ses" "$bar" >/dev/null 2>&1

# Auto-read: a process named claude, with a session file and transcript in
# the layout Claude Code uses, goes from busy to done with a new reply. "shell"
# is what it says when it's done but a command it started still runs.
agent=$(r run -s "$ses" --label agent --focus=false -- bash -c "cd '$tmp/proj' && exec -a claude sleep 600")
sleep 1
pid=$(r do -s "$ses" -e "return rex.block.call('com.superlogical.terminal', 'process',
  { block_id = '$agent', session_id = '$ses' }).foreground.pid" | tr -d '"')
proj=$(printf '%s' "$tmp/proj" | sed 's/[^A-Za-z0-9]/-/g')
mkdir -p "$tmp/claude/projects/$proj"
transcript="$tmp/claude/projects/$proj/t1.jsonl"
printf '{"sessionId":"t1","cwd":"%s","status":"busy"}\n' "$tmp/proj" > "$tmp/claude/sessions/$pid.json"
printf '{"type":"user","uuid":"u1","message":{"role":"user","content":"How do I check memory?"}}\n' > "$transcript"

out=$(act voice_auto -s "$ses" -b "$agent")
name="auto-read on"; expect has "$out" '"auto":true'
sleep 3.5 # the watcher polls every 1.5 s; let it see "busy"
printf '{"type":"assistant","uuid":"a1","message":{"role":"assistant","content":[{"type":"text","text":"Run top.\\n\\nThen sort by memory."}]}}\n' >> "$transcript"
printf '{"sessionId":"t1","cwd":"%s","status":"shell"}\n' "$tmp/proj" > "$tmp/claude/sessions/$pid.json"
name="auto-read reads the new reply"; expect label_is "$agent" "▶ */[23] *" # 3 after the spoken "auto read on"

# One that an older version left running is replaced.
token="$tmp/xdg/rex-voice/watch.token"
before=$(cat "$token")
printf '0.1.1-%s' "$before" > "$token"
act voice_stop >/dev/null
name="after an update the watcher is a new one"; expect test "$(cut -d- -f1 "$token")" = "$(printf %s "$before" | cut -d- -f1)"

# A reply with work before it, and what Claude Code writes after it as if you
# had: the summary of a conversation it compacted. All since your message is read.
{
  printf '{"type":"user","uuid":"u2","message":{"role":"user","content":"And the disk?"}}\n'
  printf '{"type":"assistant","uuid":"a2","message":{"content":[{"type":"text","text":"Checking the disk."}]}}\n'
  printf '{"type":"assistant","uuid":"a3","message":{"content":[{"type":"tool_use","id":"t","name":"Bash"}]}}\n'
  printf '{"type":"user","uuid":"r1","message":{"content":[{"type":"tool_result","tool_use_id":"t","content":"80%%"}]}}\n'
  printf '{"type":"assistant","uuid":"a4","message":{"content":[{"type":"text","text":"It is fine.\\n\\nFour fifths are full.\\n\\nNothing to do."}]}}\n'
  printf '{"type":"user","uuid":"c1","isCompactSummary":true,"message":{"role":"user","content":"This session is being continued."}}\n'
} >> "$transcript"
out=$(act voice_read -s "$ses" -b "$agent")
name="a reply is read from the transcript"; expect has "$out" '"mode":"reply:claude"'
name="all since your message"; expect has "$out" '"sections":4'
name="and before that, the reply before"; out=$(act voice_earlier -s "$ses" -b "$agent"); expect has "$out" '"sections":2'
name="and forward again"; out=$(act voice_later -s "$ses" -b "$agent"); expect has "$out" '"sections":4'
act voice_stop >/dev/null

# Another pane, from anywhere.
printf '{"type":"assistant","uuid":"a5","message":{"content":[{"type":"text","text":"One more thing."}]}}\n' >> "$transcript"
out=$(act voice_panes -s "$ses" -b "$blk" list=true)
name="the list of agents has it, with something new"; expect has "$out" '"new":true'
name="and says how that begins"; expect has "$out" '"text":"Onemorething."'
out=$(act voice_panes -s "$ses" -b "$blk" pane="$agent" session="$ses")
name="picked, it's read"; expect has "$out" '"mode":"reply:claude"'
name="and it shows on that pane"; expect label_is "$agent" "▶ *"
out=$(act voice_panes -s "$ses" -b "$blk" list=true)
name="then it isn't new any more"; expect has "$out" '"new":false'
act voice_stop >/dev/null
name="auto-read off stops the watcher"
act voice_auto -s "$ses" -b "$agent" >/dev/null
act voice_stop >/dev/null
n=0
while [ -f "$tmp/xdg/rex-voice/watch.alive" ] && [ $n -lt 20 ]; do sleep 0.25; n=$((n + 1)); done
expect test ! -f "$tmp/xdg/rex-voice/watch.alive"

# Talk: Talk records the mic while say speaks into the device, which the mic
# hears; whisper's text should land in the pane, followed by Return.
data=${XDG_DATA_HOME:-$HOME/.local/share}/rex-voice
whisper_ready() {
  ls "$data/models"/ggml-*.bin >/dev/null 2>&1 &&
    { [ -x "$data/bin/whisper-cli" ] || command -v whisper-cli >/dev/null 2>&1; }
}
if whisper_ready; then
  talk=$(r run -s "$ses" --label talk --focus=false -- cat)
  sleep 1
  name="check says how Talk listens"
  expect has "$(act voice_check -s "$ses" -b "$talk")" '"talk_from":"here"'
  (
    n=0
    while [ $n -lt 80 ]; do
      case "$(label "$talk")" in *listening*)
        say -a "$device" "Please run the unit tests, then push the branch."
        break ;;
      esac
      sleep 0.1
      n=$((n + 1))
    done
  ) &
  speaker=$!
  out=$(act voice_talk -s "$ses" -b "$talk" seconds=6 enter=true)
  wait "$speaker"
  name="talk hears what was said"; expect has "$out" 'unittests'
  name="talk turns it into text here"; expect has "$out" '"how":"whisper"'
  # Typed, then printed again by cat once Return goes in: two lines.
  name="talk types it and presses Return"; expect test "$(r capture -b "$talk" | grep -c 'unit tests')" -ge 2
  name="talk gives the label back"; expect label_is "$talk" "talk"

  # Cut short, as when a phone locks: it cleans up after itself.
  "$rex" --autostart=false do voice_talk -s "$ses" -b "$talk" seconds=30 >/dev/null 2>&1 &
  cut=$!
  name="talk shows it's listening"; expect label_is "$talk" "*listening*"
  kill "$cut"; wait "$cut" 2>/dev/null
  name="a talk cut short gives the label back"; expect label_is "$talk" "talk"
  name="and deletes the recording"; expect test ! -f "$tmp/xdg/rex-voice/talk/talk.wav"
  sleep 7 # until its last news is gone

  # With the buttons, and for longer than the 30 seconds that Rex gives an
  # action and that whisper listens to at once. Every sentence has its number.
  pane=$(r run -s "$ses" --label long -- cat)
  sleep 1
  out=$(act voice_bar -s "$ses" -b "$pane")
  bar=$(printf '%s' "$out" | sed -n 's/.*"block":"\([^"]*\)".*/\1/p')
  strip
  name="the buttons open again"; expect page_has "▲"
  sleep 1
  click 28 2
  name="click talk: it listens"; expect label_is "$pane" "*listening*"
  name="talk turns into send"; expect page_has "Send"
  say -a "$device" "Sentence one is about apples. [[slnc 700]] Sentence two is about [[slnc 900]] a river.
    [[slnc 600]] Sentence three is about winter. [[slnc 1500]] Sentence four is about music, which I like.
    [[slnc 700]] Sentence five is about the ocean. [[slnc 3000]] Sentence six is about [[slnc 800]] seven horses.
    [[slnc 700]] Sentence seven is about coffee in the morning. [[slnc 900]] Sentence eight is about bread.
    [[slnc 700]] Sentence nine is about a bicycle. [[slnc 1200]] Sentence ten is about the moon."
  name="the words show while you talk"; expect page_has "Sentence"
  click 28 2
  n=0
  while [ $n -lt 240 ] && ! r capture -s "$ses" -b "$pane" | tr -d '\n' | grep -qi "moon"; do sleep 0.25; n=$((n + 1)); done
  long=$(r capture -s "$ses" -b "$pane" | tr -d '\n' | tr '[:upper:]' '[:lower:]')
  missing=
  for word in apples river winter music ocean horses coffee bread bicycle moon; do
    case "$long" in *"$word"*) ;; *) missing="$missing $word" ;; esac
  done
  name="a long talk loses nothing"; expect test -z "$missing" || echo "      missing:$missing, got: $long"
  name="the buttons are back"; expect page_has "Play"
  sleep 2 # a click right after Send would be taken for the second half of a double one

  click 28 2
  label_is "$pane" "*listening*" >/dev/null
  click 5 2
  name="cancel gives the label back"; expect label_is "$pane" "long"
  name="and deletes the recording"; expect test ! -f "$tmp/xdg/rex-voice/talk/talk.wav"

  # The key: once to start, once more to send.
  sleep 7
  act voice_talk -s "$ses" -b "$pane" >/dev/null
  say -a "$device" "This one is about a purple elephant."
  act voice_talk -s "$ses" -b "$pane" >/dev/null
  n=0
  while [ $n -lt 120 ] && ! r capture -s "$ses" -b "$pane" | tr -d '\n' | grep -qi "elephant"; do sleep 0.25; n=$((n + 1)); done
  name="the key starts and sends"; expect test "$n" -lt 120

  sleep 7
  act voice_talk -s "$ses" -b "$pane" >/dev/null
  name="stop cancels a talk"; act voice_stop -s "$ses" -b "$pane" >/dev/null; expect label_is "$pane" "long"
  act voice_bar -s "$ses" -b "$pane" >/dev/null
  heard=mic=true
else
  heard=
  echo "SKIP  talk: whisper isn't set up (scripts/get-whisper.sh)"
fi

# The same from a phone, as far as that goes without one.
phone=$(r run -s "$ses" --label phone --focus=false -- sh -c \
  'printf "The first paragraph.\n\nThe second paragraph.\n"; exec cat')
sleep 1
r do "$here/tests/phone.lua" -s "$ses" session="$ses" block="$phone" device="$device" $heard \
  >"$tmp/phone.out" 2>"$tmp/phone.err"
cat "$tmp/phone.out"
[ -s "$tmp/phone.out" ] || { cat "$tmp/phone.err"; bad "the stand-in phone ran"; }
pass=$((pass + $(grep -c '^PASS' "$tmp/phone.out")))
fail=$((fail + $(grep -c '^FAIL' "$tmp/phone.out")))

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
