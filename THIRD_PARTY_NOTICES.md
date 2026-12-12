# Third-party notices

## Product names and trademarks

This project is independent. OpenAI, Anthropic, Google and the OpenCode
project do not sponsor or endorse it. Claude Code, Codex, OpenCode and
Antigravity identify the tools whose local logs the app reads. Product names
and trademarks belong to their respective owners. The MIT license for this
project grants no rights to third-party marks.

## Graphics and system frameworks

The app draws its own owl mark for both icons in `macos/Icon.swift`. The user
interface requests standard symbols from macOS at runtime. The repository
does not include vendor logos, Apple symbol files or a copy of the SF Symbols
library. The screenshots show the system interface with synthetic usage.

## Runtime

The app uses the system's AppKit, SwiftUI, Swift Charts and Service Management
frameworks and a locally installed Python interpreter. The project does not
redistribute those frameworks or Python.

## Data references

The collector uses a static table of token rates for estimates. The providers
publish their own prices and terms. The display also uses a reference exchange
rate from the European Central Bank.

- [Anthropic model pricing](https://platform.claude.com/docs/en/about-claude/pricing)
- [OpenAI model pricing](https://developers.openai.com/api/docs/pricing/)
- [Gemini API pricing](https://ai.google.dev/gemini-api/docs/pricing)
- [OpenCode model pricing](https://opencode.ai/docs/console/models)
- [ECB euro foreign exchange reference rates, 11 December 2026](https://www.ecb.europa.eu/stats/exchange/eurofxref/shared/pdf/2026/12/20261211.pdf)

The app interprets Antigravity's local metadata using an unofficial format.
[Agent Walker's Antigravity notes](https://github.com/miiiiiiich/agent-walker/blob/main/docs/agy.md)
document the field numbers and cross-check for output tokens.
