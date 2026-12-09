# claude-dipstick

![a session begins, then context fills, cyan to red](images/context.gif)

A status line for [Claude Code](https://claude.com/claude-code). Shows context, model, session usage, week usage,
budget/cost (if applicable) and more. No dependencies.

![what each part of the line is](images/callout.png)

## Install prompt

Paste this into Claude Code and it does the rest:

```
Install the status line from https://github.com/heathdutton/claude-dipstick: put statusline.sh at
~/.claude/statusline.sh, point statusLine (refreshInterval 60) at it in ~/.claude/settings.json, then
run `claude plugin install dipstick --marketplace heathdutton/claude-dipstick` for the agent rows.
```

## Install

It's one file with nothing to build, so grab it:

```bash
curl -fsSL https://raw.githubusercontent.com/heathdutton/claude-dipstick/main/statusline.sh -o ~/.claude/statusline.sh
```

Then add this to `~/.claude/settings.json`:

```json
"statusLine": { "type": "command", "command": "bash \"$HOME/.claude/statusline.sh\"", "refreshInterval": 60 }
```

`refreshInterval` keeps the reset clocks and pace markers moving while a session idles.

The agent panel's rows come from a small mod that runs the same script. At the Claude Code prompt:

```
/plugin install dipstick --marketplace heathdutton/claude-dipstick
```

Or from a shell, `claude plugin install dipstick --marketplace heathdutton/claude-dipstick`. It needs the script above,
and without it the rows stay Claude Code's own. Still have a `subagentStatusLine` from an older install? Delete it once
the mod is in, since Claude Code is retiring that setting.

### Or clone it, if you want `git pull` to update it

```bash
git clone https://github.com/heathdutton/claude-dipstick ~/git/claude-dipstick
bash ~/git/claude-dipstick/tools/install.sh
```

That symlinks `~/.claude/statusline.sh` at the checkout, points `statusLine` at it, and installs the mod from the
checkout (dropping an old `subagentStatusLine`). A pull shows up on the next render, and in the agent rows at the next
session, with no re-install. `bash tools/install.sh --check` says what's wired.

### Fonts and color

Wants a truecolor terminal and a [Nerd Font](https://github.com/ryanoasis/nerd-fonts) for the bar caps, the model shapes
and the tier glyphs:

```bash
brew install --cask font-hack-nerd-font
```

Then point the terminal at Hack Nerd Font Mono. Any Nerd Font works, that one is what it's measured against. In iTerm2,
turn the non-ASCII font off or it substitutes its own glyphs for half of them.

Got neither? `MODEL_STYLE=icon`, `BAR_CAPS=half` and `BAR_STYLE=blocks` fall back to letters and plain blocks. bash 3.2
is enough, which is what macOS ships.

## The meters

Context, then the 5-hour window (<img src="images/icons/bar-session.png" width="22" alt="">), then the week (<img src="images/icons/bar-week.png" width="22" alt="">), then a budget bar
(<img src="images/icons/bar-budget.png" width="22" alt="">) if you set one. Each glyph rides in its bar's first cell rather than beside it, so it costs no
width. Each bar carries its number inside, right-aligned. No percent sign... a number in a meter already is one.

![the five-hour window filling, its pace marker moving with the clock](images/session.gif)

The <img src="images/icons/pace.png" width="20" alt=""> mark on the two time bars is the clock. Fill behind it means
you're under pace, ahead of it means over. Context has no clock, so it gets no marker.

Bars size themselves to the terminal.

![the same session at 90, 110, 130 columns, then full width](images/width.gif)

## The flame

<img src="images/icons/cache.png" width="22" alt=""> beside the meter says what your next turn is about to cost.

Your conversation so far is a cached prefix. While it holds, resending it runs about a tenth of input price.

- **Nothing.** The cache holds. The ordinary state.
- **Amber** through the last quarter of the TTL, brightening as it closes. Send now and you still read from cache.
- **Red, bold.** Cold. The next turn rewrites the whole prefix at the cache-write premium.

Only an idle session reaches amber, since an active one keeps refreshing, so it turns up while there's still time to
act. Nothing shows till the first response reports cache tokens.

The glyph links to [Anthropic's prompt-caching docs](https://platform.claude.com/docs/en/build-with-claude/prompt-caching).
`CACHE_WARN_AT` moves the amber window (25), `CACHE_HELD_ICON` marks the holding state too, and `CACHE_URL=` drops
the link.

## Model and effort

The two most obscure marks on the line. Both ride inside the context meter rather than beside it, so neither costs any
width.

### The shape is the model

![each model named as it renders: Mythos, Fable, Opus, Sonnet, Haiku](images/models.gif)

It sits in the meter's first cell, sides descending as capability does:

| <img src="images/icons/model-mythos.png" width="26" alt=""> | <img src="images/icons/model-fable.png" width="26" alt=""> | <img src="images/icons/model-opus.png" width="26" alt=""> | <img src="images/icons/model-sonnet.png" width="26" alt=""> | <img src="images/icons/model-haiku.png" width="26" alt=""> |
|---|---|---|---|---|
| Mythos | Fable | Opus | Sonnet | Haiku |
| circle | hexagon | square | triangle | dot |

Geometry on purpose... a square says nothing about which vendor. It takes the bar's own coloring, knocked out on the
fill, so it reads at both ends.

### The chevrons are the effort

![each level named as it renders, one chevron through five, then ultracode at xhigh](images/effort.gif)

Haiku sends no effort level, so it gets no chevrons.

### The fan-out is ultracode

<img src="images/icons/ultracode.png" width="26" alt=""> after the chevrons, one node branching to three, means
ultracode is on and the model's been told to run a workflow for anything substantive. It's a switch, not a sixth
level, so it sits beside whatever level you're at.

Claude Code leaves it out of the status line payload, so it's read off the transcript. Flip it in `/effort` and it
shows with your next prompt, which is when it takes effect anyway. Claude Code only writes that state down, never reads
it back, so a resumed session starts with ultracode off even when its transcript still says on. The mark only trusts
what the running claude wrote, unless that claude was launched into ultracode (`--settings '{"ultracode":true}'`).
`SHOW_ULTRACODE=0` drops it, `ULTRACODE_ICON` and `ULTRACODE_COLOR` restyle it.

## Subagents

![the coordinator's line, then a row per running agent](images/agents.gif)

Claude Code draws a panel under the prompt while agents run, and the mod hands it these rows. Each one is the same
shape as the line above it. Model, effort run, and that agent's own context meter. Haiku sends no effort level, so its
row has no chevrons. Only the terminal gets them. The desktop app and VS Code keep their own rows, since they'd draw
the Nerd Font shapes as boxes.

## Account, and what it costs

![Ultra, Pro, Team, Enterprise, Free, then an API key](images/tiers.gif)

The same session on six accounts, the tier glyph changing ahead of the name.

| <img src="images/icons/tier-max.png" width="26" alt=""> | <img src="images/icons/tier-pro.png" width="26" alt=""> | <img src="images/icons/tier-team.png" width="26" alt=""> | <img src="images/icons/tier-enterprise.png" width="26" alt=""> | <img src="images/icons/tier-free.png" width="26" alt=""> | <img src="images/icons/tier-none.png" width="26" alt=""> |
|---|---|---|---|---|---|
| Ultra, Max | Pro | Team | Enterprise | Free | API key |

A glyph for the tier, text for the name, both linking to the usage page of whoever gets billed. An API key reports no
windows at all, so the bars go and the cost turns up in their place.

Cost shows where somebody is accounting for it. An API key, a metered spend limit, or a team seat. Hidden on a personal
Ultra, Max or Pro, where the number is noise. `SHOW_COST=always` overrides.

Set `WEEKLY_BUDGET_USD` and a fourth bar appears, fed by a local tally in `~/.claude/statusline-spend.tsv`. This Mac
only, and only sessions that rendered... a gauge, not an invoice.

## Where you are

![clean, then edits in flight, then a worktree with its ticket and PR, then a task folder and its PRs, one merged and one approved](images/git.gif)

Folder, then the branch (<img src="images/icons/branch.png" width="22" alt="">) or worktree (<img src="images/icons/worktree.png" width="22" alt="">) and its PRs, then clean (<img src="images/icons/clean.png" width="22" alt="">) or
how many files are dirty (<img src="images/icons/dirty.png" width="22" alt="">). A cloud (<img src="images/icons/unpushed.png" width="22" alt="">) ahead of either means the remote hasn't
got your commit yet. Everything but those three marks is an OSC 8 link.

The PRs are the session's, a `#123` each (`!123` for a GitLab merge request). The branch's own leads in its review
state's color, then the others you or Claude linked to in conversation, newest first, so a Bitbucket PR opened through
its CLI shows too. `PR_MAX` (4) caps them, `PR_COLOR` restyles them, `SHOW_PR=0` drops them.

A merged or closed one is struck through in grey. An open one with an approval gets a check (<img src="images/icons/approved.png" width="22" alt="">) after its
number. The branch's own gets it too, while GitHub still calls it pending. `PR_APPROVED_ICON` swaps the check, blank
drops it. `gh` (GitHub) or `bkt` (Bitbucket Cloud) gets asked in the background, never while a render waits, and the
answers are kept in `~/.claude/statusline-prs.tsv`. An open PR is asked again after `PR_STATE_TTL` seconds (300), a
merged one never, and `PR_STATE_TTL=0` asks nothing.

Left of the PRs sits the session's ticket (<img src="images/icons/ticket.png" width="22" alt="">), a linked key, `#123` for a GitHub issue. The most
relevant wins, then the most recent. A Jira key starting the branch you're on comes first, then one starting a PR's
branch, newest PR first, then the folder claude started in. A Jira or GitHub issue linked in conversation only counts
after those, since Claude links neighbouring tickets too. `TICKET_MAX` (1) shows more in that order, `TICKET_COLOR`
restyles them, `SHOW_TICKETS=0` drops them.

A bare key links to `JIRA_URL` when set, else the site of a Jira link said for its project, else the site
[acli](https://developer.atlassian.com/cloud/acli/) is logged in to. With none of those it isn't shown. A done ticket
is struck through in grey. acli gets asked about its own site's tickets and `gh` about GitHub issues, in the background
with the PRs. No acli, or a ticket on another site, and it's a plain link.

Root, worktree-ness and branch come off the filesystem. `git status` for the dirty count is the only subprocess a
render waits on, about 12ms of a 59ms render.

## Config

Defaults are a table at the top of `statusline.sh`, one line per key:

```
show_cost="${SHOW_COST-billed}"
```

Per machine, put the keys you want in `~/.claude/statusline-config.local.txt`. It's a patch: an unmentioned key falls
through, and a blank counts as a setting (`USAGE_ICON=` really does give that bar its cell back).

## Check the wiring

```bash
bash tools/selftest.sh    # what's linked, a sample render, the width fit, the locale guard
bash tools/preview.sh     # play the animations above; --gif regenerates them, --help for the rest
```

Both run against a throwaway `HOME` and a made-up account.
