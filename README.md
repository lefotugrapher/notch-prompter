<p align="center"><img src="tools/icon_1024.png" width="128" alt="Notch Prompter icon"></p>

<h1 align="center">Notch Prompter</h1>

<p align="center"><b>The teleprompter that moves with your voice.</b><br>It hangs from your MacBook's notch, right under the camera, listens as you talk, and lights up each word as you say it.</p>

<p align="center"><img src="docs/00-moves-with-your-voice.jpg" width="900" alt="It moves with your voice: words light up as you say them"></p>

## 🎙 It moves with your voice

This is the whole point of Notch Prompter.

Normal teleprompters scroll at a fixed speed. Speed up and they're behind you, slow down or take a breath and they run away from you. You end up reading to keep up with the scroll instead of talking to your viewer.

Notch Prompter has no speed to set. It listens:

| You... | Notch Prompter... |
|---|---|
| talk | lights up each word as you say it |
| stop to think | waits for you |
| mess up a line and say it again | stays on that line |
| skip a line | catches up to where you are |
| add an "um" or go off script | ignores it and doesn't jump around |

All of it runs on your Mac with Apple's on-device speech recognition. Nothing you say is uploaded.

<p align="center"><img src="docs/demo.gif" width="720" alt="Notch Prompter following a read-through"></p>

Prefer a fixed speed? There's an [Auto-scroll](#or-let-it-scroll-on-its-own) mode too.

## How it works

### What you see while you talk

![It follows your voice](docs/01-follows-your-voice.jpg)

- Words you've said turn white, the rest stay grey, so your eyes always know where you are.
- You see 5 lines before and 5 after (you can change this).
- Stop talking and it waits. Mess up a line and say it again: it stays where you are. Skip a line: it catches up.
- How it keeps up: it matches the last few words you said against the script, allows for misheard words, ignores common words like "the" and "you", and needs a strong match twice in a row before it skips ahead. So a misheard word or an "um" never makes it jump.

### Hover the notch for controls

![Hover the notch for controls](docs/02-hover-controls.jpg)

Back to the start, previous and next line, play and pause, text smaller and bigger, switch between Voice and Auto-scroll, open the full controls, and **✕ to close it**. All without leaving the app you're recording in.

Closing hides the prompter and stops listening. Bring it back with ⌃⌥H or from the 🎙 menu bar icon. Right-click the prompter for Hide and **Quit**.

### The control window

![The control window](docs/03-control-window.jpg)

- Paste your script, type it in, or open a `.md` / `.txt` file. **Paste & replace** puts pasted text in its own file (`~/Documents/Notch Prompter Script.md`), so it never overwrites a script you opened. The window shows which file you're editing.
- Use `/` for a short breath and `//` for a longer pause. They don't show up on the prompter.
- In a Markdown file, anything before the first `---` line is treated as your own notes and is not shown.
- Sliders for text size, speed, width and how many lines of context to show.

### Or let it scroll on its own

![Auto-scroll](docs/04-auto-scroll.jpg)

Auto-scroll moves at the speed you set (words per minute) and holds a little longer at `//`. It doesn't need the microphone.

## Install

Needs an Apple Silicon Mac on macOS 14 or newer, and the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/lefotugrapher/notch-prompter.git
cd notch-prompter
./install.sh --open
```

This builds the app and copies **Notch Prompter.app** to `~/Applications`, so it shows up in Spotlight and Launchpad. No admin password needed.

The first time you press play in Voice mode, macOS asks for **Microphone** and **Speech Recognition** access. Speech is recognised on-device.

It's a menu bar app (🎙). Turn on **Open at login** from that menu if you want it always ready.

## Keyboard shortcuts

These work from any app, including while your camera app is recording.

| Shortcut | Action |
|---|---|
| ⌃⌥Space | Play / pause |
| ⌃⌥→ / ⌃⌥← | Next / previous line |
| ⌃⌥↑ / ⌃⌥↓ | Text bigger / smaller |
| ⌃⌥= / ⌃⌥− | Faster / slower (Auto-scroll) |
| ⌃⌥R | Back to the start |
| ⌃⌥H | Hide / show the prompter |
| ⌃⌥, | Open the control window |

## Recording with the same Mac

Notch Prompter shares the microphone with Photo Booth, QuickTime and other recording apps. If another app starts or stops using the mic, it reconnects by itself. If it ever stops following you, check `~/Library/Logs/NotchPrompter.log`. It logs the mic level every few seconds while listening.

## Build from source

```bash
./build.sh --run                 # build and launch from build/
./build.sh --run my-script.md    # launch with a specific script
```

Everything is one Swift file (`app/NotchPrompter.swift`), using AppKit, SwiftUI and the Speech framework. No dependencies.

Testing hooks:

- `NP_SIM=1`: a fake, messy speaker (misheard words, filler, skipped lines, retakes) that prints whether the prompter landed on the right line each time.
- `NP_DEMO=1`: a clean fake read-through, used for the GIF above.
- `NP_POS=line,word`, `NP_HOVER=1`, `NP_CONTROLS=1` and `NP_AUTOPLAY=1`: freeze states for screenshots.
- `NP_TEST_CLOSE=1`: fires the same close action as the ✕ button and prints whether the prompter hid and stopped listening.

The README images are built by `tools/compose_docs.py` from window captures, and the icon by `tools/make_icon.swift`.

## License

MIT, see [LICENSE](LICENSE).
