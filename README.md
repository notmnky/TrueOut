# TrueOut

A menu bar app for macOS 15+ that corrects your headphones' frequency response system-wide, using measured profiles of 8,850 headphones and IEMs.

- **No driver, no kernel extension.** It uses Apple's Core Audio process-tap API. Quit the app and audio goes straight back to normal.
- **Follows your output.** Pick a profile once per device. TrueOut re-applies it whenever that device becomes the output, and does nothing on outputs without a profile.
- **Light.** The DSP is about 150 lines of C with no allocation or locks on the audio thread. The engine is fully torn down whenever there's nothing to correct, and the profile database is loaded only while you're browsing it.

## Build

You need the Xcode command-line tools (`xcode-select --install`) and macOS 15 or later on Apple Silicon.

```bash
./build.sh            # → build/TrueOut.app
./build.sh run        # build and launch
./build.sh install    # build, copy to /Applications, launch (needed for "Launch at login")
```

On first use macOS asks for permission to record system audio. TrueOut needs it to route audio through the filter, and keeps the engine off (audio plays normally) until you allow it. To change it later, open **System Settings → Privacy & Security → Screen & System Audio Recording → System Audio Recording Only**. (The app has a shortcut to that pane.)

To verify a build end to end, follow [`docs/VERIFY.md`](docs/VERIFY.md). `bash scripts/verify.sh log` streams the engine log.

The build is ad-hoc signed, so macOS may ask for permission again after each rebuild.

## How it works

```
all apps' audio ─▶ global process tap (muted when tapped, excludes TrueOut)
                ─▶ private aggregate device  [tap + your current output, one clock]
                ─▶ IOProc → preamp → up to 16 biquads → soft clip → output
```

| File | Role |
|---|---|
| `Sources/DSP/TODSP.c` | Real-time core: biquad cascade, crossfaded A/B bypass, soft clipper, any channel layout |
| `Sources/App/AudioEngine.swift` | Tap, aggregate device and render callback lifecycle |
| `Sources/App/CoreAudioHelpers.swift` | Device queries and change listeners |
| `Sources/App/AppState.swift` | Device→profile bindings and auto-switching |
| `Sources/App/EQ.swift` | RBJ cookbook coefficients and the curve shown in the graph |
| `Sources/App/Panels.swift`, `ResponseGraph.swift`, `Theme.swift` | Interface |
| `scripts/build_profiles.py` | Rebuilds `Resources/profiles.json` from an AutoEq checkout |

## Updating the profile database

```bash
git clone --depth 1 --filter=blob:none --sparse https://github.com/jaakkopasanen/AutoEq.git /tmp/AutoEq
git -C /tmp/AutoEq sparse-checkout set --no-cone '/results/**/*ParametricEQ.txt'
python3 scripts/build_profiles.py /tmp/AutoEq/results Resources/profiles.json
```

## Known limits (v0.1)

- **Headphones and IEMs only.** Speaker and monitor profiles (Spinorama data, non-commercial licence) and room measurement with a mic come next.
- **The tap is global.** An app that plays to a *different* device from the system output is also routed to the current output while correction is on.
- **Apps with their own audio handling** (DAWs, some VoIP tools) may not like being tapped. Turn TrueOut off while you use them.
- **AirPods and other DSP-heavy wireless headphones** are corrected only approximately, because their sound changes with mode (ANC, transparency, Adaptive EQ).

## Credits

Measurements and EQ fits come from [AutoEq](https://github.com/jaakkopasanen/AutoEq) by Jaakko Pasanen (MIT). The original measurements are by oratory1990, crinacle, Rtings, Innerfidelity and other reviewers. The licence is bundled as `Resources/AutoEq-LICENSE.txt`.
