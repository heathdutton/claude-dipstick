#!/usr/bin/env bash
# Check the status line on this machine without touching the real tab.
# Part of claude-dipstick: https://github.com/heathdutton/claude-dipstick
#
#   bash tools/selftest.sh
#
# Prints the wiring, renders a sample payload, checks the width fit, the locale guard, the spend ledger and worktree
# detection against a throwaway repo.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# One clock for every render, so two renders of one payload can't disagree about a reset time because a minute ticked
# over between them.
CLAUDE_STATUSLINE_NOW=$(date +%s); export CLAUDE_STATUSLINE_NOW

payload() {  # $1 = session name ("" to omit), $2 = session id
  local name_field=""
  [ -n "$1" ] && name_field="\"session_name\":\"$1\","
  cat <<EOF
{"hook_event_name":"Status","session_id":"$2","cwd":"$PWD",$name_field
 "model":{"id":"claude-opus-5","display_name":"Opus 5"},
 "workspace":{"current_dir":"$PWD","project_dir":"$PWD"},
 "version":"0.0.0","output_style":{"name":"default"},
 "cost":{"total_cost_usd":0.5},
 "context_window":{"current_usage":{"input_tokens":10000,"cache_creation_input_tokens":20000,"cache_read_input_tokens":20000},"context_window_size":200000},
 "rate_limits":{"five_hour":{"used_percentage":14.000000000000002,"resets_at":$(( $(date +%s) + 9000 ))},
                "seven_day":{"used_percentage":6,"resets_at":$(( $(date +%s) + 400000 ))}},
 "exceeds_200k_tokens":false}
EOF
}

# Plain text, colors and OSC 8 links both stripped. A link's URL isn't on screen and must not count as cells.
strip() { LC_ALL=C perl -pe 's/\e\]8;;[^\a]*\a//g; s/\e\[[0-9;:]*m//g'; }

echo "== wiring =="
link="$HOME/.claude/statusline.sh"
if [ -L "$link" ]; then
  echo "  ~/.claude/statusline.sh -> $(readlink "$link")"
else
  echo "  ~/.claude/statusline.sh -- MISSING (run install.sh)"
fi
# Read it as JSON, not raw text. Anything that rewrites settings.json with an encoder that escapes forward slashes
# ("$HOME\/.claude\/statusline.sh") makes a plain grep report "pointing elsewhere" on a machine that's wired up fine.
statusline_cmd=$(python3 -c 'import json,sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(1)
sl = d.get("statusLine")
print(sl.get("command", "") if isinstance(sl, dict) else "")' \
  "$HOME/.claude/settings.json" 2>/dev/null)
case "$statusline_cmd" in
  *".claude/statusline.sh"*) echo "  settings.json -- pointed here" ;;
  "") echo "  settings.json -- no statusLine set (run install.sh)" ;;
  *)  echo "  settings.json -- pointing elsewhere: $statusline_cmd" ;;
esac
# Claude Code warns that subagentStatusLine is deprecated for as long as the key is set, whoever set it.
python3 -c 'import json, sys; sys.exit(0 if "subagentStatusLine" in json.load(open(sys.argv[1])) else 1)' \
  "$HOME/.claude/settings.json" 2>/dev/null \
  && echo "  settings.json -- still sets the deprecated subagentStatusLine (install.sh drops ours once the mod is in)"
echo "  mod -- $(python3 "$ROOT/tools/enable.py" --status 2>/dev/null || echo 'unknown, enable.py failed')"

# The same two layers statusline.sh reads, in order, so the glyphs these checks look for are the ones this machine
# renders: the default table in statusline.sh, then the local file patching whichever keys it names. The local file is a
# patch, so a key it doesn't mention falls through rather than reading as empty.
config_local="$HOME/.claude/statusline-config.local.txt"
config="the defaults in statusline.sh"
echo "  config -- $config"
[ -f "$config_local" ] && { config="$config_local"; echo "  config -- $config_local (local, layered on top)"; }
cfg() {  # <KEY> -> its value, local winning, else the default beside that key in statusline.sh
  local v hit
  # Table lines read `lower_name="${UPPER_NAME-default}"`, one per key.
  v="$(sed -n 's/^[a-z_0-9]*="\${'"$1"'-\(.*\)}"$/\1/p' "$ROOT/statusline.sh" | tail -1)"
  if [ -f "$config_local" ]; then
    hit="$(grep "^$1=" "$config_local" 2>/dev/null | tail -1 | cut -d= -f2- | tr -d '"')"
    [ -n "$hit" ] && v="$hit"
  fi
  printf '%s' "$v"
}

# Whatever glyph that config picked is what the worktree check looks for.
icon="$(cfg WORKTREE_ICON)"
[ -n "$icon" ] || icon="⋔"

# Everything is self-sourced, so the only wiring left to report is which account ~/.claude.json says is signed in.
cj="$HOME/.claude.json"
if [ -f "$cj" ]; then
  acct=$(sed -n 's/.*"displayName": *"\([^"]*\)".*/\1/p' "$cj" | head -1)
  [ -n "$acct" ] || acct=$(sed -n 's/.*"emailAddress": *"\([^"]*\)".*/\1/p' "$cj" | head -1)
  otype=$(sed -n 's/.*"organizationType": *"\([^"]*\)".*/\1/p' "$cj" | head -1)
  if [ -n "$acct" ]; then
    echo "  account -- $acct (${otype:-no plan reported})"
  else
    echo "  account -- no oauthAccount in ~/.claude.json (profile hidden, usage hidden)"
  fi
else
  echo "  account -- no ~/.claude.json (profile hidden, usage hidden)"
fi

# From here every render reads a copy of this machine's config and account, so the line still looks like yours, but a
# WEEKLY_BUDGET_USD in it books these fake sessions into the throwaway's ledger instead of your real week.
mkdir -p "$WORK/home/.claude"
[ -f "$config_local" ] && cp "$config_local" "$WORK/home/.claude/"
[ -f "$cj" ] && cp "$cj" "$WORK/home/"
HOME="$WORK/home"; export HOME

# Nor does any render here reach a forge: gh, bkt and acli are fakes, first on PATH. Each logs its call to FAKE_PR_LOG,
# then answers a PR's state, approvals and branch out of FAKE_PR_STATES ("<number or key> <STATE> [approvals]
# [branch]" lines) after FAKE_PR_SLEEP seconds, or fails when that file doesn't name it. acli answers a Jira status
# category as JSON.
# FAKE_PR_HANG becomes a sleep that never answers.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'EOF'
#!/bin/bash
printf '%s\n' "${0##*/} $*" >> "${FAKE_PR_LOG:-/dev/null}"
[ -n "${FAKE_PR_HANG:-}" ] && exec sleep "$FAKE_PR_HANG"
[ -n "${FAKE_PR_SLEEP:-}" ] && sleep "$FAKE_PR_SLEEP"
n=""
for a in "$@"; do case "$a" in *[0-9]) n=${a##*/} ;; esac; done
s=$(awk -v n="$n" '$1 == n { print $2, $3 + 0, $4 }' "${FAKE_PR_STATES:-/dev/null}" 2>/dev/null)
[ -n "$s" ] || exit 1
case "${0##*/}" in
  bkt)  printf '"%s"\n' "$s" ;;
  acli) printf '{"key": "%s",\n "fields": {"status": {"statusCategory": {"key": "%s", "name": "x"}}}}\n' \
          "$n" "${s%% *}" ;;
  *)    printf '%s\n' "$s" ;;
esac
EOF
chmod +x "$WORK/bin/gh"; ln -s gh "$WORK/bin/bkt"; ln -s gh "$WORK/bin/acli"
PATH="$WORK/bin:$PATH"; export PATH

echo ""
echo "== render =="
echo -n "  "
bash "$ROOT/statusline.sh" < <(payload "selftest session" "selftest-1")

# bash 3.2 has no \u escape in $'...', so a glyph written that way ships as six literal characters. That shipped once.
case "$(bash "$ROOT/statusline.sh" < <(payload "" "esc"))" in
  *'\u'*) echo "  FAIL -- literal \\u in the output (bash 3.2 cannot expand it; embed the glyph)"; exit 1 ;;
  *)       echo "  OK -- no unexpanded escapes in the rendered line" ;;
esac

# Claude Code discards the output of a status line that exits non-zero, so the line vanishes. Both shapes of render have
# to end clean.
bash "$ROOT/statusline.sh" < <(payload "" "rc") > /dev/null 2>&1
rc=$?
if [ "$rc" = 0 ]; then
  echo "  OK -- exits 0"
else
  echo "  FAIL -- exits $rc, so Claude Code shows nothing"; exit 1
fi

echo ""
echo "== width =="
# The bars size themselves to COLUMNS, which Claude Code exports. The footer keeps BAR_FIT_MARGIN columns of it, and the
# line must never run into them but should come within a bar's rounding. Cells are characters, so this needs UTF-8.
cells() { strip | LC_ALL=en_US.UTF-8 wc -m | tr -d ' '; }
bw="$(cfg BAR_WIDTH)"
margin="$(cfg BAR_FIT_MARGIN)"
case "$margin" in ''|*[!0-9]*) margin=5 ;; esac
# Rendered against a throwaway repo on a short branch, so this measures the layout rather than today's branch name.
# Checked out as `statusline-account-scope` the live repo put the line 6 cells over at COLUMNS=110, which is a real
# overrun (the bars bottom out at BAR_WIDTH_MIN and Ink clips the tail) but says nothing about the fit.
git init -q -b main "$WORK/fitrepo" 2>/dev/null
git -C "$WORK/fitrepo" -c user.name=selftest -c user.email=selftest@example.invalid \
  commit -q --allow-empty -m init 2>/dev/null
fit_payload="$(cd "$WORK/fitrepo" && payload "" "fit")"   # one payload for every render, or the reset times straddle a minute
# With a warm prompt cache, the steady state after the first response. Without one the line holds a cell for a flame
# that never comes.
fit_payload="${fit_payload/\"exceeds_200k_tokens\":false/\"exceeds_200k_tokens\":false,\"prompt_cache\":{\"warm\":true,\"caching_observed\":true,\"ttl\":\"1h\",\"expires_at\":$((CLAUDE_STATUSLINE_NOW + 1800))}}"
if [ "${bw:-auto}" != "auto" ]; then
  echo "  skipped -- BAR_WIDTH pinned to $bw in $config"
else
  for cols in 110 160; do
    w=$(( $(COLUMNS=$cols bash "$ROOT/statusline.sh" <<< "$fit_payload" | cells) - 1 ))   # minus the newline
    if [ "$w" -gt $((cols - margin)) ]; then
      echo "  FAIL -- $w cells at COLUMNS=$cols runs into the footer's $margin-column margin"; exit 1
    elif [ "$w" -lt $((cols - margin - 3)) ]; then
      echo "  FAIL -- $w cells at COLUMNS=$cols leaves the right side empty"; exit 1
    else
      echo "  OK -- $w cells at COLUMNS=$cols"
    fi
  done
fi
# A C locale counts bytes, which makes every glyph three or four cells and the fit come out short. statusline.sh
# switches itself to UTF-8.
utf="$(COLUMNS=160 bash "$ROOT/statusline.sh" <<< "$fit_payload")"
c="$(env -i HOME="$HOME" PATH="$PATH" LANG=C COLUMNS=160 CLAUDE_STATUSLINE_NOW="$CLAUDE_STATUSLINE_NOW" bash "$ROOT/statusline.sh" <<< "$fit_payload" 2>&1)"
if [ "$utf" = "$c" ]; then
  echo "  OK -- same line under LANG=C"
else
  echo "  FAIL -- LANG=C renders differently:"; printf '    %s\n' "$(printf '%s' "$c" | strip)"; exit 1
fi

