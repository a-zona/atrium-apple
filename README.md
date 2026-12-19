# Atrium

Atrium — "central hall" of a home. Evokes the heart of your own house.

A private, local-first AI assistant for iOS and iPadOS. Atrium runs open-source
GGUF models entirely on your device through llama.cpp: you browse and download
models from HuggingFace, chat with them, dictate with on-device speech
recognition, and keep every conversation on your own hardware. No accounts, no
analytics, no cloud round-trips.

## Screenshots

![Chat list](docs/screenshots/chat-list.png)

## Features

- **Local-first privacy.** Chats, models, and voice audio never leave the
  device. No accounts, no analytics, no tracking — the only network traffic is
  when you browse or download models from HuggingFace. An in-app privacy
  statement spells this out.
- **Chat with local GGUF models.** Multi-chat conversations with streaming
  replies, per-chat personas (system prompt with built-in presets), tags, and
  cross-chat search.
- **Curated 17-model catalog.** Fifteen language models (SmolLM2, Qwen3,
  Llama 3.x, Gemma 3, Ministral, Dolphin — including abliterated variants) and
  two multilingual Whisper speech-to-text models, each pinned to a revision
  with a SHA-256 checksum.
- **Model search & download from HuggingFace.** Search any GGUF repo, browse a
  repo's quantizations smallest-first, and download with resume — every option
  graded against your device's memory as *great*, *usable*, or
  *not recommended* before you commit to it. Bring-your-own GGUF files work
  too.
- **Model parameters.** Per-model temperature, top-k, top-p, seed, max tokens,
  and context length, with safe reload handling when a parameter changes.
- **On-device dictation.** Voice input via on-device speech recognition —
  Apple's native recognizer by default, with Whisper selectable and as the
  automatic fallback; audio never leaves the device.
- **Reply stats.** Every assistant reply shows its generation time, token
  throughput (tok/s), and token count.
- **Slash commands.** `/help`, `/status`, `/clear`, `/retry`, `/copy`, and
  `/compact` — the last summarizes older messages into a compact context so
  long chats keep their headroom.
- **Model-state UX.** A live status chip in the chat bar shows the resolved
  model's load state (resident / loading / failed / not loaded), the model
  picker has an "In memory" section, and one tap ejects the resident model.
- **Chat export.** Export any conversation as Markdown or JSON and share it
  anywhere — your data is yours.
- **In-app feedback.** Bug and feature reports are composed in-app and handed
  off as pre-filled GitHub issues; you can attach screenshots, which are
  copied to your clipboard on submit for pasting into the issue. The app
  holds no GitHub credentials.
- **Device & app info.** App version, llama.cpp runtime version, and a live
  RAM/CPU badge at a glance.

## For Developers

### Requirements

- macOS with **Xcode 26 or newer** (project targets Xcode 26, Swift 6,
  iOS/iPadOS 26+).
- **XcodeGen** (`brew install xcodegen`).

### Setup

```sh
git clone https://github.com/a-zona/atrium-apple.git
cd atrium-apple
xcodegen generate
open Atrium.xcodeproj
```

`Atrium.xcodeproj` is **generated and gitignored** — never commit it; edit
`project.yml` and regenerate instead. There are no Swift package dependencies:
the `llama.xcframework` (llama.cpp) and `whisper.xcframework` (whisper.cpp)
binaries are vendored under `Vendors/` and embedded by the app target. Build
and run on any iOS 26+ simulator or device.

### Tests

```sh
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' \
  SWIFT_COMPILATION_MODE=wholemodule
```

`SWIFT_COMPILATION_MODE=wholemodule` is a required command-line override on
Xcode 27.2 (an incremental batch-build compiler defect drops a secondary
file's protocol conformance); never change it in project settings.

Some tests exercise a real model end-to-end. They are env-gated and **skip
automatically** unless you point them at local `.gguf` files:

- `ATRIUM_TEST_MODEL` — path to a language-model `.gguf`.
- `ATRIUM_TEST_MODEL_2` — path to a second language-model `.gguf`.

The gated tests read the variables from the **test process's** environment,
which is not your shell's. Passing them to an `xcodebuild test` command line —
or setting them with `xcrun simctl spawn <device> launchctl setenv` — does not
reach the simulator's test host (verified 2026-12-19), and the gated tests
skip silently. Set them in the Xcode scheme instead: **Product → Scheme → Edit
Scheme → Test → Arguments → Environment Variables**. Then confirm the gated
tests **run** (not skip) before trusting a green suite.

### Design docs & issues

Design specs and implementation plans live in [`docs/superpowers/`](docs/superpowers/).
File bugs and feature requests through the templates in
[`.github/ISSUE_TEMPLATE/`](.github/ISSUE_TEMPLATE/).

### Contributing

Fork the repo, create a branch, and open a pull request against `main`. Keep
the test suite green with the command above.
