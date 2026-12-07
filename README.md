# Steno Overlay

## Standalone Mac app

Open `build/Steno Overlay.app` on macOS 14 or later. The floating panel opens at the upper right and **Steno** appears in the Mac menu bar. Use that menu to show, hide, or quit the app. If you already have an older version open, quit it from the menu and reopen the app.

- **Keys** displays the steno layout and keeps the most recent stroke lit. The layout follows Plover’s selected steno system and shows the upper-left key as `#` for Lapwing.
- **Drill** includes **Both hands** (50 single keys, 25 per hand), **Finger drills** (20 shuffled chords), vowel chords, and **One-stroke words**. Each one-stroke round draws 30 distinct strokes from a pool of 280. Outlines with a plain Lapwing translation show the word and its outline. The other prompts show the outline directly.
- **Common words** draws 10, 20, or 50 prompts from the top 300, 500, or 1,000 words. Up to a third of a round revisits trouble words from the selected pool. **Rhyme** groups 30 prompts by sound. **Trouble words** gives you a focused round drawn from your practice history. **Restart** generates a fresh round.
- Word drills show a Lapwing outline beneath each prompt. A slash separates consecutive strokes.
- In **Drill**, stroke `R-R` to restart, `#-T` for the previous drill, or `S-S` for the next drill. The picker wraps at either end. Shortcuts work with a raw stroke feed or literal outlines and do not count as attempts.
- Open **Steno → Practice Progress…** in the Mac menu bar to see first-try accuracy, strong words, and words that need review in a separate window. The app saves first tries, misses, and response times locally.
- **Text** accepts translations from Plover or your writer’s onboard dictionary. Click the text area and write.
- Drag the dotted grip in the top row to move the panel, or either bottom corner to resize it. The **Opacity** slider fades the panel and controls while keeping green lettering fully visible.
- The panel floats above Safari in a regular window and is configured to follow fullscreen Spaces. Use Safari’s playback controls normally and click the panel to resume writing. The panel only receives keystrokes while it has focus.

**Auto** can read several direct HID inputs alongside Plover’s log. Plover itself has one configured machine at a time in its standard setup.

- **Plover HID** connects directly to each writer in that protocol mode. On Steno Squid, use the keyboard’s **Plover HID** layer for raw strokes. The overlay can read it with Plover closed.
- **StenoSquid** reads the direct telemetry feed on compatible firmware. Pair the keyboard over Bluetooth or plug the left half in over USB. Use the keyboard's Javelin layer. Auto and Javelin select the direct feed for StenoSquid. You can also select StenoSquid explicitly. Plover can stay closed. The overlay shows the latest chord's key-press spread and stores device-timestamped presses and releases for practice strokes. An incomplete trace supplies no key timing.
- **Javelin** reads either an exposed HID paper tape or the literal outlines typed by the writer. Steno Squid’s onboard firmware keeps its paper tape internal.
- **Common words**, **Rhyme**, and **Trouble words** accept ordinary text from onboard Javelin or Plover. Click the answer field and write the prompted word. The app checks it after a brief pause or when you press Return.
- In **Auto**, click **Keys** or a chord drill and write a literal outline such as `KAT`. The overlay assembles the characters from Javelin’s keyboard output and lights the corresponding steno keys. Choose **Typed outlines** to read literal input exclusively or accept lowercase outlines. Steno Squid can emit literal outlines with its onboard dictionaries disabled.
- For a writer connected to **Plover** through Gemini PR or another host protocol, click **Enable Stroke Logging** if prompted. Plover saves strokes locally. The overlay reads new records while it has focus. You can turn logging off in Plover’s **Logging** settings.

For direct QWERTY practice, select **Keyboard** and click the panel. Hold **W** and **R** together, then release to see `TH`. If Plover is intercepting that keyboard, select **Plover** instead.

Run `./macos/build.sh` from the project directory to rebuild the app with Xcode command-line tools.

On a fresh profile the overlay opens in **Drill → Adaptive Practice**. Click the overlay to practice, and use **Pause**, **Resume**, **Skip**, or **Hint** when available. Switching focus pauses timing automatically. The open session returns when you relaunch. To use a navigation stroke in a lesson, turn off **Steno shortcuts** in the drill settings menu.

Adaptive Practice shows outlines to introduce unfamiliar material and restores help after repeated misses. Use **Hint** for the full outline on an individual prompt, or turn on **Always show outlines** to keep full outlines visible.

Adaptive Practice starts with single letters, then short chords such as KA and AT, then short words such as cat, rat, and hat. If recent first tries at an earlier step drop, the tutor brings that step back and holds the harder material.