echo ""
echo "== cost =="
# The payload carries $0.50. It's a bill only on an API key (no oauthAccount), so it shows there and not on a
# subscription. Whole dollars, nearest, and under 50c rounds to zero and hides along with a true zero. Both accounts
# come from throwaway HOMEs, so this says nothing about the real one.
cost_icon="$(cfg COST_ICON)"
[ -n "$cost_icon" ] || cost_icon="󰇁"
mkdir -p "$WORK/api" "$WORK/sub"
printf '{"oauthAccount":{"displayName":"Heath","emailAddress":"heath@example.com","organizationType":"claude_max","organizationRateLimitTier":"default_claude_max_20x"}}\n' > "$WORK/sub/.claude.json"
cost_at() {  # <usd> -> the API-key line at that cost
  HOME="$WORK/api" bash "$ROOT/statusline.sh" \
    <<< "${fit_payload/\"total_cost_usd\":0.5/\"total_cost_usd\":$1}" | strip
}
api="$(HOME="$WORK/api" bash "$ROOT/statusline.sh" <<< "$fit_payload" | strip)"
sub="$(HOME="$WORK/sub" bash "$ROOT/statusline.sh" <<< "$fit_payload" | strip)"
case "$api" in
  *"$cost_icon 1"*) echo "  OK -- API key: \$0.50 rounds up to $cost_icon 1" ;;
  *) echo "  FAIL -- API key: cost missing from: $api"; exit 1 ;;
esac
case "$(cost_at 12.4)" in
  *"$cost_icon 12"*) echo "  OK -- \$12.40 rounds down to $cost_icon 12" ;;
  *) echo "  FAIL -- \$12.40 did not render as $cost_icon 12"; exit 1 ;;
esac
case "$(cost_at 0.49)" in
  *"$cost_icon"*) echo "  FAIL -- 49c showed instead of rounding to nothing"; exit 1 ;;
  *) echo "  OK -- under 50c hidden rather than shown as 0" ;;
esac
case "$(cost_at 0)" in
  *"$cost_icon"*) echo "  FAIL -- API key: zero cost still shows"; exit 1 ;;
  *) echo "  OK -- API key: zero cost hidden" ;;
esac
case "$sub" in
  *"$cost_icon"*) echo "  FAIL -- personal Max: the notional figure shows"; exit 1 ;;
  *) echo "  OK -- personal Max: notional cost hidden" ;;
esac
# An org seat is where somebody accounts for the spend, so "billed" shows it there and follows a swap on its own.
# Pinning SHOW_COST=always instead is what put a meaningless $49 on a personal login after switching accounts.
mkdir -p "$WORK/ent" "$WORK/team"
printf '{"oauthAccount":{"displayName":"Heath","emailAddress":"heath@acme.test","organizationType":"claude_enterprise","organizationRateLimitTier":"default_enterprise"}}\n' > "$WORK/ent/.claude.json"
printf '{"oauthAccount":{"displayName":"Heath","emailAddress":"heath@acme.test","organizationType":"claude_team","organizationRateLimitTier":"default_team"}}\n' > "$WORK/team/.claude.json"
for org in ent team; do
  case "$(HOME="$WORK/$org" bash "$ROOT/statusline.sh" <<< "$fit_payload" | strip)" in
    *"$cost_icon 1"*) echo "  OK -- $org seat: cost shows without SHOW_COST=always" ;;
    *) echo "  FAIL -- $org seat: cost hidden, so a work login needs the flag again"; exit 1 ;;
  esac
done

echo ""
echo "== weekly budget =="
# The ledger is the only state this script owns, so it gets checked for everything that would quietly corrupt a week: a
# session counted twice, a resume reporting zero, last week's rows, a torn line from a simultaneous render, and
# unbounded growth.
bud_home="$WORK/budget"; mkdir -p "$bud_home/.claude"
printf 'WEEKLY_BUDGET_USD=1000\nSHOW_BUDGET_LABEL=1\n' > "$bud_home/.claude/statusline-config.local.txt"
bud_ledger="$bud_home/.claude/statusline-spend.tsv"
# BAR_DIGITS=sub draws bar labels in subscript digits, so they come back to ASCII before anything compares them.
desub() { perl -CSD -pe 's/([\x{2080}-\x{2089}])/chr(ord($1)-0x2080+0x30)/ge'; }
bud() {  # <session> <usd> -> the rendered line
  local p="${fit_payload/\"total_cost_usd\":0.5/\"total_cost_usd\":$2}"
  HOME="$bud_home" bash "$ROOT/statusline.sh" <<< "${p/\"session_id\":\"fit\"/\"session_id\":\"$1\"}" | strip | desub
}
bud_want() {  # <expected dollars> <what it is checking>
  case "$1" in
    *"B: $2"*) echo "  OK -- $3" ;;
    *) echo "  FAIL -- $3 (wanted B: $2) in: ${1##*  }"; exit 1 ;;
  esac
}
bud a 10  > /dev/null
bud_want "$(bud a 25)"  25 "one session's later figure replaces its earlier one"
bud_want "$(bud b 30)"  55 "a second session adds to it"
bud_want "$(bud a 0)"   55 "a resumed session reporting 0 does not walk it back"
# Last week's rows, a line with no tabs, and a non-numeric stamp all get dropped.
printf 'lastweek\t%s\t99999\n' "$((CLAUDE_STATUSLINE_NOW - 14 * 86400))" >> "$bud_ledger"
printf 'no-tabs-at-all\n' >> "$bud_ledger"
printf 'bad\tNOTANUMBER\t500\n' >> "$bud_ledger"
bud_want "$(bud b 30)" 55 "last week's rows and malformed ones ignored"
# A session open across the boundary reports its whole cost, and only what it spent past last week's figure is this
# week's. A week ago to the second is always last week, whatever day today is.
CLAUDE_STATUSLINE_NOW=$((CLAUDE_STATUSLINE_NOW - 7 * 86400)) bud x 40 > /dev/null
bud_want "$(bud x 41)" 56 "a session spanning the week boundary adds only this week's share"
# Twenty windows rendering at once. Append-only is what makes this safe... read-modify-write loses rows here, and an
# ended session never re-adds itself.
rm -f "$bud_ledger"
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do bud "s$i" 1 > /dev/null & done
wait
torn=$(awk -F'\t' 'NF!=4 || $3 !~ /^[0-9]+$/ || $4 !~ /^[0-9]+$/' "$bud_ledger" | wc -l | tr -d ' ')
distinct=$(cut -f2 "$bud_ledger" | sort -u | wc -l | tr -d ' ')
if [ "$torn" = 0 ] && [ "$distinct" = 20 ]; then
  echo "  OK -- 20 concurrent sessions, no torn or lost rows"
else
  echo "  FAIL -- concurrent writes lost rows ($distinct/20 sessions, $torn torn)"; exit 1
fi
bud_want "$(bud probe 0)" 20 "and they add up"
# A session ticking up past LEDGER_MAX has to compact rather than grow forever. Seeded rather than rendered 70 times,
# since the growth is what is under test and 70 renders is 6 seconds.
rm -f "$bud_ledger"
bud grow 1 > /dev/null                        # one real render, so the seeded rows carry the key this build writes
bud_acct_key="$(cut -f1 "$bud_ledger" | head -1)"
i=2
while [ "$i" -le 70 ]; do
  printf '%s\tgrow\t%s\t%s00\n' "$bud_acct_key" "$CLAUDE_STATUSLINE_NOW" "$i" >> "$bud_ledger"
  i=$((i + 1))
done
bud_want "$(bud grow 70)" 70 "compaction keeps the total"
rows=$(wc -l < "$bud_ledger" | tr -d ' ')
if [ "$rows" -le 64 ]; then
  echo "  OK -- ledger compacts instead of growing ($rows rows, was 70)"
else
  echo "  FAIL -- ledger grew to $rows rows unchecked"; exit 1
fi
# A read-only ~/.claude must still render and still exit 0, or the line vanishes.
chmod a-w "$bud_home/.claude"
bud_ro="$(bud ro 5)"; bud_rc=$?
chmod u+w "$bud_home/.claude"
if [ "$bud_rc" = 0 ]; then
  bud_want "$bud_ro" 75 "an unwritable ledger still renders the week"
else
  echo "  FAIL -- unwritable ledger exited $bud_rc, so the line disappears"; exit 1
fi
# The money is per account, so the ledger is. A work seat's week must not follow you to a personal login, and must still
# be there when you switch back.
rm -f "$bud_ledger"
bud_acct() {  # <organizationType> <email>
  printf '{"oauthAccount":{"displayName":"A","emailAddress":"%s","organizationType":"%s","organizationRateLimitTier":"t"}}\n' \
    "$2" "$1" > "$bud_home/.claude.json"
}
bud_acct claude_enterprise work@acme.test
bud w1 40 > /dev/null
bud_want "$(bud w2 30)" 70 "a work seat accumulates its own week"
bud_acct claude_max personal@example.test
bud_want "$(bud p1 5)" 5 "switching accounts does not carry that spend over"
bud_acct claude_enterprise work@acme.test
bud_want "$(bud w2 30)" 70 "and the work week survives the round trip"
bud_acct claude_ultra personal@example.test
bud_want "$(bud p2 7)" 12 "a claude_ultra type keeps the week its claude_max name started"
if grep -q '@' "$bud_ledger"; then
  echo "  FAIL -- an email address landed in the ledger"; exit 1
else
  echo "  OK -- accounts keyed by hash, no address in the file"
fi
rm -f "$bud_home/.claude.json"

# And none of it happens without a budget set.
rm -f "$bud_home/.claude/statusline-config.local.txt" "$bud_ledger"
HOME="$bud_home" bash "$ROOT/statusline.sh" <<< "$fit_payload" > /dev/null
if [ -e "$bud_ledger" ]; then
  echo "  FAIL -- ledger written with no WEEKLY_BUDGET_USD set"; exit 1
else
  echo "  OK -- no budget, no bar, no file"
fi

