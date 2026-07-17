# Sebastian

A voice assistant that lives in your Mac's menu bar and notch — like HeyClicky, but powered by your existing **Claude Pro/Max** login (no API key). It listens on a push-to-talk hotkey, sees your screen, answers questions, controls your apps, guides you with on-screen annotations, dictates into any field, and can run autonomous multi-step tasks.

## Features

- **Voice commands & Q&A** — hold `Control+Option`, speak, release. Claude plans and answers.
- **Sees your screen** — captures the screen in-process to answer "what's on my screen", "summarize this", etc.
- **Controls your Mac** — open/close apps, open URLs, web/site search (YouTube, Amazon, Spotify…), Spotify transport, keyboard shortcuts, timers.
- **Points & annotates** — draws pulsing cursors, arrows, boxes, circles, and labels to guide you.
- **Clicks & types for you** — real mouse clicks and keystrokes via CGEvent.
- **Dictation** — hold `Control+Option+Shift`, speak, and it types your words into the focused field (no AI).
- **Agent mode** — say `"agent <task>"` to run an autonomous screenshot → decide → act loop. Press the hotkey again to abort.
- **Notch UI** — a Dynamic-Island-style overlay that hugs the physical notch with live waveforms while listening and speaking.

## How it works

Speech is transcribed **on-device** (Apple Speech). The transcript (plus a screenshot when relevant) is sent to the `claude` CLI in headless mode (`claude -p`), which reuses whatever Claude login is configured on the machine. Claude returns a structured JSON plan of actions, which the app executes.

## Requirements

- Apple Silicon Mac, macOS 14+
- [Claude Code](https://claude.com/claude-code) installed and logged in (`claude` on your PATH)

## Build & run

```bash
./build_app.sh      # builds Sebastian.app
open Sebastian.app
```

## Permissions

Grant these in System Settings → Privacy & Security (prompted on first use):

- **Microphone** & **Speech Recognition** — to hear you
- **Screen Recording** — to see your screen
- **Accessibility** — to click, type, and control apps

## Hotkeys

| Gesture | Mode |
|---|---|
| Hold `Control+Option` | Voice command / question |
| Hold `Control+Option+Shift` | Dictation (types what you say) |
| Say `agent <task>` | Autonomous agent |
| Press hotkey during an agent run | Abort |

Logs are written to `~/Library/Logs/Sebastian.log`.
