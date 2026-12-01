# TrueOut v0.1.1 — end-to-end verification

Run everything from the project folder:

```bash
cd TrueOut
```

Keep a second Terminal tab open on the engine log for the whole session. Every check below
says which log line to expect.

```bash
bash scripts/verify.sh log
```

Make the test signals once:

```bash
bash scripts/verify.sh tones
```

`sine1k` is a steady 1 kHz tone, which exposes clicks. `pink` is pink noise, which makes the tonal
change easy to hear. `bass` is 60 Hz, which makes a bass-shelf profile obvious.

---

## 0. Build, and find the icon

```bash
bash build.sh run
```

If it fails to compile, paste the first error back to me. To get v0.1 back:
`cp .backup-v0.1/*.swift Sources/App/ && cp .backup-v0.1/TODSP.* Sources/DSP/ && rm Sources/App/Permission.swift`

**Icon hidden behind the notch.** Hold ⌘ and drag menu bar icons to make room, or turn off
icons you don't need in System Settings → Menu Bar. You can also tighten the spacing for all
menu bar items:

```bash
defaults -currentHost write -globalDomain NSStatusItemSpacing -int 8
defaults -currentHost write -globalDomain NSStatusItemSelectionPadding -int 6
killall SystemUIServer   # log out and back in if nothing changes
```

To undo it: `defaults -currentHost delete -globalDomain NSStatusItemSpacing; defaults -currentHost delete -globalDomain NSStatusItemSelectionPadding`

---

## 1. Pass-through and the permission flow

**1a. First run, permission granted**

```bash
pkill -x TrueOut; bash scripts/verify.sh permission; bash build.sh run
bash scripts/verify.sh play pink
```

With wired or USB headphones as the output and a profile chosen:

- [ ] The system prompt appears. **While it is open, the pink noise keeps playing** (uncorrected).
      The log shows `asking for the system audio recording permission`.
- [ ] Click Allow. The log shows `permission answer: true`, then
      `engine started: <device> … profile <name>`. The sound changes tone with no dropout
      longer than a blink. The icon turns active.
- [ ] Music, a YouTube tab and `afplay` all play through the correction.

**1b. Permission denied**

```bash
pkill -x TrueOut; bash scripts/verify.sh permission; bash build.sh run
```

- [ ] Click Don't Allow. Audio keeps playing **uncorrected** (never silent). The panel shows the
      red "isn't allowed to record system audio" notice with a Privacy settings link.
- [ ] Turn TrueOut on under System Settings → Privacy & Security → Screen & System Audio
      Recording → **System Audio Recording Only**. Open the TrueOut panel. It starts by itself;
      if not, switch the power off and on.

Because the build is ad-hoc signed, macOS may treat every rebuild as a new app. Re-run 1a after
rebuilds if you see the red notice. If `tccutil reset AudioCapture …` says the service is
unknown, remove TrueOut from that Settings list with the − button instead.

---

## 2. The correction is audible, and EQ/RAW doesn't click

```bash
bash scripts/verify.sh play pink
```

- [ ] Toggle EQ ↔ RAW. The tone changes clearly. **RAW is now level-matched** (it keeps the
      preamp), so the two should sound about equally loud: you're comparing tone, not volume.
- [ ] If your profile has a bass shelf, `play bass` makes the difference obvious.

```bash
bash scripts/verify.sh play sine1k
```

- [ ] Toggle EQ ↔ RAW about 10 times, quickly. **No click, tick or pop**, only a smooth level
      or tone shift (about 10 ms).
- [ ] Afterwards: `bash scripts/verify.sh overloads` prints nothing new.

You can expect a small tick when you **change to a different profile** while audio plays: the
coefficients swap at once. That's a known gap, not a failure.

---

## 3. Device switching

Have the log tab visible. Choose a profile for your wired/USB headphones first, and leave the
MacBook speakers **without** one.

| Action | Expected log | Expected sound / panel |
|---|---|---|
| Unplug the headphones (output falls back to the speakers) | `no profile for MacBook Pro Speakers: engine off`, `engine stopped` | Speakers play unprocessed; panel: "None for this output" |
| Plug them back in | `engine started: <headphones> …` | Correction is back, with the same profile |
| Switch to AirPods / Bluetooth (no profile yet) | `engine off` | Plain AirPods sound |
| Choose a profile for the AirPods | `engine started: … [BLUETOOTH] 48000 Hz, aggregate inputs 2, device's own inputs 1` | Corrected |
| Switch back to the headphones in Control Center | `engine started: <headphones>` | Headphone profile, not the AirPods one |

