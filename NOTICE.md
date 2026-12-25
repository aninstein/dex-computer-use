# Source and attribution

Dex Computer Use 0.4.0 combines the [original Dex code](docs/licenses/Dex-MIT) with the native interface and artwork from [OpenSkydive 4d1279b](https://github.com/aninstein/openskydive/tree/4d1279b2e212671d53382844f66b70b5c1dc4940). This combined version is distributed under [GPL version 3](LICENSE). The earlier Dex release remains available under its original terms.

On 2026-12-25 Dex integrated the OpenSkydive configuration window, menu, task history, microphone and speech output, shortcut, permission checks, canopy assets, floating controls, animations, edge glow, screen ink and cursor. The Swift controllers and build scripts were adapted to the Dex application bundle, Keychain, host queue, walkthrough events and optional online page recognition. OpenSkydive's local inference and model installers are excluded. The logo source is in [canopy.mjs](brand/canopy.mjs). On macOS, regenerate the icons and motion frames from the repository root with `scripts/build-icons.sh resources "$(mktemp -d)"`.

- OpenSkydive continues [DSH Spacedive](https://github.com/aninstein/dsh-spacedive). Its [original notice](docs/licenses/Spacedive-LICENSE) is retained.
- [Freefall](https://github.com/walidboulanouar/freefall) provided the Apple speech authorization and on-device request code in OnDeviceSpeech.swift and the secure field check in ElementContext.swift. See [Freefall MIT](docs/licenses/Freefall-MIT).
- The native screen border effect adapts [EdgeGlow](https://github.com/xieren58/EdgeGlow). See [EdgeGlow MIT](docs/licenses/EdgeGlow-LICENSE).

On 2026-12-25, Dex adapted OpenSkydive StreamingVoice.swift and TurnAudio.swift from the revision above for continuous teaching, a shared microphone track and timed transcription.

On 2026-12-25, Dex adapted the plugin manifests, DSH registration, stdio protocol handling and host installation checks from the same OpenSkydive revision for a downloadable Dex runtime. Binary distributions include the notices for Node.js, Playwright Core, Python, PyInstaller and supporting libraries under licenses/. The matching Dex source and build scripts are in the corresponding Git tag.
