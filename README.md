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
- **Notes and timed words.** Turn the card over to read the song's note; its words light up as the song plays. With timed lyrics beside the song (`song.lrc`), each word lights at the moment it is sung.
- **Lights that follow the sound.** Three rows, one each for the bass, the middle and the highs. No light flashes more than three times a second; a calm mode (automatic with Reduce Motion or Dim Flashing Lights, or the **Calm lights** switch in Settings) fades them and halves the changes.
- **The beat in your hand.** The iPhone taps on every beat and on the bright hits (switch **Vibrate on the beat** in Settings).
- **Speakers and TVs.** Send the song to AirPlay speakers, HomePod and Apple TV (AirPlay 2), or hold the iPhone near a HomePod to hand it over. The Volume line sets the loudness of whatever Feel plays on.
- **Outside the app.** A Live Activity in the Dynamic Island and on the Lock Screen, Home Screen widgets (medium and large) with Play/Pause, loop and volume, a goals widget (small, medium and Lock Screen) with your goals, Play/Pause and volume, Now Playing artwork for the Lock Screen and Apple TV, and a daily reminder.
- **Feel TV (Apple TV).** While Feel is open on the iPhone and on an Apple TV on the same Wi-Fi, the TV copies the iPhone's screen: the record, time, loop, lights, frequency grid, and the note side with its words lighting up. A **Feel TV** button is in the last card whenever an Apple TV is on the Wi-Fi: until Feel TV is open there it shows a small card ("Open the Feel TV app"), and once it is open it changes places with **Playing on**, so it is the button in the closed card. To hear the song on the TV, tap it and choose the Apple TV; a light rises on the TV screen as the music starts. Pull the screen down on the iPhone and the song's film opens on the TV too, from its own copy, so the song never stops for it. The Apple TV stays awake while Feel TV is open. The note side scrolls with the iPhone and with the remote. The Apple TV remote plays and pauses, moves 10 seconds, turns the card over, scrolls the note and turns loop on and off.
- **Goals.** Turn the card over to set up to two goals; each becomes a card you mark done, and past goals are kept with their dates. Each goal has a page for its details, written on the full card; once the goal is done, the goal and its details can be read but not changed. Setting a goal puts the song on loop.
- **Films.** Put a video beside a song with the same name (`song.mp3` and `song.mp4`), like its `.md` note. Pull the screen down and the video plays, silent, exactly on the song's time.
- **Subscription.** A monthly subscription with a 7-day free trial, or Lifetime, through the App Store.

## The maths that keeps everything on the beat

Feel is a music player first, and every moving thing in it is decided by the music underneath. Nothing animates on a clock of its own. Remember this when you change anything: if it moves, it must move with the song.

**1. Hearing the beat.** The song's loudness is measured 50 times a second when it loads. While it plays, 60 times a second, Feel compares the loudness now with a running average and spread:

- `avg ← 0.95·avg + 0.05·level` and `dev ← 0.95·dev + 0.05·|level − avg|`
- a beat is when `level > avg + 1.4·dev`, `level > 0.12`, and at least 0.28 s have passed since the last one (nothing faster than about 214 beats a minute).
- The beat length follows the gaps between beats: `beat ← 0.6·beat + 0.4·gap` (only gaps between 0.25 and 1.5 s count). Tapping along replaces it with your own tempo.

**2. The lights.** Each of the three rows follows one band of the song, measured once when it loads: the bass, the middle (where the voice sits) and the highs. A row lights as many of its six lights as its band is loud against its own running average, and which lights those are is reshuffled on every beat, so no two bars look alike. Every light keeps its state for at least 0.17 s and beats are taken at least 0.34 s apart, so nothing flashes more than three times a second (WCAG 2.3.1). Calm mode doubles the hold to 0.34 s, fades instead of switching, and stops the full-screen lights at half brightness. On the full-screen lights each tap outside the lights raises their brightness a step, up to full.

