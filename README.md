# Quantum

A macOS menu bar mixer for the Quantum LT 16 audio interface.

> **Unofficial.** This project is not made, endorsed or supported by PreSonus or Fender. Quantum, PreSonus, Universal Control and Fender are names or trademarks of their owners, used here only to say what the app works with.
>
> **Developed with AI tools.** The code and documentation were written with Claude Code, directed and tested by the author.

<p align="center"><img src="docs/images/mixer.png" width="891" alt="The Quantum mixer: input strips with name, pan, mute, solo, fader and meter; the USB and Outputs groups closed to a single level each; the main output on the right"></p>

<p align="center"><em>Drawn with the built-in simulated interface and sample channel names.</em></p>

Quantum opens the interface's mixer from the menu bar, without opening the Universal Control window. It does not replace Universal Control, which must stay installed: Quantum talks to the background service that comes with it (`ucdaemon`), and never to the USB device directly. Audio does not pass through Quantum.

## Features

- **The mixer in one click.** Click the menu bar icon to open it; click elsewhere or press Esc to close it. The icon shows whether the main output is on, mono, muted or not connected.
- **Groups that open and close.** Inputs (In 1-16), USB (USB 1-8 and Virtual) and Outputs (Out 3/4, 5/6, 7/8 and Loopback). A closed group is one narrow column with the level and name of its loudest open channel, plus Solo and CLIP warnings. The main output is always visible.
- **Channel controls.** Fader, mute, solo, pan, stereo link with width, and sends to the three output pairs and Loopback. Outputs have fader, mute and mono.
- **Faders on sends.** Choose an output in **Faders** and the input faders set what goes to that output. They turn green while they do.
- **Standard values by double-click.** Double-click a fader for 0 dB, a pan for center, a send for off. Click a value to type it.
- **Gradual rises.** A level raised by a double-click, a typed value or a paste takes one second, to avoid a sudden jump in volume.
- **Copy a mix.** Copy the levels of all the inputs from one mix to another, with undo.
- **Peak meters with CLIP.** On outputs, CLIP can also show by how many dB to lower the level. This number is computed by the app, because the interface does not report it, and it is a worst case when several channels play together.
- **Names, icons and colors** for each channel, stored by the PreSonus service, so they change in Universal Control too.
- **Only confirmed values.** If the interface does not confirm a change, Quantum says so.
- **Out of the way without the interface.** The icon appears only while the interface is plugged in. Without it the app does no periodic work and waits for macOS to report the device.
- **English and Italian.** The interface follows the macOS language.

## Requirements

- A **Quantum LT 16**. Other models are not supported: Quantum looks for this model and sends nothing if the service does not list the controls it expects.
- **Universal Control** installed. Developed and tested with version 5.1.1. Its window can stay closed.
- **macOS 15** (Sequoia) or later is the minimum set in the project. So far it has been used only on macOS 26, on Apple Silicon.
- To build: Xcode with Swift 6 or later. Built so far only with Xcode 27.3 (Swift 6.4). The project uses plain Swift Package Manager; there is no Xcode project.

## Build and install

There is no ready-made download: build the app from source.

```bash
git clone https://github.com/fc79/QuantumLT16-Mixer.git
cd QuantumLT16-Mixer
./build.sh        # compile, check translations, assemble and sign build/Quantum.app
./test.sh         # tests (no interface needed)
cp -R build/Quantum.app /Applications/
open /Applications/Quantum.app
```

To update, quit Quantum and delete the old copy from `/Applications` before copying the new one.

`build.sh` signs the app ad-hoc (`codesign --sign -`), so no Apple developer account is needed. The app is not notarized: on another Mac, Gatekeeper will probably block it until you allow it.

### Try it without the interface

Debug builds include a simulated interface. This command does not touch a real one:

```bash
swift build
QUANTUM_FAKE=1 .build/debug/Quantum --mixer
```

Run this way, outside the app bundle, the texts are in Italian.

## Using it

1. Connect the interface and open Quantum. At launch it only reads the current state.
2. Click the icon in the menu bar.
3. Check that the **Mixer** switch is on. With the mixer off, the interface ignores faders, mute and mono, and the Mac's sound goes straight to the speakers.

Before turning the mixer on, check the inputs: any open microphone or instrument is heard in the speakers. When you turn the mixer off while the main output is muted or lowered, Quantum asks first, because the sound comes back at full volume.

**Open at login**, the meter options and **Quit Quantum** are in the gear menu. When the interface is not plugged in there is no icon: open Quantum again from Applications to read the status or quit.

## Safety

Quantum can write only a closed list of mixer parameters: levels, mute, solo, pan, width, stereo link, mono, names, icons, colors and the mixer switch. The list is in [`Control.swift`](Sources/UCNetCore/Control.swift) and is checked by a test. The app has no commands for presets, factory reset, firmware or the interface's internal drive.

The protocol is not documented by PreSonus and was worked out by observation, so use the app at your own risk. Turn the speakers down the first time you try it.

## Known limits

- An update to Universal Control may change the protocol. If the expected controls are missing, Quantum does not connect.
- Preamp gain, 48V, headphone volume and the main volume knob cannot be controlled: they are only on the front panel. Quantum does not change the sample rate either.
- These work with the simulated interface but have not been checked on a real one: the CLIP number, levels above 0 dB, output faders and names, and each USB channel one by one.
- Of the 135 channel icons in Universal Control, six are missing. Most of the others use identifiers inferred from a naming pattern, so some might not show in Universal Control.
- "Open at login" has not been tested yet. Controls have VoiceOver labels, but the app has not been tried with VoiceOver speech.
- While any program is connected, the PreSonus service uses a little more CPU: on the author's Mac, about 6% of one core instead of 4%.

## Privacy

Quantum connects only to the PreSonus service on the same Mac, through the local address `127.0.0.1`. It has no code that contacts other computers, no analytics and no update check. It neither receives nor records audio, only levels.

Its settings are stored on your Mac: display options, open groups, and the last local port and device address of the service (`defaults read com.federicociapi.Quantum`). Connection status messages go to the macOS system log. To find the service, Quantum runs the macOS `netstat` command and reads the list of local ports.

This covers Quantum only, not Universal Control or its service.

## Credits

The protocol work builds on [quantum-hd8](https://github.com/jpfaria/quantum-hd8) (MIT) and [Tormix](https://github.com/triangulatedas/tormix) (GPL-3), both made for the Quantum HD 8. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

[GNU General Public License v3.0](LICENSE).