When the tutor sees a recurring raw-stroke omission, it can give you the key by itself, then compare two chords that differ at that key. After a successful contrast it can ask for a word you have yet to practice in StenoOverlay. A miss can lead to a short Lapwing explanation. An independent success can lead to sentence practice or a later recall check.

Open **Steno → Practice Progress…** to see first-try accuracy, response times, and patterns in recent practice. Start an exercise from **What to work on**. Complete StenoSquid traces also show press and release timing by writer and chord size. History is stored locally in `~/Library/Application Support/StenoOverlay/practice.sqlite3`. Run `swift test` for the learning core and `./macos/test-runtime.sh` for automated overlay runtime checks.


- [Bundled word and pronunciation data](macos/Resources/ATTRIBUTION.txt)
- [Steno Jig drill reference](https://joshuagrams.github.io/steno-jig/form.html)
- [Plover logging settings](https://plover.readthedocs.io/en/latest/api/config.html#logging)
- [Javelin firmware](https://github.com/jthlim/javelin-steno)
- [Steno Squid input modes](https://github.com/disarmyouwitha/StenoSquid)

## Safari extension

The project also includes a version that mounts inside the YouTube player. To try that version in Safari 27:

1. In Safari, open **Settings → Advanced** and turn on **Show features for web developers**.
2. In **Settings → Developer**, click **Add Temporary Extension…** and select this project's `extension` folder, the one containing `manifest.json`. Approve Safari’s prompt if it appears.
3. Enable **Steno Overlay for YouTube** in **Settings → Extensions** if Safari asks, and allow it on `www.youtube.com`.
4. Open or refresh a YouTube video. Click **Steno** in the top-right corner of the video.

Safari removes temporary extensions after 24 hours or when you quit. You can add the same folder again.

## Practice

- **QWERTY chords** uses Plover's English stenotype layout. Click the pad, press a chord together, and release all of its keys to see the outline under the pad. Try holding **W** and **R** together, then releasing them to get `TH`. If Plover is capturing the same keyboard, disable its output while using this mode.
- **Plover text** gives you a text box for your translations. Start Plover, enable its output, click inside the text box, and write with your steno setup.
- Use **⛶** in the Steno panel to enter or exit fullscreen. **⇆** switches corners and **−** collapses the panel.

Practice text and recent strokes stay in the current tab until you clear them or reload the page. The extension uses the standard YouTube watch and live player. Picture-in-Picture and embedded players are outside its scope.

- [Apple’s instructions for running a Safari web extension](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension)
- [Plover's English stenotype key map](https://github.com/opensteno/plover/blob/main/plover/system/english_stenotype.py)

### Practice Library

Open **Steno → Practice Library…** to import Plover JSON dictionaries or custom exercises. Arrows move a dictionary up or down in priority. The library resolves plain-text entries using that order and leaves Plover's settings untouched.

- A TXT file uses one word, phrase or sentence per nonempty line. Type or write the whole prompt and choose **Check**.
- A TSV file has text, a tab, and an outline on each line. Separate accepted outlines with a pipe, such as `KAT|KAT/-S`. If the shorter outline is also a prefix, choose **Check outline** to submit it.
- JSON version 1 uses an `exercises` array. Each item has a `cue` and can specify `text`, `outlines`, `validation`, and `difficulty` from 1 to 5.

```json
{"version":1,"exercises":[{"cue":"cat","text":"cat","outlines":["KAT"],"validation":"exactOutline"}]}
```

Supported validation values are `exactOutline`, `alternativeOutlines`, `translatedText`, `preferredOutline`, and `freeWriting`. Omit `validation` for translated text.

### Advanced drills

Choose **Multistroke words**, **Sentence copying**, **Local dictation**, or **Programming text** in the drill picker. These are available immediately. Adaptive Practice can introduce connected writing and multistroke material as the learner advances. Use **Undo stroke** to correct a partial outline or **Check outline** to submit it early.

In **Local dictation**, choose **Play dictation**, then write the sentence and choose **Check**. Audio plays through the macOS speech synthesizer. Replaying a prompt is recorded as assistance. Your response timing begins after playback.

### Practice data

Use **Steno → Practice Data** to export your practice events as JSON or back up the local SQLite practice database. Older event identifiers remain in the export as provenance. StenoOverlay combines those observations into one personal learner.

For database recovery, quit StenoOverlay first. Move the current `practice.sqlite3` and any `practice.sqlite3-wal` or `practice.sqlite3-shm` files into a separate folder together. Copy the backup to `~/Library/Application Support/StenoOverlay/practice.sqlite3` and relaunch. The practice library is stored separately in `library.json`.
