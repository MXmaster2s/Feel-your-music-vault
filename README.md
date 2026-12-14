# Feel

**An Obsidian for your personal .MP3 music vault.**

If you use Obsidian, you already know how Feel thinks. Obsidian takes a folder of Markdown files on your own device and turns it into a place to think. Feel takes a folder of MP3 (and WAV) files on your own device, with a Markdown note beside each song, and turns it into a place to listen.

| In Obsidian | In Feel |
|---|---|
| A vault is a plain folder you pick. | A music vault is a plain folder of `.mp3` and `.wav` files you pick in Files. Feel remembers it. |
| Notes are `.md` files you own. | Each song's note is an `.md` file with the same name: `song.md` sits beside `song.mp3`. |
| Local first: no upload, no account, no lock-in. | The same. Songs and notes never leave your device, and they stay plain files any other app can open. |
| Sync is your choice (iCloud Drive and others). | Put the vault in iCloud Drive and Feel reads it there, downloading each file when it is opened. |
| Reading view renders the Markdown. | Turn the card over: the note renders, and its words light up one by one as the song plays. |
| Plugins and the community grow it. | The code is open to read and change (noncommercial). Feel grows the same way: through people who build on it. |

Website: [feelmusic.app/absidian-for-mp3](https://feelmusic.app/absidian-for-mp3/)

## Build Feel for the world

Most people's music now lives in someone else's catalogue. The songs people care about most (a family recording, a demo, a live take, a record they ripped years ago) live as files nobody else can stream. Feel is for those files, the way Obsidian is for your own notes: your vault, your formats, an app that serves them and gets out of the way.

You can help everyone connect to their own music. A few directions that fit the vault idea (none of them exists yet):

- **Links between songs.** `[[another-song]]` in a note, opening that song, as wikilinks open notes.
- **Playlists as notes.** A `.md` file that lists songs, played in order.
- **More of the vault.** More audio formats, album art from a picture beside the song, front matter for tempo or key.
- **More places.** iPad and Mac, using the same folder.

Read [Build it](#build-it) and the [code map](#code-map) below, then [open an issue](../../issues/new) with what you want to build.

Obsidian is a trademark of its owners; Feel is an independent project, not affiliated with Obsidian.

## What it does

- **Your folder, your songs.** Feel opens a folder you choose in Files and remembers it. Nothing is uploaded: songs and notes stay on your device.
- **Player.** Play and pause, move through the song, loop, tap along to set the beat of the lights, and see the song's frequencies as a grid.
- **Notes.** Turn the card over to read the song's note; its words light up as the song plays.
- **Speakers and TVs.** Send the song to AirPlay speakers, HomePod and Apple TV (AirPlay 2), or hold the iPhone near a HomePod to hand it over. The Volume line sets the loudness of whatever Feel plays on.
- **Outside the app.** A Live Activity in the Dynamic Island and on the Lock Screen, Home Screen widgets (medium and large) with Play/Pause, loop and volume, Now Playing artwork for the Lock Screen and Apple TV, and a daily reminder.
- **Feel TV (Apple TV).** While Feel is open on the iPhone and on an Apple TV on the same Wi-Fi, the TV copies the iPhone's screen: the record, time, loop, lights, frequency grid, and the note side with its words lighting up. To hear the song on the TV, tap **Playing on** in the last card (or **Feel TV** under it, shown while Feel TV is open) and choose the Apple TV; a light rises on the TV screen as the music starts. The Apple TV stays awake while Feel TV is open. The note side scrolls with the iPhone and with the remote. The Apple TV remote plays and pauses, moves 10 seconds, turns the card over, scrolls the note and turns loop on and off.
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
cd Feel-your-music-vault && xcodegen generate && open Feel.xcodeproj
```

Then in Xcode:

1. Select the **Feel** target and, under **Signing & Capabilities**, choose your own team. Change the bundle identifiers (`fyi.roh.feel`, `fyi.roh.feel.activity`) and the app group (`group.fyi.roh.feel`, in `project.yml` and both `.entitlements` files) to ones you own.
2. Pick an iPhone simulator and press **Run**.
3. For Feel TV, choose the **FeelTV** scheme and an Apple TV simulator (or a paired Apple TV), then press **Run**. Both apps find each other on the local network; on a Mac, the firewall may ask whether the simulator's Feel TV may accept incoming connections.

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
| `Feel/FeelTVLink.swift` | The iPhone's side of Feel TV: finds it on the network, keeps the link alive, sends the screen, the song and the controls, and takes the Apple TV remote's presses. |
| `Link/FeelTVProtocol.swift` | The messages between the iPhone and Feel TV, shared by both apps. |
| `FeelTV/` | Feel TV, the Apple TV app: the intro, the light, the copy of the iPhone's screen, its own player, and the remote. |
| `FeelTests/` | Unit tests. |

## Contributing

- **Have a suggestion or found a bug?** [Open an issue](../../issues/new).
- **Want to write code?** Pick an [open issue](../../issues) and open a pull request that links it. Pull requests without an open issue are closed.

Details are in [CONTRIBUTING.md](CONTRIBUTING.md).

## Licence

Feel is shared under the [PolyForm Noncommercial License 1.0.0](LICENSE.md): you may read, change and share the code for any noncommercial purpose. Commercial use is not allowed.