echo ""
echo "== task line and agent rows =="
# A task list with work left puts a second line under the first, and all done it goes. The agent panel comes back as one
# JSON line per task.
mkdir -p "$WORK/api/.claude/tasks/selftest-tasks"
printf '{\n  "id": "1",\n  "subject": "Read the spec",\n  "activeForm": "Reading the spec",\n  "status": "completed"\n}\n' > "$WORK/api/.claude/tasks/selftest-tasks/1.json"
printf '{\n  "id": "2",\n  "subject": "Write it",\n  "activeForm": "Writing the migration",\n  "status": "in_progress"\n}\n' > "$WORK/api/.claude/tasks/selftest-tasks/2.json"
task_out="$(HOME="$WORK/api" bash "$ROOT/statusline.sh" <<< "${fit_payload/\"session_id\":\"fit\"/\"session_id\":\"selftest-tasks\"}" | strip)"
case "$(printf '%s\n' "$task_out" | wc -l | tr -d ' ')/$task_out" in
  2/*"Writing the migration"*) echo "  OK -- second line with the task in progress" ;;
  *) echo "  FAIL -- expected two lines and the active task:"; printf '    %s\n' "$task_out"; exit 1 ;;
esac
printf '{\n  "id": "2",\n  "status": "completed"\n}\n' > "$WORK/api/.claude/tasks/selftest-tasks/2.json"
n=$(HOME="$WORK/api" bash "$ROOT/statusline.sh" <<< "${fit_payload/\"session_id\":\"fit\"/\"session_id\":\"selftest-tasks\"}" | wc -l | tr -d ' ')
[ "$n" = 1 ] && echo "  OK -- one line once every task is done" || { echo "  FAIL -- $n lines with every task done"; exit 1; }
rows="$(printf '%s' '{"hook_event_name":"SubagentStatus","session_id":"x","columns":100,"tasks":[{"id":"a1","name":"reviewer","status":"running","description":"checking the tests","model":"claude-sonnet-5","effort":"high","contextWindowSize":200000,"tokenCount":50000},{"id":"a2","name":"builder","status":"running","description":"writing it","model":"claude-opus-5","contextWindowSize":200000,"tokenCount":120000}]}' | bash "$ROOT/statusline.sh")"
if printf '%s\n' "$rows" | python3 -c '
import json, sys
rows = [json.loads(l) for l in sys.stdin if l.strip()]
ok = len(rows) == 2 and [r["id"] for r in rows] == ["a1", "a2"] and all("\x1b[" in r["content"] and "reviewer" in rows[0]["content"] for r in rows)
sys.exit(0 if ok else 1)'; then
  echo "  OK -- two agent rows, valid JSON, styled"
else
  echo "  FAIL -- agent rows:"; printf '    %s\n' "$rows"; exit 1
fi

# A repo git cannot read must not read as clean. Empty --porcelain output also comes back with no git on PATH, on a
# checkout git refuses for dubious ownership, and on a corrupt index... a green tick over any of those is a claim the
# script is in no position to make.
mkdir -p "$WORK/unreadable/.git"
unreadable_payload="$(cd "$WORK/unreadable" && payload "" "unreadable")"
unreadable_out="$(cd "$WORK/unreadable" && printf '%s' "$unreadable_payload" | bash "$ROOT/statusline.sh" | strip)"
case "$unreadable_out" in
  *"$(printf '\xe2\x9c\x93')"*) echo "  FAIL -- claims clean on a repo git exits 128 on:"; printf '    %s\n' "$unreadable_out"; exit 1 ;;
  *) echo "  OK -- says nothing when git cannot read the repo" ;;
esac

echo ""
echo "== agent-row mod =="
# enable.py runs against a stand-in claude that writes what `claude plugin install` writes, so nothing real gets
# installed. Each case gets a home of its own.
mod_bin="$WORK/mod-bin"
mkdir -p "$mod_bin"
cat > "$mod_bin/claude" <<'PY'
#!/usr/bin/env python3
# Logs each call, then writes what `claude plugin install` and `claude plugin marketplace remove` write to the files
# enable.py reads. A non-empty FAKE_CLAUDE_FAIL fails every call with that message.
import json, os, sys
from pathlib import Path

args = sys.argv[1:]
home = Path(os.environ["HOME"])
with open(home / "claude-calls.log", "a") as log:
    log.write(" ".join(args) + "\n")
if os.environ.get("FAKE_CLAUDE_FAIL"):
    sys.exit(print(os.environ["FAKE_CLAUDE_FAIL"], file=sys.stderr) or 1)

def load(path, default):
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return default

files = {"known": home / ".claude/plugins/known_marketplaces.json",
         "installed": home / ".claude/plugins/installed_plugins.json", "settings": home / ".claude/settings.json"}
known = load(files["known"], {})
installed = load(files["installed"], {"version": 2, "plugins": {}})
settings = load(files["settings"], {})

if args[:3] == ["plugin", "marketplace", "remove"]:
    name = args[3]
    known.pop(name, None)
    installed["plugins"] = {k: v for k, v in installed["plugins"].items() if not k.endswith("@" + name)}
    enabled = settings.get("enabledPlugins", {})
    settings["enabledPlugins"] = {k: v for k, v in enabled.items() if not k.endswith("@" + name)}
elif args[:2] == ["plugin", "install"] and "--marketplace" in args:
    plugin, root = args[2], args[args.index("--marketplace") + 1]
    name = load(Path(root) / ".claude-plugin/marketplace.json", {})["name"]
    source = {"source": "directory", "path": root}
    if name in known and known[name]["source"] != source:
        sys.exit(print(f'Marketplace "{name}" is already added from a different source', file=sys.stderr) or 1)
    known[name] = {"source": source, "installLocation": root}
    installed["plugins"][f"{plugin}@{name}"] = [{"scope": "user", "installPath": root + "/mod"}]
    settings.setdefault("enabledPlugins", {})[f"{plugin}@{name}"] = True
    settings.setdefault("extraKnownMarketplaces", {})[name] = {"source": source}
else:
    sys.exit(2)

for key, data in (("known", known), ("installed", installed), ("settings", settings)):
    files[key].parent.mkdir(parents=True, exist_ok=True)
    files[key].write_text(json.dumps(data, indent=2) + "\n")
PY
chmod +x "$mod_bin/claude"
mod_root="$(cd "$ROOT" && pwd -P)"
ours_line='{"type": "command", "command": "bash \"$HOME/.claude/statusline.sh\"", "refreshInterval": 60}'
ours_rows='{"type": "command", "command": "bash \"$HOME/.claude/statusline.sh\""}'

mod_home() {  # <name> [settings.json content] -> a new home holding only that
  local h="$WORK/mod-$1"
  mkdir -p "$h/.claude"
  [ -n "${2:-}" ] && printf '%s\n' "$2" > "$h/.claude/settings.json"
  printf '%s' "$h"
}
enable_in() {  # <home> [no-claude | failing-claude] -> what enable.py printed, both streams
  local refuse=""
  [ "${2:-}" = failing-claude ] && refuse="Error: directory marketplaces are blocked by policy"
  if [ "${2:-}" = no-claude ]; then
    # find_claude falls back to the usual install paths, so taking the stand-in off PATH would find the real one.
    HOME="$1" python3 -B -c 'import sys
sys.path.insert(0, sys.argv[1])
sys.argv = sys.argv[:1]
import enable
enable.find_claude = lambda: None
sys.exit(enable.main())' "$ROOT/tools" 2>&1
  else
    HOME="$1" PATH="$mod_bin:$PATH" FAKE_CLAUDE_FAIL="$refuse" python3 -B "$ROOT/tools/enable.py" 2>&1
  fi
}
mod_status() { HOME="$1" python3 -B "$ROOT/tools/enable.py" --status 2>&1; }  # <home>
calls() { cat "$1/claude-calls.log" 2>/dev/null; }  # <home> -> each claude call made there, one a line
holds() {  # <home> <Python test over s, that home's settings, and e, enable.py> -> exit 0 when it's true
  python3 -B -c 'import json, sys
sys.path.insert(0, sys.argv[1])
import enable as e
s = json.load(open(sys.argv[2] + "/.claude/settings.json"))
sys.exit(0 if eval("(" + sys.argv[3] + ")") else 1)' "$ROOT/tools" "$1" "$2"
}
mod_fail() { echo "  FAIL -- $1"; exit 1; }
install_call="plugin install dipstick --marketplace $mod_root --scope user"

h="$(mod_home fresh)"
out="$(enable_in "$h")"
[ "$out" = "installed the agent-row mod, enabled" ] || mod_fail "a fresh home said: $out"
[ "$(calls "$h")" = "$install_call" ] || mod_fail "a fresh home called claude as: $(calls "$h")"
holds "$h" 's["statusLine"] == e.DESIRED and "subagentStatusLine" not in s
  and s["enabledPlugins"] == {"dipstick@claude-dipstick": True}' \
  || mod_fail "a fresh home's settings: $(cat "$h/.claude/settings.json")"
echo "  OK -- a fresh home gets the line and the mod, and keeps what the install wrote to settings"
out="$(enable_in "$h")"
[ "$out" = "already set" ] && [ "$(calls "$h")" = "$install_call" ] \
  || mod_fail "a second run said '$out' and called claude as: $(calls "$h")"
echo "  OK -- a second run changes nothing and never calls claude"
[ "$(mod_status "$h")" = "dipstick@claude-dipstick, read from $mod_root/mod" ] \
  || mod_fail "--status says: $(mod_status "$h")"
echo "  OK -- --status names the folder the mod is read from"

# Turning it off in /plugin is the user's call, and a later run must not turn it back on.
holds "$h" 's["enabledPlugins"]["dipstick@claude-dipstick"]' || mod_fail "no enabledPlugins entry to turn off"
python3 -c 'import json, sys
p = sys.argv[1] + "/.claude/settings.json"; s = json.load(open(p))
s["enabledPlugins"]["dipstick@claude-dipstick"] = False; json.dump(s, open(p, "w"))' "$h"
out="$(enable_in "$h")"
[ "$out" = "already set" ] && holds "$h" 's["enabledPlugins"]["dipstick@claude-dipstick"] is False' \
  || mod_fail "a mod turned off came back on, saying: $out"
case "$(mod_status "$h")" in
  *", disabled") echo "  OK -- a mod turned off stays off, and --status says so" ;;
  *) mod_fail "--status on a mod turned off: $(mod_status "$h")" ;;
esac

h="$(mod_home upgrade "{\"statusLine\": $ours_line, \"subagentStatusLine\": $ours_rows}")"
out="$(enable_in "$h")"
[ "$out" = "installed the agent-row mod, dropped subagentStatusLine" ] || mod_fail "an old install said: $out"
holds "$h" '"subagentStatusLine" not in s and s["statusLine"] == e.DESIRED' \
  || mod_fail "an old install's settings: $(cat "$h/.claude/settings.json")"
ls "$h/.claude/"settings.json.bak.* > /dev/null 2>&1 || mod_fail "settings rewritten with no backup"
echo "  OK -- an install from before the mod loses its subagentStatusLine once the mod is in, backed up first"

theirs_rows='{"type": "command", "command": "my-rows.sh"}'
h="$(mod_home theirs "{\"statusLine\": $ours_line, \"subagentStatusLine\": $theirs_rows}")"
out="$(enable_in "$h")"
[ "$out" = "installed the agent-row mod, kept a subagentStatusLine that isn't ours (my-rows.sh)" ] \
  && holds "$h" 's["subagentStatusLine"]["command"] == "my-rows.sh"' || mod_fail "someone else's rows: $out"
echo "  OK -- someone else's subagentStatusLine stays, and the run says so"

# Claude Code refuses an install from this folder while the name points at another, so the old one goes first.
h="$(mod_home elsewhere)"
mkdir -p "$h/.claude/plugins"
printf '{"claude-dipstick": {"source": {"source": "directory", "path": "%s"}}}\n' "$WORK/old-clone" \
  > "$h/.claude/plugins/known_marketplaces.json"
printf '{"version": 2, "plugins": {"dipstick@claude-dipstick": [{"scope": "user"}]}}\n' \
  > "$h/.claude/plugins/installed_plugins.json"
[ "$(mod_status "$h")" = "dipstick@claude-dipstick, read from $WORK/old-clone" ] \
  || mod_fail "--status on a mod from another folder: $(mod_status "$h")"
out="$(enable_in "$h")"
[ "$out" = "installed the agent-row mod, enabled" ] \
  && [ "$(calls "$h")" = "plugin marketplace remove claude-dipstick
$install_call" ] && [ "$(mod_status "$h")" = "dipstick@claude-dipstick, read from $mod_root/mod" ] \
  || mod_fail "a mod from another folder: '$out', then $(mod_status "$h"), after: $(calls "$h")"
echo "  OK -- a same-named marketplace in another folder is removed, and the mod comes from here"

# Where the mod can't go in, the deprecated key keeps the rows styled for as long as Claude Code reads it.
for how in failing-claude no-claude; do
  h="$(mod_home "$how")"
  out="$(enable_in "$h" "$how")"
  rc=$?
  case "$how" in
    failing-claude) said="Error: directory marketplaces are blocked by policy" ;;
    no-claude) said="no claude command" ;;
  esac
  [ "$rc" = 0 ] && [ "$out" = "mod not installed: $said, enabled, added subagentStatusLine" ] \
    && holds "$h" 's["subagentStatusLine"] == e.DESIRED_SUBAGENT' && [ "$(mod_status "$h")" = "not installed" ] \
    || mod_fail "$how exited $rc, saying: $out"
done
[ -z "$(calls "$h")" ] || mod_fail "no claude, and still called: $(calls "$h")"
echo "  OK -- a refused install, or no claude at all, leaves subagentStatusLine drawing the rows"

h="$(mod_home broken '{ "statusLine": ')"
cp "$h/.claude/settings.json" "$WORK/mod-broken.json"
out="$(enable_in "$h")"
rc=$?
[ "$rc" = 1 ] && case "$out" in "cannot read settings.json"*) true ;; *) false ;; esac \
  && [ -z "$(calls "$h")" ] && cmp -s "$h/.claude/settings.json" "$WORK/mod-broken.json" \
  || mod_fail "a settings.json that won't parse: rc $rc, '$out', claude called as: $(calls "$h")"
echo "  OK -- a settings.json that won't parse stops it before claude runs"

h="$(mod_home optout '{"statusLine": {"type": "command", "command": "mine.sh"}}')"
touch "$h/.claude/.no-repo-statusline"
cp "$h/.claude/settings.json" "$WORK/mod-optout.json"
out="$(enable_in "$h")"
[ "$out" = "opted out (.no-repo-statusline)" ] && [ -z "$(calls "$h")" ] && [ ! -e "$h/.claude/plugins" ] \
  && cmp -s "$h/.claude/settings.json" "$WORK/mod-optout.json" || mod_fail "the opt-out: $out"
echo "  OK -- the opt-out leaves settings and plugins alone"

# validate finds the hooks by looking in the folder and never follows the marketplace's source, so a wrong path there,
# or a plugin renamed out from under enable.py, would pass it and only fail on a real install.
python3 -B -c 'import json, sys
sys.path.insert(0, sys.argv[1])
import enable
names = []
for entry in json.loads((enable.ROOT / ".claude-plugin/marketplace.json").read_text())["plugins"]:
    manifest = json.loads((enable.ROOT / entry["source"] / ".claude-plugin/plugin.json").read_text())
    if manifest["name"] != entry["name"]:
        sys.exit(entry["source"] + " holds " + manifest["name"] + ", listed as " + entry["name"])
    names.append(entry["name"])
if enable.PLUGIN not in names:
    sys.exit("enable.py installs " + enable.PLUGIN + ", and the marketplace lists " + ", ".join(names))' \
  "$ROOT/tools" 2>&1 || mod_fail "the marketplace, the mod and enable.py disagree"
echo "  OK -- the marketplace leads to the mod enable.py installs"

if command -v claude > /dev/null 2>&1; then
  for target in "$ROOT" "$ROOT/mod"; do
    v_out="$(claude plugin validate "$target" 2>&1)" \
      || { echo "  FAIL -- claude plugin validate $target:"; printf '    %s\n' "$v_out"; exit 1; }
  done
  echo "  OK -- claude plugin validate passes the marketplace and the mod"
  t_out="$(claude plugin test "$ROOT/mod" 2>&1)" \
    || { echo "  FAIL -- claude plugin test:"; printf '    %s\n' "$t_out"; exit 1; }
  echo "  OK -- the mod's own tests pass ($(printf '%s\n' "$t_out" | grep -c '(pass)') of them)"
else
  echo "  SKIP -- no claude on PATH to validate the mod or run its tests"
fi

echo ""
echo "== worktree =="
# A throwaway repo, so this says nothing about the repo the test runs from. Its own identity, so a machine without a
# global user.email still gets a commit rather than a branchless repo.
git init -q -b main "$WORK/repo" 2>/dev/null
git -C "$WORK/repo" -c user.name=selftest -c user.email=selftest@example.invalid \
  commit -q --allow-empty -m init 2>/dev/null
git -C "$WORK/repo" worktree add -q "$WORK/repo-TICKET-1" -b TICKET-1 2>/dev/null
# Assert the setup before anything leans on it. Without this a repo that failed to get a commit reports itself as
# "unpushed mark missing", which sends you looking at the wrong file... it was an intermittent mystery for a while.
if ! git -C "$WORK/repo" rev-parse --verify -q refs/heads/main > /dev/null; then
  echo "  FAIL -- setup: throwaway repo has no refs/heads/main, so the git checks below mean nothing"; exit 1
fi

wt_render() { (cd "$1" && bash "$ROOT/statusline.sh" < <(payload "" "wt")) | strip; }
mkdir -p "$WORK/repo/sub/deep"
main_line="$(wt_render "$WORK/repo")"
sub_line="$(wt_render "$WORK/repo/sub/deep")"
wt_line="$(wt_render "$WORK/repo-TICKET-1")"
# A subdirectory of a plain repo is the easy false positive. Below the root git returns an absolute --git-dir but a
# relative --git-common-dir, so a raw string compare calls every subdir a worktree.
case "$sub_line" in
  *"$icon"*) echo "  FAIL -- subdirectory of a plain repo showed a worktree marker"; echo "    $sub_line"; exit 1 ;;
  *)         echo "  OK -- plain repo subdirectory unmarked (${sub_line%%  *})" ;;
esac
case "$main_line" in
  *"$icon"*) echo "  FAIL -- main checkout showed a worktree marker"; echo "    $main_line"; exit 1 ;;
  *)         echo "  OK -- main checkout unmarked" ;;
esac
# Second element of the line, between the double-space separators, is the repo mark.
wt_repo=${wt_line#*  }; wt_repo=${wt_repo%%  *}
case "$wt_line" in
  *"$icon"*) echo "  OK -- linked worktree marked: $wt_repo" ;;
  *)         echo "  FAIL -- linked worktree unmarked"; echo "    $wt_line"; exit 1 ;;
esac

echo ""
echo "== links and unpushed =="
# With an origin the branch links to its page, and till the remote has the commit the unpushed mark leads the clean or
# dirty mark. No network... the remote ref is written by hand.
unpushed="$(cfg UNPUSHED_ICON)"
[ -n "$unpushed" ] || unpushed="󰅧"
git -C "$WORK/repo" remote add origin git@github.com:acme/app.git 2>/dev/null
raw="$(cd "$WORK/repo" && bash "$ROOT/statusline.sh" < <(payload "" "lnk"))"
case "$raw" in
  *$'\e]8;;https://github.com/acme/app/tree/main\a'*) echo "  OK -- branch links to https://github.com/acme/app/tree/main" ;;
  *) echo "  FAIL -- no branch link in: $(printf '%s' "$raw" | strip)"; exit 1 ;;
esac
case "$(printf '%s' "$raw" | strip)" in
  *"main  $unpushed ✓"*) echo "  OK -- unpushed mark beside the clean mark while origin lacks the branch" ;;
  *) echo "  FAIL -- unpushed mark missing: $(printf '%s' "$raw" | strip)"; exit 1 ;;
esac
case "$(cd "$WORK/repo" && SHOW_GIT_STATUS=0 bash "$ROOT/statusline.sh" < <(payload "" "lnk") | strip)" in
  *"main  $unpushed  "*) echo "  OK -- the unpushed mark stays without the clean or dirty mark" ;;
  *) echo "  FAIL -- SHOW_GIT_STATUS=0 lost the unpushed mark"; exit 1 ;;
esac
git -C "$WORK/repo" update-ref refs/remotes/origin/main HEAD
case "$(wt_render "$WORK/repo")" in
  *"$unpushed"*) echo "  FAIL -- unpushed mark still shows once origin has the commit"; exit 1 ;;
  *) echo "  OK -- mark gone once origin has the commit" ;;
esac
# The link's escape must not count toward the width, or the fit comes out short.
lw=$(( $(printf '%s' "$raw" | strip | LC_ALL=en_US.UTF-8 wc -m) ))
[ "$lw" -gt 40 ] && echo "  OK -- linked line still measures as text ($lw cells)"

echo ""
echo "== pull requests =="
# A PR counts where it was said, so the transcript holds one link from every kind of line that must count and every
# kind that must not, in Claude Code's own key order, since the scan reads a line's kind off its first bytes. Rendered
# under a home with no config, so the defaults are what's checked.
pr_home="$WORK/prhome"; mkdir -p "$pr_home/.claude"
bb=https://bitbucket.org/acme/etl/pull-requests
asst() {  # <content blocks> -> a reply line holding them
  printf '{"parentUuid":"p","isSidechain":false,"message":{"model":"m","id":"msg","type":"message","role":"assistant",%s\n' \
    "\"content\":[$1]},\"type\":\"assistant\",\"uuid\":\"x\"}"
}
user() {  # <content, already JSON> [extra keys] -> a user line holding it
  printf '{"parentUuid":"p","isSidechain":false,"type":"user","message":{"role":"user","content":%s}%s,"uuid":"u"}\n' "$1" "${2-}"
}
{
  printf '{"parentUuid":null,"isSidechain":false,"attachment":{"type":"nested_memory","content":"%s/1"},"type":"attachment"}\n' "$bb"
  user "\"look at $bb/2 please\""
  asst "{\"type\":\"tool_use\",\"id\":\"t1\",\"name\":\"Bash\",\"input\":{\"command\":\"bkt pr view $bb/12\"}}"
  user "[{\"tool_use_id\":\"t1\",\"type\":\"tool_result\",\"content\":\"$bb/3 by someone else\"}]"
  asst "{\"type\":\"text\",\"text\":\"Opened $bb/4, upstream is https://github.com/other/thing/pull/9\"}"
  user "\"skill body naming $bb/5\"" ',"isMeta":true'
  printf '{"parentUuid":"p","isSidechain":false,"attachment":{"type":"queued_command","prompt":"also %s/6/diff"},"type":"attachment"}\n' \
    "${bb/acme/ACME}"
  printf '{"type":"api-request-blob","sessionId":"s","hash":"h","message":{"role":"user","content":"%s/7"}}\n' "$bb"
  printf '{"type":"pr-link","sessionId":"s","prNumber":10,"prUrl":"%s/10","prRepository":"acme/etl"}\n' "$bb"
  asst "{\"type\":\"thinking\",\"thinking\":\"\",\"signature\":\"s\"},{\"type\":\"text\",\"text\":\"Pushed $bb/11\"},{\"type\":\"tool_use\",\"id\":\"t2\",\"name\":\"Bash\",\"input\":{\"command\":\"open $bb/13\"}}"
  user "\"<task-notification>\\n<result>opened $bb/14</result>\""
  user "\"<bash-stdout>$bb/15</bash-stdout>\""
  asst "{\"type\":\"text\",\"text\":\"API https://api.github.com/repos/acme/etl/pulls/16, MR https://gitlab.com/acme/etl/-/merge_requests/17, again $bb/2#comment-1\"}"
} > "$WORK/pr.jsonl"
pr_render() {  # <transcript> <pr field or ""> [VAR=value...] -> the raw line, rendered in the throwaway repo
  local t=$1 pr=$2 p; shift 2
  p="$(cd "$WORK/repo" && payload "" "pr")"
  p="${p/\"session_id\"/\"transcript_path\":\"$t\",\"session_id\"}"
  [ -n "$pr" ] && p="${p/\"session_id\"/\"pr\":$pr,\"session_id\"}"
  (cd "$WORK/repo" && env HOME="$pr_home" "$@" bash "$ROOT/statusline.sh" <<< "$p")
}
case "$(pr_render "$WORK/pr.jsonl" "" PR_MAX=20 | strip)" in
  *"main  #2 !17 #11 #10 #6 #9 #4  "*)
    echo "  OK -- prompts, queued prompts, reply text and pr-link count, newest first, right of the branch" ;;
  *) echo "  FAIL -- every PR said: $(pr_render "$WORK/pr.jsonl" "" PR_MAX=20 | strip)"; exit 1 ;;
esac
pr_raw="$(pr_render "$WORK/pr.jsonl" "")"
case "$(printf '%s' "$pr_raw" | strip)" in
  *"main  #2 !17 #11 #10  "*) echo "  OK -- the newest PR_MAX, no glyph, tool calls and injected text left out" ;;
  *) echo "  FAIL -- default list: $(printf '%s' "$pr_raw" | strip)"; exit 1 ;;
esac
case "$pr_raw" in
  *$'\e[38;2;159;168;218m\e]8;;'"$bb"$'/2\a'*) echo "  OK -- each links to its page, in PR_COLOR" ;;
  *) echo "  FAIL -- no indigo link to $bb/2"; exit 1 ;;
esac
# The branch's own leads in its review state's color, and a link to it in the transcript isn't said twice, whatever
# case it was written in.
own="{\"number\":11,\"url\":\"${bb/acme/ACME}/11\",\"review_state\":\"approved\"}"
own_raw="$(pr_render "$WORK/pr.jsonl" "$own")"
case "$(printf '%s' "$own_raw" | strip)" in
  *"main  #11󰗠 #2 !17 #10  "*) echo "  OK -- the branch's own PR leads, once, approved with a check" ;;
  *) echo "  FAIL -- with the branch's PR: $(printf '%s' "$own_raw" | strip)"; exit 1 ;;
esac
case "$own_raw" in
  *$'\e[38;2;102;187;106m\e]8;;'"${bb/acme/ACME}"$'/11\a'*) echo "  OK -- approved draws green" ;;
  *) echo "  FAIL -- the approved PR isn't green"; exit 1 ;;
esac
case "$(pr_render "$WORK/pr.jsonl" "" LINKS=0)" in
  *$'\e]8;;'*) echo "  FAIL -- LINKS=0 still linked a PR"; exit 1 ;;
  *"#10"*) echo "  OK -- LINKS=0 keeps the numbers, unlinked" ;;
  *) echo "  FAIL -- LINKS=0 dropped the PRs"; exit 1 ;;
esac
for off in SHOW_PR=0 PR_MAX=0; do
  case "$(pr_render "$WORK/pr.jsonl" "$own" "$off" | strip)" in
    *"#1"*) echo "  FAIL -- $off still shows PRs"; exit 1 ;;
    *main*) echo "  OK -- $off hides them" ;;
    *) echo "  FAIL -- $off lost the branch"; exit 1 ;;
  esac
done
# JSON escapes control characters, so raw ones mean a damaged file. Inside a link a BEL ends the OSC 8 early, and an
# ESC with the letter after it is a command to the terminal (ESC c resets it). Brackets never match, so CSI and OSC
# can't get in at all.
printf '{"parentUuid":"p","isSidechain":false,"type":"user","message":{"role":"user","content":"%s %s"},"uuid":"u"}\n' \
  $'https://github.com/acme/etl\a/pull/5150' $'https://github.com/acme/etl\e7/pull/5151' > "$WORK/pr-hostile.jsonl"
case "$(pr_render "$WORK/pr-hostile.jsonl" "")" in
  *515[01]*) echo "  FAIL -- a PR link carrying a raw control character reached the terminal"; exit 1 ;;
  *main*) echo "  OK -- a link with a control character in it is no link" ;;
  *) echo "  FAIL -- a raw control character in the transcript lost the branch"; exit 1 ;;
esac
if [ "${bw:-auto}" = "auto" ]; then
  w=$(( $(cd "$WORK/fitrepo" && COLUMNS=110 bash "$ROOT/statusline.sh" \
    <<< "${fit_payload/\"session_id\"/\"transcript_path\":\"$WORK/pr.jsonl\",\"session_id\"}" | cells) - 1 ))
  if [ "$w" -gt $((110 - margin)) ]; then
    echo "  FAIL -- $w cells with PRs at COLUMNS=110 runs into the footer's margin"; exit 1
  else
    echo "  OK -- the bars give the PRs their room ($w cells at COLUMNS=110)"
  fi
fi

echo ""
echo "== pull request states =="
# Whether a PR merged is a network question, so a render reads the cache and forks a child to ask, never waiting on
# it. The fakes answer 2 merged (approved first), 10 open with an approval, 11 declined, and fail on 6. The newest five
# get asked (one spare for the branch's own), all but !17, a GitLab MR nothing asks about.
st_log="$WORK/st-lookups"; : > "$st_log"
printf '2 MERGED 1\n10 OPEN 1\n11 DECLINED\n' > "$WORK/st-states"
st_render() {  # <home> <transcript> [VAR=value...] -> the raw line
  local h=$1 t=$2 p; shift 2
  p="$(cd "$WORK/repo" && payload "" "st")"
  p="${p/\"session_id\"/\"transcript_path\":\"$t\",\"session_id\"}"
  (cd "$WORK/repo" && env HOME="$h" FAKE_PR_LOG="$st_log" FAKE_PR_STATES="$WORK/st-states" "$@" \
    bash "$ROOT/statusline.sh" <<< "$p")
}
asked() { wc -l < "$st_log" | tr -d ' '; }
settle() {  # <cache> <copy from before> -> waits for the child's rewrite, 15s at most, then for it to exit
  local i
  for i in $(seq 1 150); do
    if [ -f "$1" ] && ! cmp -s "$1" "$2"; then sleep 0.3; return 0; fi
    sleep 0.1
  done
  return 1
}
age() {  # <cache> -> every entry checked long ago, and the last lookup too
  perl -i -pe 's/^([^\t]*\t[^\t]*\t)\d+/${1}1/' "$1"; touch -t 202001010000 "$1.lock"
}
st_home="$WORK/sthome"; mkdir -p "$st_home/.claude"; st_cache="$st_home/.claude/statusline-prs.tsv"
st_raw="$(st_render "$st_home" "$WORK/pr.jsonl" FAKE_PR_SLEEP=1)"
if [ -f "$st_cache" ] || [ "$(asked)" -ge 4 ]; then
  echo "  FAIL -- the render waited for its lookups ($(asked) asked)"; exit 1
fi
case "$(printf '%s' "$st_raw" | strip)" in
  *"main  #2 !17 #11 #10  "*) echo "  OK -- the render returns while its lookups run, the list as it was" ;;
  *) echo "  FAIL -- with lookups pending: $(printf '%s' "$st_raw" | strip)"; exit 1 ;;
esac
settle "$st_cache" /dev/null || { echo "  FAIL -- the lookups never wrote the cache"; exit 1; }
case "$(tr '\n' ' ' < "$st_log")" in
  "bkt pr view 2 --workspace=acme --repo=etl --json --jq .pull_request.state + "*" 11 "*" 10 "*" 6 "*)
    [ "$(asked)" -eq 4 ] && echo "  OK -- one bkt call each, newest first, never a shell" \
      || { echo "  FAIL -- $(asked) lookups for 4 PRs"; exit 1; } ;;
  *) echo "  FAIL -- lookups: $(cat "$st_log")"; exit 1 ;;
esac
case "$(awk -F'\t' '{ sub(/.*\//, "", $1); print $1 "=" $2 }' "$st_cache" | sort -n | tr '\n' ' ')" in
  "2=merged 6=? 10=approved 11=closed ")
    echo "  OK -- declined is closed, open with an approval is approved, a failed lookup is unknown" ;;
  *) echo "  FAIL -- cached states: $(cat "$st_cache")"; exit 1 ;;
esac
st_raw="$(st_render "$st_home" "$WORK/pr.jsonl")"
case "$st_raw" in
  *$'\e[38;5;240m\e[9m\e]8;;'"$bb"$'/2\a'*$'\e[38;5;240m\e[9m\e]8;;'"$bb"$'/11\a'*)
    echo "  OK -- merged and closed strike through in grey" ;;
  *) echo "  FAIL -- #2 and #11 aren't struck: $(printf '%s' "$st_raw" | cat -v)"; exit 1 ;;
esac
case "$st_raw" in
  *$'\e[38;2;159;168;218m\e]8;;'"$bb"$'/10\a'*) echo "  OK -- an open one keeps PR_COLOR" ;;
  *) echo "  FAIL -- #10 lost its color"; exit 1 ;;
esac
case "$(printf '%s' "$st_raw" | strip)" in
  *"main  #2 !17 #11 #10󰗠  "*) echo "  OK -- an approved Bitbucket PR gets a check, a merged one doesn't" ;;
  *) echo "  FAIL -- Bitbucket approvals: $(printf '%s' "$st_raw" | strip)"; exit 1 ;;
esac
case "$(st_render "$st_home" "$WORK/pr.jsonl" COLOR_MODE=monochrome)" in
  *$'\e[9m\e]8;;'"$bb"$'/2\a'*) echo "  OK -- monochrome still strikes" ;;
  *) echo "  FAIL -- monochrome lost the strike"; exit 1 ;;
esac
sleep 0.5
[ "$(asked)" -eq 4 ] && echo "  OK -- inside PR_STATE_TTL nothing is asked again" \
  || { echo "  FAIL -- $(asked) lookups after renders inside the TTL"; exit 1; }
perl -i -pe 's/^([^\t]*\t[^\t]*\t)\d+/${1}1/' "$st_cache"
st_render "$st_home" "$WORK/pr.jsonl" > /dev/null; sleep 0.5
[ "$(asked)" -eq 4 ] && echo "  OK -- one fork per 30s, whatever is stale" \
  || { echo "  FAIL -- a second lookup inside 30s"; exit 1; }
age "$st_cache"; cp "$st_cache" "$WORK/st-before"
st_render "$st_home" "$WORK/pr.jsonl" > /dev/null
settle "$st_cache" "$WORK/st-before" || { echo "  FAIL -- an expired entry was never asked again"; exit 1; }
case "$(tail -n +5 "$st_log" | cut -d' ' -f4 | tr '\n' ' ')" in
  "11 10 6 ") echo "  OK -- past the TTL all but the merged one are asked again" ;;
  *) echo "  FAIL -- re-asked: $(tail -n +5 "$st_log")"; exit 1 ;;
esac
mg_home="$WORK/mghome"; mkdir -p "$mg_home/.claude"
for n in 2 11 10 6; do printf '%s/%s\tmerged\t1\n' "$bb" "$n"; done > "$mg_home/.claude/statusline-prs.tsv"
st_render "$mg_home" "$WORK/pr.jsonl" > /dev/null; sleep 0.3
[ -e "$mg_home/.claude/statusline-prs.tsv.lock" ] && { echo "  FAIL -- merged PRs forked a lookup"; exit 1; }
echo "  OK -- merged is final, however long ago it was checked"
age "$st_cache"; n=$(asked)
case "$(st_render "$st_home" "$WORK/pr.jsonl" PR_STATE_TTL=0)" in
  *$'\e[9m\e]8;;'"$bb"$'/2\a'*) sleep 0.5
    [ "$(asked)" -eq "$n" ] && echo "  OK -- PR_STATE_TTL=0 asks nothing and shows what's kept" \
      || { echo "  FAIL -- PR_STATE_TTL=0 still asked"; exit 1; } ;;
  *) echo "  FAIL -- PR_STATE_TTL=0 dropped what's kept"; exit 1 ;;
esac

# Several windows render at once and each may fork. The lock lets one ask, and the rest leave without a lookup.
cc_home="$WORK/cchome"; mkdir -p "$cc_home/.claude"; : > "$st_log"
for i in 1 2 3 4 5 6; do st_render "$cc_home" "$WORK/pr.jsonl" FAKE_PR_SLEEP=1 > /dev/null & done; wait
settle "$cc_home/.claude/statusline-prs.tsv" /dev/null || { echo "  FAIL -- six renders wrote nothing"; exit 1; }
sleep 0.5
if [ "$(asked)" -ne 4 ]; then
  echo "  FAIL -- six renders at once asked $(asked) times for 4 PRs"; exit 1
elif awk -F'\t' 'NF < 3 || NF > 4 { bad = 1 } END { exit !bad }' "$cc_home/.claude/statusline-prs.tsv" \
     || [ -e "$cc_home/.claude/statusline-prs.tsv.tmp" ]; then
  echo "  FAIL -- six renders at once left a damaged cache"; exit 1
else
  echo "  OK -- six renders at once ask each PR once, the cache whole"
fi

# A lookup that hangs is killed at its timeout, and the answer kept is unknown. The hang's length is this run's own, so
# the check can't see another run's sleep.
user '"see https://github.com/acme/app/pull/7"' > "$WORK/pr-one.jsonl"
hang_home="$WORK/hanghome"; mkdir -p "$hang_home/.claude"; hang="30.$$"
st_render "$hang_home" "$WORK/pr-one.jsonl" FAKE_PR_HANG="$hang" CLAUDE_STATUSLINE_PR_TIMEOUT=1 > /dev/null
settle "$hang_home/.claude/statusline-prs.tsv" /dev/null \
  || { echo "  FAIL -- a hung lookup was never given up on"; exit 1; }
if pgrep -f "^sleep $hang\$" > /dev/null; then
  echo "  FAIL -- a hung lookup outlived its timeout"; exit 1
else
  case "$(cat "$hang_home/.claude/statusline-prs.tsv")" in
    "https://github.com/acme/app/pull/7"$'\t?\t'*) echo "  OK -- a hung gh is killed at the timeout, kept as unknown" ;;
    *) echo "  FAIL -- after a hang: $(cat "$hang_home/.claude/statusline-prs.tsv")"; exit 1 ;;
  esac
fi

# Nowhere to write is no lookup at all, and a cache that's junk, or too big to be ours, reads as empty.
ro_home="$WORK/rohome"; mkdir -p "$ro_home/.claude"; chmod 555 "$ro_home/.claude"; n=$(asked)
ro_out="$(st_render "$ro_home" "$WORK/pr.jsonl" 2> "$WORK/ro-err")"; sleep 0.5; chmod 755 "$ro_home/.claude"
[ -s "$WORK/ro-err" ] && { echo "  FAIL -- an unwritable ~/.claude printed: $(cat "$WORK/ro-err")"; exit 1; }
case "$(printf '%s' "$ro_out" | strip)" in
  *"main  #2 !17 #11 #10  "*)
    [ "$(asked)" -eq "$n" ] && echo "  OK -- an unwritable ~/.claude asks nothing and says nothing" \
      || { echo "  FAIL -- an unwritable ~/.claude still asked"; exit 1; } ;;
  *) echo "  FAIL -- an unwritable ~/.claude: $(printf '%s' "$ro_out" | strip)"; exit 1 ;;
esac
junk_home="$WORK/junkhome"; mkdir -p "$junk_home/.claude"
printf 'junk\n\001\002\t\n%s/11\tmerged\tsoon\n%s/2\tmerged\t1\n' "$bb" "$bb" > "$junk_home/.claude/statusline-prs.tsv"
case "$(st_render "$junk_home" "$WORK/pr.jsonl" PR_STATE_TTL=0 2>&1)" in
  *$'\e[9m\e]8;;'"$bb"$'/11\a'*) echo "  FAIL -- an entry with no time still counted"; exit 1 ;;
  *$'\e[9m\e]8;;'"$bb"$'/2\a'*) echo "  OK -- junk lines in the cache are skipped, good ones kept" ;;
  *) echo "  FAIL -- junk in the cache lost the good entry"; exit 1 ;;
esac
perl -e 'print "x" x 300000, "\n"' >> "$junk_home/.claude/statusline-prs.tsv"
case "$(st_render "$junk_home" "$WORK/pr.jsonl" PR_STATE_TTL=0)" in
  *$'\e[9m'*) echo "  FAIL -- a cache past 256KB was read"; exit 1 ;;
  *main*) echo "  OK -- a cache past 256KB isn't read" ;;
  *) echo "  FAIL -- an oversized cache lost the line"; exit 1 ;;
esac

# An approval comes back on the same lookup. The branch's own PR is asked too, first, whether or not anyone said it,
# since GitHub calls one approval of two pending. A blank PR_APPROVED_ICON draws no check.
gh_app=https://github.com/acme/app/pull
user "\"see $gh_app/7 and $gh_app/8 and $gh_app/9\"" > "$WORK/pr-ok.jsonl"
printf '5 OPEN 1 OPS-5-own\n7 OPEN 2\n8 OPEN 0\n9 MERGED 1 fix/OPS-9\n' > "$WORK/ok-states"
ok_home="$WORK/okhome"; mkdir -p "$ok_home/.claude"; ok_cache="$ok_home/.claude/statusline-prs.tsv"; : > "$st_log"
ok_render() {  # [VAR=value...] -> the raw line, the branch's own PR pending review
  local p own="{\"number\":5,\"url\":\"$gh_app/5\",\"review_state\":\"pending\"}"
  p="$(cd "$WORK/repo" && payload "" "ok")"
  p="${p/\"session_id\"/\"transcript_path\":\"$WORK/pr-ok.jsonl\",\"session_id\"}"
  p="${p/\"session_id\"/\"pr\":$own,\"session_id\"}"
  (cd "$WORK/repo" && env HOME="$ok_home" FAKE_PR_LOG="$st_log" FAKE_PR_STATES="$WORK/ok-states" "$@" \
    bash "$ROOT/statusline.sh" <<< "$p")
}
ok_render > /dev/null
settle "$ok_cache" /dev/null || { echo "  FAIL -- the approval lookups never wrote the cache"; exit 1; }
case "$(tr '\n' ' ' < "$st_log")" in
  "gh pr view $gh_app/5 --json state,reviews,headRefName -q "*"/pull/9 "*"/pull/8 "*"/pull/7 "*)
    echo "  OK -- the branch's own PR is asked first, though nothing said it" ;;
  *) echo "  FAIL -- approval lookups: $(cat "$st_log")"; exit 1 ;;
esac
case "$(awk -F'\t' '{ sub(/.*\//, "", $1); print $1 "=" $2 }' "$ok_cache" | sort -n | tr '\n' ' ')" in
  "5=approved 7=approved 8=open 9=merged ") echo "  OK -- an approval is kept with the state, none on a merged one" ;;
  *) echo "  FAIL -- cached approvals: $(cat "$ok_cache")"; exit 1 ;;
esac
case "$(awk -F'\t' '{ sub(/.*\//, "", $1); print $1 "=" $4 }' "$ok_cache" | sort -n | tr '\n' ' ')" in
  "5=OPS-5-own 7= 8= 9=fix/OPS-9 ") echo "  OK -- each PR keeps the branch its lookup named" ;;
  *) echo "  FAIL -- cached branches: $(cat "$ok_cache")"; exit 1 ;;
esac
ok_raw="$(ok_render)"
case "$(printf '%s' "$ok_raw" | strip)" in
  *"main  #5󰗠 #9 #8 #7󰗠  "*) echo "  OK -- a check after each open PR with an approval, a pending own one too" ;;
  *) echo "  FAIL -- with approvals: $(printf '%s' "$ok_raw" | strip)"; exit 1 ;;
esac
case "$ok_raw" in
  *$'\e[38;2;102;187;106m󰗠'*) echo "  OK -- the check is the branch's green" ;;
  *) echo "  FAIL -- the check isn't green: $(printf '%s' "$ok_raw" | cat -v)"; exit 1 ;;
esac
case "$(ok_render PR_APPROVED_ICON= | strip)" in
  *"main  #5 #9 #8 #7  "*) echo "  OK -- a blank PR_APPROVED_ICON draws no check" ;;
  *) echo "  FAIL -- blank PR_APPROVED_ICON: $(ok_render PR_APPROVED_ICON= | strip)"; exit 1 ;;
esac

echo ""
echo "== tickets =="
# A folder named for a Jira key is the session's ticket, linked to the site of a Jira link said for its project, else
# acli's. Then the Jira and GitHub issues said in conversation, newest first. acli is logged in to acme, so a ticket on
# another site is never asked about. The fakes answer PROJ-7 in progress, PROJ-9 done, the GitHub one open.
tk_home="$WORK/tkhome"; mkdir -p "$tk_home/.claude" "$tk_home/.config/acli" "$WORK/PROJ-7"
tk_cache="$tk_home/.claude/statusline-prs.tsv"; : > "$st_log"
printf 'current_profile: c1:a1\nprofiles:\n    - site: acme.atlassian.net\n      cloud_id: c1\n' \
  > "$tk_home/.config/acli/jira_config.yaml"
printf 'PROJ-7 indeterminate\nPROJ-9 done\n3 OPEN\n' > "$WORK/tk-states"
jira=https://acme.atlassian.net/browse
{
  user "\"see https://github.com/acme/app/issues/3 and https://jira.other.org/browse/ZED-4\""
  user "[{\"tool_use_id\":\"t1\",\"type\":\"tool_result\",\"content\":\"$jira/PROJ-99 by someone else\"}]"
  asst "{\"type\":\"text\",\"text\":\"Filed $jira/PROJ-9\"}"
} > "$WORK/tk.jsonl"
tk_render() {  # <home> <dir> <transcript> [VAR=value...] -> the raw line
  local h=$1 dir=$2 t=$3 p; shift 3
  p="$(cd "$dir" && payload "" "tk")"
  p="${p/\"session_id\"/\"transcript_path\":\"$t\",\"session_id\"}"
  (cd "$dir" && env HOME="$h" FAKE_PR_LOG="$st_log" FAKE_PR_STATES="$WORK/tk-states" "$@" \
    bash "$ROOT/statusline.sh" <<< "$p")
}
tk_icon="$(cfg TICKET_ICON)"
tk_raw="$(tk_render "$tk_home" "$WORK/PROJ-7" "$WORK/tk.jsonl" TICKET_MAX=4)"
case "$(printf '%s' "$tk_raw" | strip)" in
  *"PROJ-7  $tk_icon PROJ-7 PROJ-9 ZED-4 #3  "*)
    echo "  OK -- the folder's key leads, then tickets said in conversation, newest first, tool output left out" ;;
  *) echo "  FAIL -- tickets: $(printf '%s' "$tk_raw" | strip)"; exit 1 ;;
esac
case "$tk_raw" in
  *$'\e[38;2;176;190;197m\e]8;;'"$jira"$'/PROJ-7\aPROJ-7'*)
    echo "  OK -- a key the folder shows is still said, linked to the site said for its project" ;;
  *) echo "  FAIL -- PROJ-7 isn't a blue grey link to acme: $(printf '%s' "$tk_raw" | cat -v)"; exit 1 ;;
esac
case "$(printf '%s' "$(tk_render "$tk_home" "$WORK/PROJ-7" "$WORK/tk.jsonl")" | strip)" in
  *"$tk_icon PROJ-7  "*) echo "  OK -- TICKET_MAX (1) keeps the folder's over a ticket only linked since" ;;
  *) echo "  FAIL -- the default TICKET_MAX didn't keep the folder's ticket alone"; exit 1 ;;
esac
settle "$tk_cache" /dev/null || { echo "  FAIL -- the ticket lookups never wrote the cache"; exit 1; }
tk_asked="acli jira workitem view PROJ-7 --json --fields status acli jira workitem view PROJ-9 --json --fields status"
case "$(sort < "$st_log" | tr '\n' ' ')" in
  "$tk_asked gh issue view https://github.com/acme/app/issues/3 --json state -q "*)
    echo "  OK -- acli asks about its own site, gh about the issue" ;;
  *) echo "  FAIL -- ticket lookups: $(cat "$st_log")"; exit 1 ;;
esac
case "$(awk -F'\t' '{ sub(/.*\//, "", $1); print $1 "=" $2 }' "$tk_cache" | sort | tr '\n' ' ')" in
  "3=open PROJ-7=open PROJ-9=closed ZED-4=? ") echo "  OK -- done is closed, another site is kept as unknown" ;;
  *) echo "  FAIL -- cached ticket states: $(cat "$tk_cache")"; exit 1 ;;
esac
case "$(tk_render "$tk_home" "$WORK/PROJ-7" "$WORK/tk.jsonl" TICKET_MAX=4)" in
  *$'\e[38;5;240m\e[9m\e]8;;'"$jira"$'/PROJ-9\a'*) echo "  OK -- a done ticket strikes through in grey" ;;
  *) echo "  FAIL -- PROJ-9 isn't struck"; exit 1 ;;
esac
# JIRA_URL wins, a branch's key counts as well as a folder's, and with no site to link to a bare key isn't shown.
case "$(tk_render "$tk_home" "$WORK/PROJ-7" "$WORK/tk.jsonl" JIRA_URL=https://jira.example.com/)" in
  *$'\e]8;;https://jira.example.com/browse/PROJ-7\a'*) echo "  OK -- JIRA_URL picks where a bare key links" ;;
  *) echo "  FAIL -- JIRA_URL ignored"; exit 1 ;;
esac
git init -q -b feature/OPS-12-dedupe "$WORK/tkrepo" 2>/dev/null
case "$(tk_render "$tk_home" "$WORK/tkrepo" /dev/null)" in
  *$'\e]8;;https://acme.atlassian.net/browse/OPS-12\aOPS-12'*)
    echo "  OK -- a key in the branch links to the site acli uses" ;;
  *) echo "  FAIL -- no ticket from the branch: $(tk_render "$tk_home" "$WORK/tkrepo" /dev/null | strip)"; exit 1 ;;
esac
bare_home="$WORK/barehome"; mkdir -p "$bare_home/.claude"
case "$(tk_render "$bare_home" "$WORK/tkrepo" /dev/null | strip)" in
  *OPS-12*"$tk_icon"*|*"$tk_icon"*) echo "  FAIL -- a key with no site to link to still showed"; exit 1 ;;
  *main*|*feature*) echo "  OK -- with no site to link to, a bare key isn't shown" ;;
  *) echo "  FAIL -- the line went missing with no Jira site"; exit 1 ;;
esac
mkdir -p "$WORK/UTF-8"
case "$(tk_render "$tk_home" "$WORK/UTF-8" /dev/null | strip)" in
  *"$tk_icon"*) echo "  FAIL -- a folder named UTF-8 read as a ticket"; exit 1 ;;
  *) echo "  OK -- version-like names aren't tickets" ;;
esac
for off in SHOW_TICKETS=0 TICKET_MAX=0; do
  case "$(tk_render "$tk_home" "$WORK/PROJ-7" "$WORK/tk.jsonl" "$off" | strip)" in
    *"$tk_icon"*) echo "  FAIL -- $off still shows tickets"; exit 1 ;;
    *"PROJ-7"*) echo "  OK -- $off hides them" ;;
    *) echo "  FAIL -- $off lost the folder"; exit 1 ;;
  esac
done
case "$(tk_render "$tk_home" "$WORK/PROJ-7" "$WORK/tk.jsonl" TICKET_ICON= | strip)" in
  *"PROJ-7  PROJ-7  "*) echo "  OK -- a blank TICKET_ICON leaves the key" ;;
  *) echo "  FAIL -- blank TICKET_ICON hid the keys"; exit 1 ;;
esac
# No acli on PATH and a Jira ticket is a plain link, never asked about.
mkdir -p "$WORK/bin-noacli"; ln -sf "$WORK/bin/gh" "$WORK/bin-noacli/gh"
na_home="$WORK/nahome"; mkdir -p "$na_home/.claude"; cp -R "$tk_home/.config" "$na_home/"; : > "$st_log"
case "$(tk_render "$na_home" "$WORK/PROJ-7" "$WORK/tk.jsonl" PATH="$WORK/bin-noacli:/usr/bin:/bin" | strip)" in
  *"$tk_icon PROJ-7  "*) sleep 0.5
    if /usr/bin/grep -q acli "$st_log"; then echo "  FAIL -- asked acli with none on PATH"; exit 1
    else echo "  OK -- with no acli, Jira tickets are plain links and nothing asks"; fi ;;
  *) echo "  FAIL -- with no acli the tickets went missing"; exit 1 ;;
esac

# The most relevant ticket wins, then the most recent: the branch being worked on, then the branches of the PRs,
# newest first, then the folder, then a link said in conversation. The PR branches come out of the cache.
git init -q -b PROJ-6-fix "$WORK/PROJ-5-work" 2>/dev/null
{
  user "\"merge $bb/20 and $bb/21\""
  asst "{\"type\":\"text\",\"text\":\"Filed $jira/PROJ-9\"}"
} > "$WORK/rel.jsonl"
rel_home="$WORK/relhome"; mkdir -p "$rel_home/.claude"; cp -R "$tk_home/.config" "$rel_home/"
printf '%s\t%s\t%s\t%s\n' "$bb/21" open 1 PROJ-8-newer "$bb/20" merged 1 bugfix/PROJ-4-older \
  > "$rel_home/.claude/statusline-prs.tsv"
rel_line() { tk_render "$rel_home" "$WORK/PROJ-5-work" "$WORK/rel.jsonl" PR_STATE_TTL=0 "$@" | strip; }
case "$(rel_line TICKET_MAX=9)" in
  *"$tk_icon PROJ-6 PROJ-8 PROJ-4 PROJ-5 PROJ-9  "*)
    echo "  OK -- the branch, then the PR branches newest first, then the folder, then a link said" ;;
  *) echo "  FAIL -- ticket relevance: $(rel_line TICKET_MAX=9)"; exit 1 ;;
esac
git -C "$WORK/PROJ-5-work" checkout -q -b main 2>/dev/null
case "$(rel_line)" in
  *"$tk_icon PROJ-8  "*) echo "  OK -- on main, the newest PR's branch beats the folder" ;;
  *) echo "  FAIL -- on main: $(rel_line)"; exit 1 ;;
esac

echo ""
echo "== cache =="
cache_icon="$(cfg CACHE_ICON)"
[ -n "$cache_icon" ] || cache_icon="󰈸"

# The flame is a cost warning, not a health light, so the ordinary warm session shows nothing. fit_payload expires
# halfway through a 1h TTL.
cache_at() {  # <seconds of TTL left, or "cold"> -> a rendered line
  local p
  if [ "$1" = "cold" ]; then
    p="${fit_payload/\"warm\":true/\"warm\":false}"
  else
    p="${fit_payload/\"expires_at\":$((CLAUDE_STATUSLINE_NOW + 1800))/\"expires_at\":$((CLAUDE_STATUSLINE_NOW + $1))}"
  fi
  bash "$ROOT/statusline.sh" <<< "$p"
}
case "$(cache_at 1800 | strip)" in
  *"$cache_icon"*) echo "  FAIL -- flame lit while the cache is comfortably warm"; exit 1 ;;
  *) echo "  OK -- nothing while the cache holds" ;;
esac
# Inside the last CACHE_WARN_AT (25%) of a 1h TTL: lit, but not yet the cold tier.
warn_raw="$(cache_at 300)"
case "$(printf '%s' "$warn_raw" | strip)" in
  *"$cache_icon"*) echo "  OK -- flame lights as the TTL runs out" ;;
  *) echo "  FAIL -- no flame inside the warning window"; exit 1 ;;
esac
case "$warn_raw" in
  *$'\033[1m'*) echo "  FAIL -- warning tier used the cold tier's bold"; exit 1 ;;
  *) echo "  OK -- warning tier is amber, not bold" ;;
esac
cold_raw="$(cache_at cold)"
case "$(printf '%s' "$cold_raw" | strip)" in
  *"$cache_icon"*) echo "  OK -- cold cache shows the flame" ;;
  *) echo "  FAIL -- no flame for a cold cache"; exit 1 ;;
esac
case "$cold_raw" in
  *$'\033[1m'*) echo "  OK -- cold tier is bold, so it survives monochrome" ;;
  *) echo "  FAIL -- cold tier was not bold"; exit 1 ;;
esac
case "$(bash "$ROOT/statusline.sh" < <(payload "" "nocache") | strip)" in
  *"$cache_icon"*) echo "  FAIL -- flame shows with no prompt_cache in the payload"; exit 1 ;;
  *) echo "  OK -- no flame before caching is observed" ;;
esac
# Both lit tiers, since a cold cache is exactly when someone asks what the thing means.
cache_url="$(cfg CACHE_URL)"
[ -n "$cache_url" ] || cache_url="https://platform.claude.com/docs/en/build-with-claude/prompt-caching"
for tier in warn cold; do
  eval "tier_raw=\$${tier}_raw"
  case "$tier_raw" in
    *$'\e]8;;'"$cache_url"$'\a'*) echo "  OK -- $tier flame links to the prompt-caching docs" ;;
    *) echo "  FAIL -- $tier flame carries no link"; exit 1 ;;
  esac
done
# The URL must not cost cells, and a blank CACHE_URL keeps the glyph without the link.
[ "$(printf '%s' "$cold_raw" | strip | LC_ALL=en_US.UTF-8 wc -m)" -lt 200 ] &&
  echo "  OK -- the linked flame still measures as one glyph"
nolink_home="$(mktemp -d)"; mkdir -p "$nolink_home/.claude"
echo 'CACHE_URL=' > "$nolink_home/.claude/statusline-config.local.txt"
# Match the cache URL, not any URL... the folder and branch links are on this line too.
nolink_raw="$(HOME="$nolink_home" cache_at cold)"
case "$nolink_raw" in
  *"$cache_url"*) echo "  FAIL -- blank CACHE_URL still linked the flame"; exit 1 ;;
  *) echo "  OK -- blank CACHE_URL drops the link" ;;
esac
case "$(printf '%s' "$nolink_raw" | strip)" in
  *"$cache_icon"*) echo "  OK -- and keeps the flame" ;;
  *) echo "  FAIL -- blank CACHE_URL lost the glyph too"; exit 1 ;;
esac
rm -rf "$nolink_home"
# The held mark is opt-in, and a local config patches the default, so the one key is the whole file.
held_home="$(mktemp -d)"; mkdir -p "$held_home/.claude"
echo 'CACHE_HELD_ICON=󰆼' > "$held_home/.claude/statusline-config.local.txt"
case "$(HOME="$held_home" bash "$ROOT/statusline.sh" <<< "$fit_payload" | strip)" in
  *"󰆼"*) echo "  OK -- CACHE_HELD_ICON marks a holding cache when asked for" ;;
  *) echo "  FAIL -- CACHE_HELD_ICON did not render"; exit 1 ;;
esac
rm -rf "$held_home"

echo ""
echo "== local config =="
# The local file patches the defaults in statusline.sh rather than replacing them, so one unrelated key must leave the
# rest of the line alone. Under the first-hit-wins ordering this blanked the branch, the meter and the bars in one go.
lay_home="$(mktemp -d)"; mkdir -p "$lay_home/.claude"
lay_config="$lay_home/.claude/statusline-config.local.txt"
echo 'PROFILE_NAME=TESTACCT' > "$lay_config"
branch_icon="$(cfg BRANCH_ICON)"; [ -n "$branch_icon" ] || branch_icon="󰘬"
lay="$(cd "$WORK/repo" && HOME="$lay_home" bash "$ROOT/statusline.sh" <<< "$fit_payload" | strip)"
case "$lay" in
  *"$branch_icon"*) echo "  OK -- a one-key local config keeps the rest of the default" ;;
  *) echo "  FAIL -- one-key local config wiped the branch: $lay"; exit 1 ;;
esac
case "$lay" in
  *TESTACCT*) echo "  OK -- and still wins on the key it does set" ;;
  *) echo "  FAIL -- local key ignored: $lay"; exit 1 ;;
esac
# Blank is a value, not a miss. Several keys are documented as "blank one to drop it", which only works if an empty
# assignment beats the default instead of falling through to it.
usage_icon="$(sed -n 's/^usage_icon="\${USAGE_ICON-\(.*\)}"$/\1/p' "$ROOT/statusline.sh")"
echo 'USAGE_ICON=' > "$lay_config"
blanked="$(cd "$WORK/repo" && HOME="$lay_home" bash "$ROOT/statusline.sh" <<< "$fit_payload" | strip)"
if [ -z "$usage_icon" ]; then
  echo "  skipped -- USAGE_ICON has no default to blank"
else
  case "$blanked" in
    *"$usage_icon"*) echo "  FAIL -- USAGE_ICON= left the default glyph in place: $blanked"; exit 1 ;;
    *) echo "  OK -- a blank in the local config blanks the key" ;;
  esac
fi
rm -rf "$lay_home"

echo ""
echo "== profile link =="
# A throwaway HOME has no ~/.claude.json, so the account reads as an API key and the link points at the Console.
# PROFILE_NAME is forced because the real label comes from whoever is signed in.
prof_home="$(mktemp -d)"; mkdir -p "$prof_home/.claude"
prof_config() { { echo "PROFILE_NAME=TESTACCT"; echo "$1"; } \
  > "$prof_home/.claude/statusline-config.local.txt"; }
prof_config ""
case "$(HOME="$prof_home" bash "$ROOT/statusline.sh" <<< "$fit_payload")" in
  *"https://console.anthropic.com/settings/usage"*)
    echo "  OK -- an API-key account links to the Console" ;;
  *) echo "  FAIL -- no Console usage link for an API-key account"; exit 1 ;;
esac
prof_config "PROFILE_URL=https://example.test/team"
case "$(HOME="$prof_home" bash "$ROOT/statusline.sh" <<< "$fit_payload")" in
  *"https://example.test/team"*) echo "  OK -- PROFILE_URL overrides it" ;;
  *) echo "  FAIL -- PROFILE_URL was ignored"; exit 1 ;;
esac
prof_config "LINKS=0"
case "$(HOME="$prof_home" bash "$ROOT/statusline.sh" <<< "$fit_payload")" in
  *"settings/usage"*) echo "  FAIL -- profile linked with LINKS=0"; exit 1 ;;
  *TESTACCT*) echo "  OK -- LINKS=0 leaves the label unlinked" ;;
  *) echo "  FAIL -- profile label missing entirely"; exit 1 ;;
esac
rm -rf "$prof_home"

echo ""
echo "== tier =="
# Ultra is the 20x Max under its own name, and Claude Code reports it as claude_max on default_claude_max_20x, so the
# tier string decides it. A claude_ultra type has to land on the same label and glyph, not the API-key fallback.
tier_home="$WORK/tier"; mkdir -p "$tier_home/.claude"
echo "PROFILE_STYLE=plan" > "$tier_home/.claude/statusline-config.local.txt"
tier_is() {  # <organizationType> <tier> <config key of the glyph> <label>
  local glyph out
  glyph="$(cfg "$3")"
  printf '{"oauthAccount":{"displayName":"A","emailAddress":"a@example.test","organizationType":"%s","organizationRateLimitTier":"%s"}}\n' \
    "$1" "$2" > "$tier_home/.claude.json"
  out="$(HOME="$tier_home" bash "$ROOT/statusline.sh" <<< "$fit_payload" | strip)"
  case "$out" in
    *"$glyph $4 "*) echo "  OK -- $1 on $2 reads $glyph $4" ;;
    *) echo "  FAIL -- $1 on $2 (wanted $glyph $4): $out"; exit 1 ;;
  esac
}
tier_is claude_max default_claude_max_20x PROFILE_ICON_ULTRA ULTRA
tier_is claude_ultra default_claude_ultra PROFILE_ICON_ULTRA ULTRA
tier_is claude_max default_claude_max_5x PROFILE_ICON_MAX MAX5
tier_is claude_pro default_claude_pro PROFILE_ICON_PRO PRO

echo ""
echo "== hostile input =="
# Typos in config, escapes in JSON, odd paths and other locales. Each of these once printed an error, hung, or drew
# the wrong thing, and Claude Code shows nothing at all for a status line that misbehaves.
host_home="$WORK/hostile"; mkdir -p "$host_home/.claude"
cp "$WORK/sub/.claude.json" "$host_home/"   # a subscription, or the usage bars this needs never draw
err="$(HOME="$host_home" BAR_WIDTH=09 LINK_ICON_TINT=08 BAR_TRACK_TINT=50% COLOR_MODE=singleColor SINGLE_COLOR=red \
  EFFORT_LIT_COLOR=blue bash "$ROOT/statusline.sh" <<< "$fit_payload" 2>&1 >/dev/null)"
[ -z "$err" ] && echo "  OK -- octal-looking numbers and named colors render without an error" \
  || { echo "  FAIL -- config typos printed: $err"; exit 1; }

agents='{"columns":120,"tasks":[{"id":"a1","name":"fixer","status":"running","description":"Fix the \"login\" bug","model":"claude-opus-5","effort":"max","tokenCount":50000,"contextWindowSize":200000}]}'
row="$(HOME="$host_home" SUBAGENT_BAR_WIDTH=09 EFFORT_LIT_COLOR=blue bash "$ROOT/statusline.sh" <<< "$agents" \
  | python3 -c 'import json,sys; print(json.loads(sys.stdin.readline())["content"])' 2>&1 | strip)"
case "$row" in
  *'Fix the "login" bug'*) echo "  OK -- agent rows stay JSON and unescape what they show" ;;
  *) echo "  FAIL -- agent row: $row"; exit 1 ;;
esac

# An edit with a relative path once spun the walk up for .git forever, and one outside every repo blanked the branch.
mkdir -p "$WORK/repo/src" "$WORK/elsewhere"; touch "$WORK/repo/src/a.js" "$WORK/elsewhere/plan.md"
edit_at() {  # <file_path> -> the line rendered from the plain repo with that as the last edit
  printf '{"name":"Edit","input":{"file_path":"%s"}}\n' "$1" > "$WORK/hostile.jsonl"
  (cd "$WORK/repo" && HOME="$host_home" perl -e 'alarm 5; exec @ARGV' bash "$ROOT/statusline.sh" \
    <<< "${fit_payload/\"session_id\"/\"transcript_path\":\"$WORK/hostile.jsonl\",\"session_id\"}") | strip
}
case "$(edit_at src/a.js)" in
  *main*) echo "  OK -- a relative path in the transcript falls back to the cwd" ;;
  *) echo "  FAIL -- relative edit path hung or lost the branch"; exit 1 ;;
esac
case "$(edit_at "$WORK/elsewhere/plan.md")" in
  *main*) echo "  OK -- an edit outside every repo keeps the cwd's branch" ;;
  *) echo "  FAIL -- an edit outside every repo blanked the branch"; exit 1 ;;
esac

# Ultracode is only in the transcript. A marker with no time keeps last-marker-wins, and the edit rides the same scan,
# so it has to survive alongside.
ultra_at() {  # <attachment type>... -> the line rendered with an edit and then those markers in the transcript
  local a
  printf '{"name":"Edit","input":{"file_path":"%s"}}\n' "$WORK/repo/src/a.js" > "$WORK/ultra.jsonl"
  for a in "$@"; do printf '{"type":"attachment","attachment":{"type":"%s"}}\n' "$a" >> "$WORK/ultra.jsonl"; done
  (cd "$WORK/elsewhere" && HOME="$host_home" ULTRACODE_ICON=ULTRA bash "$ROOT/statusline.sh" \
    <<< "${fit_payload/\"session_id\"/\"transcript_path\":\"$WORK/ultra.jsonl\",\"session_id\"}") | strip
}
case "$(ultra_at ultra_effort_enter)" in
  *main*ULTRA*) echo "  OK -- ultracode shows from the transcript, beside the edit's branch" ;;
  *) echo "  FAIL -- ultracode on: $(ultra_at ultra_effort_enter)"; exit 1 ;;
esac
case "$(ultra_at ultra_effort_enter ultra_effort_exit)" in
  *ULTRA*) echo "  FAIL -- ultracode still showing after its exit marker"; exit 1 ;;
  *) echo "  OK -- ultracode goes dark at its exit marker" ;;
esac

# A timed enter only counts if the claude drawing the line wrote it, since every restart drops ultracode and a
# compaction can keep the exit from ever being written. The stand-in is a shell whose argv[0] is claude, just started,
# with the line running beneath it the way Claude Code runs it.
ultra_live() {  # <seconds before now the enter was written> [stand-in's extra args...] -> the line rendered under it
  local ts
  ts=$(perl -MPOSIX -e 'print strftime("%Y-%m-%dT%H:%M:%S.000Z", gmtime($ARGV[0] - $ARGV[1]))' \
    "$CLAUDE_STATUSLINE_NOW" "$1"); shift
  printf '{"name":"Edit","input":{"file_path":"%s"}}\n' "$WORK/repo/src/a.js" > "$WORK/ultra-live.jsonl"
  printf '{"parentUuid":"p","isSidechain":false,"attachment":{"type":"ultra_effort_enter","reminderType":"sparse"},%s\n' \
    "\"type\":\"attachment\",\"uuid\":\"u\",\"timestamp\":\"$ts\",\"sessionId\":\"s\"}" >> "$WORK/ultra-live.jsonl"
  printf '%s' "${fit_payload/\"session_id\"/\"transcript_path\":\"$WORK/ultra-live.jsonl\",\"session_id\"}" \
    > "$WORK/ultra-live.json"
  (cd "$WORK/elsewhere" && export HOME="$host_home" ULTRACODE_ICON=ULTRA \
    && exec -a claude bash -c 'bash "$0" < "$1"; :' "$ROOT/statusline.sh" "$WORK/ultra-live.json" "$@") | strip
}
case "$(ultra_live 0)" in
  *main*ULTRA*) echo "  OK -- an enter this claude wrote shows" ;;
  *) echo "  FAIL -- fresh enter under claude: $(ultra_live 0)"; exit 1 ;;
esac
case "$(ultra_live 3600)" in
  *ULTRA*) echo "  FAIL -- an enter from before this claude started still shows"; exit 1 ;;
  *main*) echo "  OK -- an enter from before this claude started stays dark" ;;
  *) echo "  FAIL -- stale enter lost the branch: $(ultra_live 3600)"; exit 1 ;;
esac
case "$(ultra_live 3600 --settings '{"ultracode":true}')" in
  *main*ULTRA*) echo "  OK -- unless this claude was launched into ultracode" ;;
  *) echo "  FAIL -- stale enter under a claude launched into ultracode went dark"; exit 1 ;;
esac

# %p is the locale's word, empty in de_DE, which once turned every morning reset into pm.
morning=$(perl -MPOSIX -e 'my @t = localtime($ARGV[0]); print mktime(0, 50, 7, $t[3], $t[4], $t[5])' "$CLAUDE_STATUSLINE_NOW")
de="$(HOME="$host_home" LC_ALL=de_DE.UTF-8 CLAUDE_STATUSLINE_NOW=$((morning - 3600)) bash "$ROOT/statusline.sh" \
  < <(perl -pe "s/\"resets_at\":[0-9]+/\"resets_at\":$morning/g" <<< "$fit_payload") | strip)"
case "$de" in
  *7:50am*) echo "  OK -- a morning reset reads am under de_DE" ;;
  *) echo "  FAIL -- morning reset under de_DE: $de"; exit 1 ;;
esac
