# Tokenvakt

[![Tests and macOS build](https://github.com/uxsmedjan/tokenvakt/actions/workflows/test.yml/badge.svg)](https://github.com/uxsmedjan/tokenvakt/actions/workflows/test.yml)
[![License](https://img.shields.io/badge/license-MIT-328468)](LICENSE)

See how many tokens **Claude Code, Codex, OpenCode and Antigravity** use on
your Mac. Tokenvakt reads local history and estimates API costs in Swedish
kronor. It works offline without an account or API keys.

![English overview with daily usage, tool rankings and token types, using synthetic data](docs/overview.png)

*Example data throughout. [See the same month in Swedish and light mode.](docs/overview-sv.png)*

## Install from source

You need macOS 14 or newer, a current Xcode installation, and Homebrew Python
3.14 or newer with Zstandard support. The app looks for `python3` in
`/opt/homebrew/bin` and `/usr/local/bin`. It uses only the Python standard
library.

1. Install Python if you need it.

   ```sh
   brew install python
   ```

2. Clone and build the app.

   ```sh
   git clone https://github.com/uxsmedjan/tokenvakt.git
   cd tokenvakt
   ./macos/build.sh
   ```

3. Move `build/Tokenvakt.app` to your Applications folder and open it.
4. Click the stacked layers in the menu bar. Choose **Open overview** for
   the full dashboard.

The build script signs the app ad hoc for your Mac. This repository distributes
source code. It does not provide a notarized installer. To update, quit the
app, run `git pull --ff-only` and `./macos/build.sh`, then replace your copy.

## Read the numbers

<img src="docs/menu.png" alt="Menu bar summary for one example day" width="325" align="right">

- Choose today, a week, a month or all recorded history in the menu bar.
- Click a tool to see its models. Select **SEK** to rank them by estimated
  cost. A high token count can cost less when most requests reuse cached input.
- Use the calendar to select exact dates. Click a token type to compare
  tools, or export the selection as CSV.
- Use the gear menu to change the bar color, refresh interval, menu bar
  count or login preference.

Tokenvakt refreshes at launch, after wake and every five minutes by default.
Closing the dashboard keeps it running. Use **Quit Tokenvakt** in the gear
menu to stop it. macOS selects English or Swedish based on your language
preferences. The app follows light and dark appearance.

<br clear="right">

## What stays on your Mac

Tokenvakt reads files under your home directory. It groups local profiles
by tool. It cannot see cloud-only usage or calls made on other machines.

| Tool | Local history |
| --- | --- |
| Claude Code | `~/.claude/projects/` |
| Codex | `~/.codex/sessions/` and `~/.codex/archived_sessions/` |
| OpenCode | `~/.local/share/opencode/opencode.db` |
| Antigravity | `conversations/*.db` under `~/.gemini/antigravity-cli/`, `~/.gemini/antigravity/` or `~/.gemini/antigravity-ide/` |

The collector opens databases read-only and caches normalized usage in
memory until you quit. It sends aggregates to the interface through a local
pipe. The app has no server, accounts or telemetry. Keep exports private.
See [security and privacy](SECURITY.md) for reporting guidelines.

## How cost estimates work

The dashboard uses a fixed API price snapshot from 12 December 2026 and the
ECB exchange rate from 11 December 2026. **Settings** lets you change the
SEK/USD rate and the assumed duration for Claude cache writes. Subscription
fees, discounts, VAT and separate tool charges can change your actual bill.

The total counts input, cache reads, cache writes, output and reasoning.
Reasoning counts separately when the logs identify it. The app avoids
counting replayed Codex history twice where the records establish a match.
When no price is available, the app still counts the tokens and lists the
gap under **Unpriced usage**. Unknown prices have an empty CSV cost field.

Dates use Stockholm time. Antigravity's local metadata format is unofficial.
Its usage appears on the conversation's start date. Log formats and model
prices change. See [sources and notices](THIRD_PARTY_NOTICES.md).

## Development

Run the tests from the repository root with Python 3.14 or newer.

```sh
python3 -B -m unittest discover -s tests -v
```

The tests use temporary files with synthetic history. GitHub Actions runs
the tests on Python 3.14 and 3.15 and verifies the macOS build. Please keep
real conversation logs, screenshots with account details and private usage
data out of issues and pull requests.

## License

[MIT](LICENSE) © 2026 uxsmedjan.

Tokenvakt is an independent open-source project. OpenAI, Anthropic, Google
and the OpenCode project do not sponsor or endorse it. All third-party
trademarks belong to their respective owners.
