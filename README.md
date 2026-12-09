# 01/W FD & Wavestation SR Editor

A macOS app for setting up two Korg synths over MIDI as 16-part sound modules driven by a DAW or any other MIDI sequencer. The DAW plays the notes; the app only sets the synths up.

**Download and screenshots:** [symbiant.studio/korg-01w-wavestation-editor](https://symbiant.studio/korg-01w-wavestation-editor/)

- **Korg 01/W FD:** the song's 16 tracks (program, channel, level, pan, status) and its two effects. The synth's own sequencer stays empty. It also keeps a library of the synth's sounds (back up and restore everything it stores) and edits programs and combinations live.
- **Korg Wavestation SR:** the 16 parts of a Multiset in Multi mode (sound, level, pan, which parts are on), with part names, saved setups and a Send Setup that writes the Multiset.

A switcher at the top left flips the window between them. Each keeps its own MIDI interface and global channel.

**Download:** [the latest release](https://github.com/symb1ant/korg-01w-wavestation-editor/releases/latest/download/Korg-01W-Wavestation-Editor-macOS.zip) (signed and notarised; macOS 14 or newer). It's also on [symbiant.studio](https://symbiant.studio/korg-01w-wavestation-editor/).

## Licence and naming

- Licensed under the GNU General Public License, version 3 or (at your option) any later version (GPL-3.0-or-later). See [LICENSE](LICENSE). Source: https://github.com/symb1ant/korg-01w-wavestation-editor.
- Forks are welcome, but a fork must use a different name and must not use "Symbiant Music", "symb1ant" or this app's name.
- Not affiliated with or endorsed by Korg Inc. Korg, 01/W and Wavestation are trademarks of Korg Inc.; other trademarks belong to their owners.
- Provided as is, with no warranty and no support. Issues and pull requests aren't monitored: if you want changes, fork it.

## Requirements

- macOS 14 or newer, and Xcode with its command line tools.
- A Korg 01/W FD and/or a Wavestation SR, each connected to a MIDI interface (output and input). The SR can have its own interface.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

## Using the app

![The mixer page](docs/screenshots/mixer.png)

*Screenshots are of the app with invented sample data.*

1. **Connect.** Click the connection module at the top left and choose the MIDI interface your synth is on (the matching input is chosen for you); its light is green once the synth answers. Put the 01/W in Sequencer mode and stop its own sequencer: it ignores the app while it plays or records.
2. **Read the synth.** The app reads the song's stored settings when it connects; **Refresh** (⌘R) reads them again and replaces anything you changed but didn't send. Change the song (0–9) with the arrows on the song display, or click the display for the list. The display also shows the synth's mode and your setup's name ("· EDITED" once you've changed it).
3. **Set up the tracks.** The Mixer page has one strip per track. The program LCD shows the track, its name and program; click it to choose the bank and program. Below it are the MIDI channel, the track's status, the **FX** and **M** (mute) buttons, a pan knob, a volume fader and the level. Program, volume and pan are also sent live, so you hear them at once. The light beside a value shows whether it matches the synth (green circle), differs from it (blue diamond), is being sent (amber square), is different on the synth (red triangle) or hasn't been read (hollow ring); the legend above the strips says so. The button at the bottom of a strip opens **Track Settings**: its name, status (OFF, INT, EXT, BOTH), pan bus, transpose and detune.
4. **Turn the effects off for a track.** The **FX** button puts the track on the effects' bus C+D, which skips Effect 1 (hover for what that means in your placement). In the default Serial placement it is still mixed into Effect 2; in Parallel placement with Effect 2's balance at 0 it is dry. The change is written when you send the setup.
5. **Set the effects.** The Effects page has two effect units. Choose a type with the arrows or by clicking its display, and its own parameters appear as knobs with their names and values (hold Option while dragging for fine steps; double-click resets; the raw bytes are under "Raw Bytes"). The routing panel sets the placement (Serial, Parallel, Parallel 2), shows the signal path, and sets which outputs are on and each effect's left and right balance. Choosing a type loads starting values for it, and a freshly switched-on effect starts at a balance of 30. There is no live control for effects, so they are heard after you send.
6. **Send.** **Send Setup** (⌘↩) writes the setup to the synth's song, reads it back to check, and saves a backup of what the synth held. Messages appear in one line above the page. Edits are held in the app until you send, so you can undo them (⌘Z).
7. **Save and restore.** The setup library on the left keeps your setups as named files: save, load, rename, duplicate, compare with the current settings, and import or export `.syx`. Some 01/Ws lose their song data at power-off; when the app sees a freshly started synth it offers to restore the last setup you used.

Also: the first time you connect, the app offers to read the synth's 200 program names so the pickers show them (**01/W FD → Read Program Names** reads them again). **Help → Keyboard Shortcuts** lists the shortcuts.

### The 01/W's Sounds pages

![The library page](docs/screenshots/library.png)

The page tabs come in two groups. **Song** (Mixer, Effects) is the setup described above. **Sounds** (Data, Program, Combination) is about the programs and combinations stored in the synth and has nothing to do with the song, so those pages have no song display, Refresh or Send Setup. Opening Mixer or Effects puts the synth in Sequencer mode by itself (also when the app starts there); the Sounds pages leave the synth in whatever mode it is in.

1. **Data.** **Back Up** reads Everything (programs, combinations, drum kits, global settings and the song) or any one part from the synth and saves it as a timestamped file; **Restore** sends one back, backing up what is there first. This is the protection for a synth that forgets its memory at power-off. The Sounds grid below shows the 200 programs or combinations: rename, copy (drag a slot onto another), swap, import and export single slots, then **Write Changes** (after a backup). Double-click a slot to edit it live.
2. **Program.** The page opens on the program the synth is on (the synth goes into Program mode), or choose another with the arrows or the list. The tabs are Oscillators, Pitch, Filter, Amplifier, Controllers and Effects, with an Osc 1 / Osc 2 switch where the sections repeat, and the envelopes are drawn as you turn the knobs. Edits are heard at once (the whole program is sent after each change). Double-click a knob or right-click any control to reset it; **Initialize** sets a plain sound. **Write To…** stores the program in any slot and saves what was there first. Leaving the page with unwritten edits asks first, and a discarded edit is taken back out of the synth.
3. **Combination.** The same for a combination: eight timbres with their program, level, transpose, detune, pan, channel, receive switches and key and velocity windows. Drag the ends of a key window bar to set its lowest and highest key, or its middle to slide it. The tabs are Timbres and Effects.

The first time a Sounds page opens it reads all 200 sounds in the background (about 13 seconds) for the names and for the copy of a slot that is kept before it is replaced; **Write To…** is greyed out until that finishes, and edits made meanwhile are heard when it does.

![The program page](docs/screenshots/program.png)

![The combination page](docs/screenshots/combination.png)

### The Wavestation SR tab

Switch on the SR in **MIDI Setup** (View menu, or click the connection module), choose its interface and global channel (**Detect** finds the channel), then switch to it with the switcher or ⌥⌘2. The tab is laid out like the 01/W's: the Multiset display and Refresh and Send Setup in the top bar, the message line and the legend above 16 strips.

1. **Read it.** The app reads the SR when it connects; **Refresh** reads it again. The display shows the Multiset's number and name, the SR's mode and your setup's name; ◀ ▶ (or a click on the display) select another Multiset on the SR. The SR must be in **Multi mode**; in Performance mode the strips switch off and the message line says so.
2. **Play with it.** Each strip is one part (MIDI channel 1 to 16). Its LCD shows the channel, the part's label, the bank and program and the sound's name; click the LCD to choose a sound from any bank (the factory names are built in), or use the stepper to move through the bank. The knob is the pan, the fader the level. All of these are heard at once and are **not stored on the SR** until you send. The light beside a value shows whether it matches what the SR stores. The **…** button names the part (the name is kept with your setup only; the SR has no field for it).
3. **Send.** **Send Setup** (⌘↩ on this tab) saves a backup of the SR's Multisets, writes the parts of the Multiset the SR is on, selects it again so the SR loads it, and reads it back to check. Nothing else in the SR is touched, and the Multiset's effects, name and output settings are copied as they were. Do not have an edit page open on the SR while you send.
4. **Save and restore.** The setup library works as on the 01/W (save, load, rename, duplicate, import and export `.syx`).
5. **Mono.** If you monitor through one mono input, set **Monitoring: Mono** for a synth in MIDI Setup: the pan knobs grey out and every pan is held hard left, without changing anything stored on the synth.

The SR is only checked when something happens (on connecting, on Refresh and Send Setup, when a setting changes, and when you switch to its tab), never on a timer, because a repeating request disturbs its MIDI clock.

![The effects page](docs/screenshots/effects.png)

The app bundles two free fonts, Barlow Condensed and IBM Plex Mono, under the SIL Open Font License 1.1 (licence texts in `App/Fonts/`).

## Build and test

```
brew install xcodegen                      # once
(cd Packages/Korg01WProtocol && swift test)
(cd Packages/WavestationProtocol && swift test)
(cd Packages/MIDITransport && swift test)
(cd Packages/SynthEngine && swift test)
xcodegen generate
xcodebuild -scheme Korg01WEditor -destination 'platform=macOS' test
```

`Tools/check.sh` runs all of these in one go, unsigned, and prints a line per step (full logs in `build/check/`). There is no CI: run it before you push.

**Shortcuts.** Each synth has its own menu (**01/W FD**, **Wavestation SR**), greyed unless its tab is showing. In both: ⌘R Refresh, ⌘↩ Send Setup, ⌘S Save Changes, ⌘⇧S Save as New. 01/W only: ⌘N New Setup (resets everything to defaults for a fresh song; nothing is sent until Send Setup), ⌘1 Mixer, ⌘2 Effects. ⌥⌘1 and ⌥⌘2 switch between the synths. Double-click the pan slider to centre it, a volume fader to return it to 127, or an effect slider to return it to 0. Hover over any control for a short description. **Program names.** The first time you connect, the app offers to read the synth's 200 program names (about 13 seconds, nothing else is sent meanwhile; a progress bar shows the bytes arriving and Stop Waiting gives up), or to import them from a program dump `.syx` you already have (Import File…, or Setup → Import Program Names…). They are kept for next time and shown under each program number and in its menu; 01/W FD → Read Program Names refreshes them after you edit programs on the synth.

**Developer tools.** The MIDI Monitor (it shows every message the app sends and receives in plain English; click a line for its raw bytes) and a Developer menu (test sends, sweeps, saving captures) are hidden. Switch them on with `defaults write com.symbiantmusic.Korg01WEditor developerMenu -bool YES` and relaunch (`NO` hides them again).

## Look at the UI without running it

```
TEST_RUNNER_KORG_SCREENSHOTS=1 xcodebuild -scheme Korg01WEditor -destination 'platform=macOS' test
open build/screens
```

Renders the real window at several sizes and states (git-ignored output). Skipped in normal test runs.

## Build the app to use day to day

```
Tools/build-release.sh --install
open ~/Applications/"01W FD and Wavestation SR Editor.app"
```

This builds an optimised copy, checks its signature, and copies it to `~/Applications` so it runs without Xcode (you can drag it to `/Applications` too). Without `--install` it only builds, into `build/release/Build/Products/Release/`. Quit the app before installing a new build over it. `Tools/make-icon.swift` redraws the icon.

`Tools/build-release.sh --zip` also makes `build/dist/Korg-01W-Wavestation-Editor-macOS.zip`: the app plus a short "How to open.txt", the licence (`LICENSE.txt`), the third-party notices and the font licences, all from `Tools/release/` and `App/Fonts/`, ready to copy to another Mac (a USB drive or a shared folder avoids the macOS download warning; the note explains what to do if it appears).

The bundle identifiers are `com.symbiantmusic.Korg01WEditor` (and `.tests`), set in `project.yml`. If you build a signed release of your own, change `bundleIdPrefix` and the two `PRODUCT_BUNDLE_IDENTIFIER` values to your own reverse-DNS name.

That default build is signed ad hoc, which is fine on the Mac that built it. To run on other Macs without a warning, sign and notarise it with a paid Apple Developer account:

1. Create a "Developer ID Application" certificate (Xcode, Settings, Accounts, Manage Certificates). `security find-identity -v -p codesigning` should list it.
2. Make an app-specific password at appleid.apple.com, then store it once in your keychain: `xcrun notarytool store-credentials korg01w --apple-id <your Apple ID> --team-id <your team ID>`.
3. `Tools/build-release.sh --notarise --install` signs with the hardened runtime, submits the app to Apple, waits for the result, staples it, checks Gatekeeper, and leaves a shareable zip in `build/dist/`. `--sign` does only the signing.
4. `Tools/build-release.sh --publish` first runs `Tools/check.sh` (every package test and the app tests; there is no CI, so this is the check) and stops if any fails. Then it does all of step 3, tags `v<MARKETING_VERSION>`, pushes the tag and creates the GitHub release with the zip (it needs `gh`, signed in, a clean and pushed `main`, and a version not yet tagged). The release notes come from `RELEASE_NOTES.md` if it exists, or a short default. The zip's name has no version in it, so the download link above always gets the newest release.

The script finds your certificate itself (set `SIGN_IDENTITY` to choose another) and uses a keychain profile named `korg01w` by default (set `NOTARY_PROFILE` to use your own). No account details are stored in this repository.

## Run the app while developing

```
xcodegen generate
open Korg01WEditor.xcodeproj    # then Run in Xcode, or build with xcodebuild
```

Pick the MIDI output (the matching input is chosen for you). The toolbar shows "01/W FD · Global ch N" once the synth answers a Device Inquiry, then the app reads the song's stored settings from the synth. Each control has a marker: `?` not read, clock = not sent yet, tick = matches the song, bolt = sent but not stored in the song, triangle = disagrees. **Refresh from synth** re-reads the song (this discards live changes). The Debug menu can save the last song data or Mode Data as a `.syx` fixture, and Read Program Data… reads all 200 programs from the synth (about 13 seconds, nothing else is sent meanwhile) and saves them as one.

**Setups.** The strips edit a working setup. **Send setup** writes it to the synth's song and reads it back to check; the song data the synth held is saved first under `~/Library/Application Support/Korg01WEditor/Backups`. The sidebar saves setups as JSON, loads, renames, duplicates, compares and deletes them, and imports and exports `.syx`. The 01/W's song memory is volatile on some units (for example with a weak backup battery) and is lost at power-off, so after a power cycle the app offers to restore the last-used setup. Debug → "Test write without changes" is a safe first check of writing.

## Capture a Device Inquiry reply

From the repo root, with the 01/W powered on, out of sequencer play/record, and cabled to the interface:

```
swift run --package-path Packages/MIDITransport midi-inquiry
```

It lists the MIDI ports, asks which output to use, sends `F0 7E 7F 06 01 F7`, waits 2 seconds, prints any reply and saves it to `Fixtures/device-inquiry.syx` (it won't overwrite without `--force`). Options: `--list`, `--out N`, `--in N`, `--force`.

## Decode a capture

```
python3 Tools/decode01w.py Fixtures/empty-song.syx
```
