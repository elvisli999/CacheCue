# Contributing

Thanks for looking. Issues and pull requests are both welcome.

## Good places to start

- **Translations.** The app and its guide are in 20 languages and none has been reviewed by a native speaker. The interface strings are in `app/Sources/CacheCueCore/Localization.swift`, one table per language; the guide's lessons are in `Guide.swift` and `GuideTexts+*.swift`. Corrections to one language are a complete contribution.
- **Reports from accounts unlike the author's.** Team, Enterprise, Ultra, API key, a gateway with a spend limit, Bedrock, Vertex: say what the popover shows and what you expected.
- **Prices.** `app/Sources/CacheCueCore/Pricing.swift` holds the one price table. If a model is missing or wrong, a pull request with a link to the pricing page is enough.

## Building and testing

Needs Xcode's command line tools, on macOS 13 or later.

```bash
cd app
swift test
./build-app.sh --install     # builds, signs ad hoc, copies to ~/Applications and starts it
```

The plugin has its own checks, which need Claude Code installed:

```bash
claude plugin validate plugin
claude plugin test plugin
```

To look at a change to the popover without opening the menu, `CacheCue --render <folder> [--dark] [--lang <code>]` writes it as a PNG.

## What a change has to keep

- **No credentials and no transcripts.** CacheCue works only from what Claude Code hands to a status line command or a plugin.
- **Nothing drawn inside Claude Code.**
- **No new network requests**, and nothing done in a session the person did not choose.
- `CacheCueCore` has no UI code and no package dependencies (it uses Foundation and the system's own zlib); rules and prices live there, in one place, with tests.
- Every string goes in `Localization.swift`, in all 20 languages. A machine translation is fine as a start: say so in the pull request.
- The snapshot files are a contract between the app and the plugin: fields are added, never changed.