**AirPods-specific checks** (these exercise the main fix in this version):

- [ ] With correction on, you hear **music, not your own microphone**.
- [ ] Open Audio MIDI Setup (`open -a "Audio MIDI Setup"`) and select the AirPods output. The
      format stays at **48,000 Hz, 2 ch**. If it drops to 24,000 or 16,000 Hz, or the sound turns
      thin and call-like, the AirPods were pushed into call (HFP) mode. Report that together with the log line:
      it needs a different engine layout.
- [ ] No `stream usage not set` error in the log.

---

## 4. CPU and memory

Play something continuous (`bash scripts/verify.sh play pink`, or music) and **close the panel**,
then:

```bash
bash scripts/verify.sh perf 60
```

- [ ] TrueOut CPU **< 1 %** (of one core)
- [ ] Physical footprint **< 40 MB**. This matches Activity Monitor's Memory column.

For context, run it once with TrueOut switched **off** and compare the coreaudiod line: the tap
and drift compensation cost lands in coreaudiod, not in TrueOut.

Memory after using the picker: open the picker, pick a profile, close the panel, wait 30 s.
The log shows `profile database unloaded`. Memory falls back, though macOS may keep a few MB of
freed pages, so measure again after a minute.

To watch live instead: `top -pid $(pgrep -x TrueOut) -stats pid,command,cpu,mem`

---

## 5. Edge cases

**5a. Sample-rate change.** In Audio MIDI Setup, select the headphones and change Format from
48,000 Hz to 44,100 Hz (then 96,000 Hz if offered) while pink noise plays.

- [ ] Each change logs `engine stopped` then `engine started: … 44100 Hz`.
- [ ] Audio continues after a short gap and still sounds corrected. A wrong rate would shift
      every band, which would sound clearly different from RAW in another way.

**5b. Sleep / wake**

```bash
pmset sleepnow
```

Wake the Mac, then play audio.

- [ ] The log shows `sleep: stopping engine`, then after wake `wake: rebuilding engine in 1.5 s`
      and `engine started`.
- [ ] Audio is corrected within about 2 s of wake. Repeat once with AirPods connected.

**coreaudiod restart** (the same recovery path some updates and Bluetooth glitches trigger):

```bash
sudo killall coreaudiod
```

- [ ] The log shows `coreaudiod restarted: rebuilding the engine`, then `engine started`.
      Audio comes back corrected.

**5c. An app playing to a non-default device.** With the headphones as the output and their
profile active:

```bash
bash scripts/verify.sh devices
bash scripts/verify.sh other "MacBook Pro Speakers"
```

Expected **with v0.1.x**: the voice comes out of the **headphones**, not the speakers, because
the tap is global (this is listed under Known limits in the README). If you want it fixed, paste
the output of this command and I'll switch to a tap scoped to the output device:

```bash
grep -n "deviceUID\|stream\|initExcluding\|initStereo\|initMono\|initWith" "$(xcrun --show-sdk-path)/System/Library/Frameworks/CoreAudio.framework/Headers/CATapDescription.h"
```

- [ ] Note what you heard and where.

---

## What changed in v0.1.1

| Problem | Fix |
|---|---|
| On AirPods or a USB headset, the aggregate's first input is the device's own **microphone**, and the DSP mixed every input buffer, so you could hear your mic instead of music. Opening that input can also put AirPods in call mode. | The DSP reads only the tap (the last input stream). The IOProc switches the device's own input streams off (`kAudioDevicePropertyIOProcStreamUsage`). |
| Without the system-audio permission, a muted tap makes **every app silent**. | The permission is checked first. With "unknown", TrueOut asks and keeps the engine off until you answer. With "denied", it stays off and shows a notice. |
| No handling for sleep/wake or a coreaudiod restart: the engine could be left silent or stale. | It tears down on sleep and rebuilds 1.5 s after wake, and rebuilds when coreaudiod restarts. |
| After choosing a profile (or closing the panel on the picker), the ~10 MB database was never freed. | It unloads 30 s after the picker leaves the screen by any route. |
| Coefficients were set after the IOProc started, so the first buffers ran with the previous rate/profile. | Parameters are applied before `AudioDeviceStart`. |
| RAW was louder than EQ (no preamp), which biases the A/B. | RAW keeps the preamp, so the comparison is level-matched. |
| Outputs with more than 8 channels could leave stale data in the extra channels. | Those channels are zeroed. |
| No way to see what the engine was doing. | Unified logging under `io.github.notmnky.trueout`: `bash scripts/verify.sh log`. |
