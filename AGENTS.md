# MyMacRack agent guide

MyMacRack is a native macOS menu bar app for processing stereo system output with AU, VST3 and CLAP effects. Keep listening uninterrupted, preserve plug-in settings and make routine controls easy to reach from the panel. The current output path uses Core Audio taps without a driver.

## Resume in a fresh chat

1. Read the user's latest request and applicable instructions. Check the [README](README.md) for user behavior, setup and a panel screenshot. Check [CHANGELOG.md](CHANGELOG.md) for release history.
2. Run the relevant checks below from the repository root. Inspect local edits before switching branches. Compare the branch with its remote after fetching. Preserve work you did not create.
3. When resuming tracked work, find the relevant issue and pull request (PR) on [GitHub](https://github.com/VladislavDegtyarenko/MyMacRack). Read the full descriptions, comments, linked decisions, review threads and latest checks. Inspect the diff against the PR base. Use the GitHub connector, web UI or GitHub CLI (`gh`).
4. Match the acceptance criteria to current code and tests. Identify the last verified step and the next unfinished one. If “continue” is ambiguous, ask which task to resume. Issue numbers do not set priority.

```sh
git status -sb
git remote -v
git fetch origin
git branch -vv
git log -5 --oneline --decorate
gh pr status
gh pr list --state open
gh issue list --state open --limit 100
gh release view
```

Use [Issues](https://github.com/VladislavDegtyarenko/MyMacRack/issues) for scope and backlog, [PRs](https://github.com/VladislavDegtyarenko/MyMacRack/pulls) for implementation and review, and [Releases](https://github.com/VladislavDegtyarenko/MyMacRack/releases) for published builds. Check **About MyMacRack** for the running version, build and revision. Local files, merged code and the installed app can differ. If GitHub is unavailable, state which facts remain unverified.

## Find the change

Resolve unlinked Swift, C and C++ paths under `Sources/`. Resolve `Helper/` paths and links from the repository root.

| Area | Start here |
| --- | --- |
| App lifecycle and panel | `MyMacRack.swift`, `PanelWindow.swift`, `PanelView.swift`, `Preferences.swift`, `Theme.swift` |
| Effect selection and editing | `PluginCatalog.swift`, `PluginPicker.swift`, `EffectList.swift`, `EffectRow.swift`, `RowDrag.swift` |
| Chain state and persistence | `Rack.swift`, `Workspace.swift`, `Snapshot.swift` |
| Capture, device changes and playback | `EngineControl.swift`, `Audio/AudioSession.swift`, `Audio/DeviceEvents.swift`, `Audio/OutputActivity.swift`, `Audio/CaptureAccess.swift`, `AudioNotice.swift`, `Audio/SystemTap.swift`, `Audio/Route.swift`, `Audio/Playback.swift` |
| Audio transfer and helper lifecycle | `ChainHost.swift`, `Audio/Bridge.h`, `Audio/Bridge.cpp`, `Audio/Transport.hpp`, `Audio/Transport.cpp`, `Helper/main.mm` |
| Plug-in processing and editors | `Helper/Chain.hpp`, `Helper/Mix.hpp`, `Helper/AudioUnit.mm`, `Helper/Vst.mm`, `Helper/Clap.mm`, `Helper/EditorWindow.mm`, `Helper/ParameterEditor.mm` |
| Output volume and meters | `Audio/SoftwareVolume.swift`, `Audio/VolumeKeys.swift`, `Audio/VolumePosition.swift`, `Audio/MeterReading.swift`, `Meter.swift` |
| Updates | `Updates.swift`, [Info.plist](Info.plist), [sparkle.sh](sparkle.sh), [release workflow](.github/workflows/release.yml) |

### Preserve these behaviors

- Core Audio captures system audio. Shared memory carries blocks to and from one separate process, `MyMacRackChain`, for the full chain. Keep blocking work, allocations and UI calls out of real-time audio callbacks. Check both processes when changing the shared data format.
- Measure peak and root mean square (RMS) levels before output volume. A disconnected fixed output stays muted until it returns or the user selects another output. Stopping processing can remove software attenuation and raise playback volume.
- Keep one shared Global chain. Device chains and loaded presets are independent copies when explicitly copied or loaded. Preserve order, bypass, Dry/Wet and plug-in state across saves, restarts and recovery.
- Respect **Mute & Ask** and **Auto Bypass** on load failure. Attempt one automatic restart after a helper crash.
- Preserve the historical bundle identifier `local.tonebar` and migration from Tonebar. Quit gracefully before backing up or restoring `~/Library/Application Support/MyMacRack/Workspace-v1.plist`. Never use the live workspace as a test fixture.

The [build script](build.sh) compiles the app and helper. It uses CLAP and VST3 headers from `Vendor/` and compiled icons from `Resources/`. Edit icon originals in `Assets/` and follow the [README](README.md#develop-and-test) to regenerate them.

## Work from an issue

Search open and closed issues before creating one. Keep project discussions on GitHub in English. Use a short action title and the following sections as applicable.

- **Goal** describes the user problem, desired behavior and scope boundaries.
- **Reproduction** lists prerequisites, exact steps, actual and expected results for bugs.
- **Acceptance criteria** uses one check box per observable result. Identify required devices, plug-ins or permissions.
- **Evidence and links** connects prior decisions, related issues and examples. For research, list questions and the expected findings, risks and recommendation. Keep research separate from implementation.

Start new work from current `main` unless the task depends on another branch. Reuse an existing task branch when resuming. Use `feature/`, `bugfix/` or `chore/` with a short lowercase hyphenated name. Check existing behavior before adding code. Ask before adding a production dependency. Keep the diff focused and review it for unrelated edits.

## Verify the change

Use Apple Silicon, macOS 14.2 or later and current Xcode Command Line Tools. The first build downloads and verifies Sparkle. See [build instructions](README.md#build-and-launch) for launch steps.

**Protect live audio.** Check the running app path first. Both `./build.sh` and `bash Tests/plugins.sh` replace `build/MyMacRack.app`. If this is the user's installed copy, build in an isolated project folder. Obtain approval before interrupting playback or replacing the live app.

| Change | Checks from the repository root |
| --- | --- |
| Documentation | Verify paths, links, commands and rendered Markdown |
| Code | Run `./test.sh` and `./build.sh`. The test suite alone does not compile the full app |
| Plug-ins and editors | Run `bash Tests/plugins.sh` and `bash Tests/parameters.sh` in a logged-in session with Pro-Q 4 AU, Pro-C 3 CLAP and ValhallaSupermassive VST3 |
| Session, recovery or performance | Build first, then select `bash Tests/daily.sh`, `bash Tests/recovery.sh` or `bash Tests/performance.sh` |
| Panel or windows | Check light, black and system themes, pinned and unpinned states, and reopening on the current macOS Space |
| Audio routing | Start at low volume. Check playback continuity, device changes and relevant failure paths. Distinguish simulated checks from real hardware tests |

## Describe the PR and hand off

Use a short title that states the outcome. Include enough detail for a reviewer to reproduce the result without the chat.

```md
## Why
Describe the problem and link the issue. Use Closes #123 for a complete fix or Refs #123 for partial work.

## Changes
Explain the visible result, affected components, key decision and trade-offs.

## Verification
List commands and results, manual steps, environment and skipped checks with reasons.
Attach before and after screenshots for visible changes when available.

## Risk and follow-up
Describe effects on audio, saved state and compatibility. Link remaining work and name the next concrete check.
```

Before publishing, replace the example number and prompts. Check the final diff and rendered description. Update existing docs when behavior changes. Update this guide when entry points, safety rules or workflows change. Keep temporary status out of this file.

When pausing, record the branch, commit, uncommitted changes, issue and PR links, verified results, blockers and next action in the authorized GitHub update or the handoff reply. Do not publish, push or merge beyond the user's request. **Merge only after explicit approval for that specific PR.**

## Release only on request

Follow [the manual release procedure](CHANGELOG.md#как-выпустить-версию). Check the latest published version and build first. The workflow changes metadata in the build. Reconcile `Info.plist` and `CHANGELOG.md` on `main` separately. Verify the public ZIP, signed Sparkle feed and upgrade from a previous build.

Local update controls require both `SPARKLE_PUBLIC_KEY` and `SPARKLE_FEED_URL`. Keep private keys and tokens out of logs, issues, bundles and Git. Sparkle verifies updates. Apple Developer ID signing and notarization are separate release steps tracked in [#31](https://github.com/VladislavDegtyarenko/MyMacRack/issues/31).