**2b. The full-screen lights.** Every pill of six lights there keeps its own time, and every change falls on something heard. The song gives four clocks: the beat, and the hits of its three parts (a part jumping from under half its range to over it; hits of one clock at least 0.34 s apart). A pill is given, by a hash of its place on the grid, a part to show, a clock (the beat for 3 in 10, its own part's hits for the rest) and a count (every hit, every second, every fourth, starting on different ones). At each of its steps it lights `round(4·level) + lot(0…2)` of its six lights, where `level` is how far its part stands out at that moment, and draws lots for which. A light needs two of its pill's steps to go off and on again, so it comes on at most 1.5 times a second. Measured over 20 s: 94 moments of change, all on a hit, none between; about a quarter of the pills change at each. The three pills where the Volume card's rows are show those rows themselves, edged in red: a tap there goes back.

**2c. The grid.** The play card opens with the song as a grid: one column per moment, 7 bands. Ahead of the red line it is asleep (`0.09 + 0.2·(shade − 0.13)`); behind it, awake at the loudness the song had there, times `0.7 + 0.3·g` where `g` is the level now of the part its row belongs to (rows 0–1 bass, 2–4 middle, 5–6 top). The 8 columns the line has just passed carry `0.6·(1 − d/8)²` more, cooling as it moves on. Each beat sends a wave back through what has been played, at 0.45 of the grid's width a second, 2.5 columns wide, fading as `e^(−age/0.9)`, strongest in the rows of the part that carried the beat. So the song comes alive from left to right, and by its end the whole grid is moving.

**2a. The tap in your hand.** On each beat the iPhone gives one tap, as strong as the bass at that moment; a bright hit between beats gives a light one. Only while Feel is on screen.

**3. The words.** With a `.lrc` file beside the song, each line has its time and its words are spread across the line's length, so a word lights when it is sung. Without one, one word of the note lights per beat. If no beat comes for 0.8 s, a word lights anyway, so quiet passages still read. With Eye Tracking (or any pointer), the word after the one you look at is the one to read next: it stands out, the words after it dim.

**4. The line round every button.** Touch a button or text and a line runs round its edge: 18% of the edge, one lap per `L`, where `L` is the beat length halved while it is over 0.9 s and doubled while it is under 0.45 s, so a lap always lands on the beat and never takes a second. On every beat the line widens from 2 to 3 points. Your goals' cards carry a comet instead: one lap takes the whole number of beats nearest to 4 seconds (`n = round(4 / beat)`: 8 beats at 120 a minute), and on every beat it is steered to the nearest of the `n` beat marks round the edge, the correction spread over the next frames so it never jumps. Its tail is 28 pieces over 34% of the edge, piece `k` at opacity `((k+1)/28)^1.8`, behind a soft glowing head; it rests when the song does. The Play ring fills in half the time the sound takes to reach the speaker (about 1 s for AirPlay), and empties backwards when you pause.

**5. The loop.** On loop a second copy of the song waits in the queue, so the song starts again on the very next sample: no gap, no beat lost. Feel's own songs are cut on the beat: the whole song, then a piece from just after its opening, repeated. *Spark* (free in Feel) is at 144 beats a minute, so its piece is 16 beats, `16 × 60/144 = 6.667 s` (4.167 s to 10.833 s), repeated 36 times after the 60-second song: five minutes. Every cut is a 5 ms equal-power crossfade (`cos` out, `sin` in), too short to hear and long enough to never click.

**6. The film.** A song's film plays without sound, and film time = song time. Ten times a second Feel compares them and jumps the film when they are more than 0.12 s apart (under four frames), aiming 0.08 s ahead while playing so it lands where the song will be. A film longer than the song starts again when the song loops; a shorter one leaves the screen black until the song comes round. The film never goes out over AirPlay (a video would take the AirPlay device over and stop the song): Feel TV is sent its own copy, 256 KB at a time, each piece only when the one before has gone, and plays it by the same rule against the song's time as the iPhone shows it. Measured on simulators: the TV's frame within two frames of the iPhone's.

**7. The black hole.** Pulling the screen down by `d` points gives one value, `p = d / 300`, and everything on screen is a function of it, so the motion follows the thumb exactly and a spring can take over at any moment (Apple's "Designing Fluid Interfaces"). Where the pull ends is decided by where the thumb was heading, not where it stopped: the pull is projected forward with its speed, and it opens when the projected `p ≥ 0.5`. A short flick is enough; a slow short pull returns. The darkness is one shape growing out of the Dynamic Island (126 × 37): its width, top and corners open along a smoothstep `3t² − 2t³` over the first 38% of the pull, its sides come down as `p^1.1`, and its middle hangs `84 · sin(πp)` points lower, like a drop, with a rim of light on that edge. The cards shrink (`1 − 0.08p` wide, `1 − 0.16p` tall), lean back `9p°` and sink `26p` points towards a white light on the bottom edge. Let go before `p = 1` and a spring (0.6 s, bounce 0.32) carries the thumb's own speed back up, overshooting a little, like something elastic. Past it the darkness has the screen, and only then the film opens from the centre through a soft-edged circle. A tap, or a pull down on the film, runs the same values backwards.

**8. Two speakers, one moment.** iOS gives an app one output. When the iPhone plays on Bluetooth, Feel TV plays its own copy on the Apple TV, at `TV position = iPhone position − d`, with `d` from −3000 to +3000 ms in 1 ms steps (a dial, and ±1 buttons), because Bluetooth is always a little late.

- *One clock.* The two devices measure the gap between their clocks with timed questions and answers, keeping the quickest. Every message then says "the song is at `p` at moment `t` on the TV's clock", and Feel TV starts its player for an exact moment 0.2 s ahead, checks itself every 2 s and starts again when it is more than 12 ms off. Measured on simulators: under 0.2 ms apart, steady, after a seek, after a delay change, after pause and play, and through the loop.
- *Exact timing.* Songs are opened with precise timing on both devices. Without it an MP3's length is an estimate (one was 2.2 s out) and a jump lands on the nearest MP3 frame, 26 ms apart.
- *The loop on Feel TV.* Feel TV plays the song as one long item, the song laid end to end, so a loop is only the player running on; handing over between two items lost a fifth of a second.
- *Listening.* **Listen** plays 2.6 s with Feel TV silent and 2.6 s with the iPhone silent, hears both through the iPhone's microphone, and finds how late each arrives by sliding the heard sound against the song (cross-correlation at 8 kHz). The difference is the suggested delay; it is offered only when both were heard clearly. Nothing heard is kept or sent anywhere.

**9. The website.** feelmusic.app plays one song whose tempo was measured once from the file (onset autocorrelation over the whole song): 92.36 beats a minute, first beat at 0.245 s. Hovering a card runs the same line round it, one lap per bar (`4 × 60 / 92.36 = 2.6 s`), wider on every beat.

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

## Pick up the work

[CHANGELOG.md](CHANGELOG.md) starts with where things stand and what is open. Then:

1. Build both apps on simulators (above) and run the sync test: launch Feel with `-selfTestSync -quietTest`
   while Feel TV runs on an Apple TV simulator; the result is in `selftest.log` in Feel's Documents folder.
2. `-selfTestLights` checks that the lights change only on the song's hits.
3. Feel's own songs (`Originals/`) and the sample song are not in this repository; without them the app
   builds and plays your own MP3 files.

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
| `Feel/TimedLyrics.swift` | Reads a `.lrc` file: each line's time, and when each word lights. |
| `Feel/DelayMath.swift`, `Feel/DelayListener.swift` | The Feel TV delay: finding how late a sound arrives, and the listening steps through the microphone. |
| `Feel/SelfTest.swift` | Debug builds only: tests started with a launch argument (`-selfTestSync`, `-selfTestListen`, `-selfTestLights`, `-selfTestDelay`; add `-quietTest` for no sound). |
| `Link/SongItem.swift` | Opens a song with exact timing, on both devices. |
| `Feel/SongFilm.swift` | The song's film: the pull-down from the Dynamic Island and the silent film kept on the song's time. |
| `Feel/BeatRing.swift` | The line that runs round the goal card on the beat. |
| `Feel/NotifyAsk.swift` | Asks for notifications only when Feel has a reason, and says the reason first. |
| `Feel/HoleLights.swift` | The full-screen lights: which lights each pill shows, from the song's own hits. |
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
