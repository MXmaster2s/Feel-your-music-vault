# Feel

Feel is an iPhone music player for your own music folder. Pick a folder of MP3 files and Feel plays them, with a note for each song beside it (a `.md` file with the same name as the song). While a song plays, the record turns, three rows of lights blink on the beat, and the note's words light up one by one.

Website: [feelmusic.app](https://feelmusic.app)

## What it does

- **Your folder, your songs.** Feel opens a folder you choose in Files and remembers it. Nothing is uploaded: songs and notes stay on your device.
- **Player.** Play and pause, move through the song, loop, tap along to set the beat of the lights, and see the song's frequencies as a grid.
- **Notes.** Turn the card over to read the song's note; its words light up as the song plays.
- **Speakers and TVs.** Send the song to AirPlay speakers, HomePod and Apple TV (AirPlay 2), or hold the iPhone near a HomePod to hand it over. The Volume line sets the loudness of whatever Feel plays on.
- **Outside the app.** A Live Activity in the Dynamic Island and on the Lock Screen, Home Screen widgets (medium and large) with Play/Pause, loop and volume, Now Playing artwork for the Lock Screen and Apple TV, and a daily reminder.
- **Subscription.** A monthly subscription with a 7-day free trial, through the App Store.

## Build it

Requirements: a Mac with Xcode 26 or later, an iPhone simulator or iPhone on iOS 18 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
```

```bash
git clone <this repository's URL>
```

```bash
cd feel-ios && xcodegen generate && open Feel.xcodeproj
```

Then in Xcode:

1. Select the **Feel** target and, under **Signing & Capabilities**, choose your own team. Change the bundle identifiers (`fyi.roh.feel`, `fyi.roh.feel.activity`) and the app group (`group.fyi.roh.feel`, in `project.yml` and both `.entitlements` files) to ones you own.
2. Pick an iPhone simulator and press **Run**.

`Feel.storekit` lets you try the subscription in the simulator without the App Store.

## Build it with an AI coding agent

The code is written to be read by people and by AI coding agents alike: every file starts with what it is for, and the comments say *why*, not only *what*. To work on Feel with an agent such as [Claude Code](https://claude.com/claude-code):

1. Open the cloned folder in the agent and ask it to read this README and the code map below.
2. Ask it to run `xcodegen generate` and build the **Feel** scheme for an iPhone simulator (`xcodebuild -project Feel.xcodeproj -scheme Feel -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' build`).
3. Describe the change you want; ask it to build and check the result on the simulator before you try it on an iPhone.

## Code map

| Path | What it is |
|---|---|
| `project.yml` | The project definition (targets, settings, Info.plist keys). XcodeGen turns it into `Feel.xcodeproj`. |
| `Feel/FeelApp.swift` | App entry: the intro, the paywall, the screen-corner probe, and the wiring that lets widgets and the Live Activity control the player. |
| `Feel/ContentView.swift` | Every screen: the player side (record, play card, Volume card with lights, last card with folder, songs and AirPlay), the note side, the lights screen, and the AirPlay animation. |
| `Feel/PlayerModel.swift` | The player: AVPlayer playback, the music folder, the beat lights, loop, Now Playing info and remote commands, AirPlay route changes, and system volume. |
| `Feel/FrequencyMap.swift` | Reads a song once: the frequency grid and the loudness map the lights follow. |
| `Feel/NowPlayingArt.swift` | The record picture (still and turning) shown on the Lock Screen and Apple TV. |
| `Feel/AirPlayDirectory.swift` | Finds AirPlay devices on the network (Bonjour) to name the one playing. |
| `Feel/SystemBridges.swift` | The Files picker and the system volume control, in UIKit. |
| `Feel/LiveFeel.swift` | Starts and updates the Live Activity, and shares state with the widgets. |
| `Feel/Store.swift`, `Feel/Paywall.swift` | The subscription (StoreKit 2), the trial reminder, and the sign-up screen. |
| `Feel/Reminder.swift`, `Feel/Settings.bundle` | The daily reminder and its time in the Settings app. |
| `Feel/Guide.swift` | The "How to use Feel" text on the note side. |
| `Shared/FeelActivity.swift` | State shared by the app and its widgets, and the App Intents behind their buttons. |
| `Shared/WidgetViews.swift` | The views of the Live Activity and the Home Screen widgets. |
| `FeelActivity/` | The widget extension: Live Activity and Home Screen widgets. |
| `FeelTests/` | Unit tests. |

## Contributing

- **Have a suggestion or found a bug?** [Open an issue](../../issues/new).
- **Want to write code?** Pick an [open issue](../../issues) and open a pull request that links it. Pull requests without an open issue are closed.

Details are in [CONTRIBUTING.md](CONTRIBUTING.md).

## Licence

Feel is shared under the [PolyForm Noncommercial License 1.0.0](LICENSE.md): you may read, change and share the code for any noncommercial purpose. Commercial use is not allowed.
