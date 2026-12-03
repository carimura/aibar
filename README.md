# AIBar

AIBar is a small macOS menu bar app that shows how much of your OpenAI Codex, Anthropic Claude, and Google Gemini subscription allowances you have left. Each provider’s logo sits beside its remaining percentage. When a provider reports multiple standard usage windows, the menu bar shows the lowest remaining percentage.

Click the item to see the individual usage bars, including Claude’s weekly Fable allowance when available. Each provider has one reset time in your local time zone, with the weekly reset preferred. AIBar refreshes every five minutes, when the Mac wakes, and when you click **Refresh**.

## Build and run

You need macOS 14 or later and the Xcode Command Line Tools. Install the tools with `xcode-select --install` if needed. From the source directory, run:

```sh
./build.sh
open build/AIBar.app
```

The script creates an ad-hoc signed app for your Mac. To keep it, move `build/AIBar.app` into your Applications folder.

## Connect your subscriptions

Install and sign in to the CLI for each subscription you want to track. Open `codex` and sign in with ChatGPT. Open `claude` and sign in with your Claude subscription. Open `agy` and sign in with your Google account. Then click **Refresh** in AIBar. Each provider works independently. [Codex CLI](https://github.com/openai/codex) · [Claude Code](https://code.claude.com/docs/en/overview) · [Antigravity CLI](https://antigravity.google/docs/cli/reference)

AIBar looks in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, and the app’s `PATH`. A dash means the CLI could not supply a reading. If a reading is missing, check that the CLI is signed in and up to date. The readers were verified with Codex CLI 0.170.0, Claude Code 2.1.327, and Antigravity CLI 1.5.22.

## How usage is read

AIBar asks `codex app-server` for `account/rateLimits/read`. For Claude it sends a `get_usage` control request over the CLI’s JSON stream. For Google Gemini it runs `agy usage --json` and reads the Gemini model group’s quota buckets. A refresh sends no model prompts. The CLIs handle sign-in and contact their services. AIBar keeps readings in memory and only displays windows that the provider reports.

## License and credits

AIBar’s source is available under the [MIT License](LICENSE). The Codex request sequence and rate-window conversions, Claude quota mapping, and three bundled provider icons were adapted or copied from [CodexBar v0.70.0](https://github.com/steipete/CodexBar/tree/fcaffd75ace3790cca3b768ae3fd3293281692ce). The app includes the [upstream MIT notice](Resources/CodexBar-LICENSE). OpenAI, Claude, and Google Gemini names and logos belong to their respective owners.
