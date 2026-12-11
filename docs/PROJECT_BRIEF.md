# macOS Dictation App

A menu-bar tool that turns speech into editable text and places it into the application the user is already working in.

**Role:** Sole developer · **Period:** 2026 · **Status:** Personal tool, signed DMG · **Team:** solo

## The problem

Desktop dictation often breaks the writing flow it is meant to improve. A user may have to open a separate transcription tool, wait for a complete result, copy it, return to the original application and repair mistakes caused by lost focus or unsupported text fields. The cost is repeated context switching and uncertainty about whether the text landed in the right place. I built this as an independent personal project for people who write across many native and web applications and want speech to behave like a dependable input method, not a separate workflow.

## What I built

- Owned the product end-to-end: interaction design, native application code, model integration, testing, packaging and local distribution.
- Captured push-to-talk audio from a global shortcut and streamed it to a realtime transcription model while showing partial text in a floating bubble.
- Preserved the utterance during connection setup and retry, with an on-device transcription fallback when the realtime path could not complete.
- Routed final transcripts through deterministic voice commands, optional rewriting, selected-text editing, form filling and plain insertion.
- Inserted text through direct Accessibility writes where supported, then used a pasteboard strategy with restoration and verification for less cooperative targets.
- Added an editable review state, dictation history, personal vocabulary, per-application preferences and hands-free capture.
- Built approval-gated application control and a browser adapter for tasks that need semantic page controls rather than screen coordinates alone.
- Packaged the native application for drag-install distribution and stored user-supplied access data in the system keychain.

## Architecture

```mermaid
flowchart LR
    A[Global shortcut] --> B[Audio capture]
    B --> C[Session coordinator]
    C --> D[Realtime speech service]
    C --> E[On-device fallback]
    D --> F[Transcript and partials]
    E --> F
    F --> G[Intent and rewrite routing]
    G --> H[Insertion service]
    H --> I[Focused application]
    F --> J[Floating review bubble]
    J --> H
```

The shortcut captures the focused text element before asynchronous work begins, then starts audio capture and the transcription session. The session coordinator owns buffering, connection reuse, retry, completion and local fallback so those failure modes do not leak into the UI. Partial transcripts update the bubble; the final transcript passes through command and rewrite routing only when the utterance requires it. The insertion boundary is separate because transcription success and delivery success are different concerns. It applies the safest strategy available for the captured target and returns an explicit inserted, copied or failed result. The browser adapter remains outside the core dictation path and is used only when richer page semantics are required.

## The hardest problem

Reliable text insertion was harder than transcription because macOS applications expose inconsistent editing behaviour. The naive implementation is to place the transcript on the pasteboard and simulate Paste, but the active field may change while the model is responding, secure input can suppress synthetic events, some controls expose a writable Accessibility value while others do not, and an unchecked paste can overwrite the user's clipboard without proving that anything happened. Rich text and web editors make the same action behave differently across targets.

I captured the preferred Accessibility element at dictation start and built a strategy planner around target capability and secure-input state. The first path reads the current value and selected range, replaces the correct UTF-16 range, writes the new value, restores the caret and verifies the value by reading it back. If direct writing is unavailable, the fallback snapshots every pasteboard item, writes a transient transcript, posts Paste, waits for the target to update, verifies the result when the value is readable, and restores the original pasteboard. Under secure input, the system avoids synthetic paste and leaves a clear copy-only result instead of claiming success. I verified the decision matrix, service boundary, clipboard restoration and range behaviour with focused tests; the full current suite also exercises captured-target insertion and completion routing.

## Scale and outcomes

This is a personal tool, not a production service, and no canonical usage or performance metrics were supplied. The repository contains 68 Swift source files and 40 Swift test files, organised as two executable targets and one test target. The native package currently passes 282 tests, and the browser adapter passes 17 tests. Automated coverage includes audio buffering, reconnect and fallback behaviour, insertion planning, pasteboard restoration, intent routing, Accessibility action policy and browser DOM operations. The application is packaged as a signed drag-install DMG; wider distribution would still require production signing and notarisation.

## Stack

| Layer | Technology | Why this choice |
| --- | --- | --- |
| Language | Swift 6 | Native concurrency and direct framework access |
| Interface | SwiftUI and AppKit | Fast settings UI with precise window and text control |
| Global input | Carbon hotkeys and event taps | Covers normal chords and modifier-only shortcuts |
| Audio | AVFoundation | Low-level microphone capture and format conversion |
| Streaming | URLSession WebSocket | Built-in asynchronous transport without another runtime |
| Text insertion | Accessibility API and pasteboard | Semantic writes first, broad compatibility second |
| Local fallback | Speech framework | Keeps basic dictation available after network failure |
| Provider access | Keychain services | Keeps provider access material out of preferences |
| Build and test | Swift Package Manager and XCTest | Reproducible native builds with focused unit seams |

## What I would do differently

- Split the large Accessibility bridge into smaller insertion, observation and action-execution components; its shared platform knowledge is useful, but its change surface is too broad.
- Add automated application-level fixtures for native, web and rich-text editors. Unit tests cover policy and transformations, but cannot reproduce every third-party Accessibility tree or focus race.
- Replace local ad-hoc signing with a hardened, notarised release pipeline before distributing the application beyond personal use.
