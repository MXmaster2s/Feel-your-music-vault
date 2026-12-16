/// What the back of the card ("set your goal") shows, under the goal, until a song's own note is open:
/// how to use Feel. Markdown, read by MarkdownText.
enum Guide {
    static let howTo = """
    # How to use Feel

    Feel plays the songs in a folder on your iPhone, and shows each song's note beside it.

    ## Your music folder

    • Tap the folder button in the last card and choose a folder of MP3 or WAV files.
    • Put a note next to a song as a .md file with the same name, for example song.md for song.mp3 or song.wav. It appears here while the song plays.
    • Put timed lyrics there instead, as song.lrc, and each word lights at the moment it is sung.
    • Put a video there with the same name, for example song.mp4, and pull the screen down while the song plays to watch it.
    • Pick an MP3 file opens a searchable list of the folder's songs. Tap one to play it.

    ## Playing

    • Play and Pause are in the second card. Drag the line to move through the song.
    • Tap loop to play the song again and again. The loop symbol turns until loop is on.
    • The play card shows the whole song as a grid of light: asleep ahead of the red line, awake behind it. Touch the grid to close it; it is back the next time you open Feel.
    • The record turns while the song plays. The three rows of lights in the Volume card follow the bass, the middle and the highs of the song. Tap them to fill the screen: every row of lights there keeps its own time with the song. Tap anywhere to make them brighter; tap the red-edged rows to come back.
    • Your iPhone taps on the beat while Feel is open. Turn this off, or turn on Calm lights, in the Settings app under Feel.
    • Skip moves the song back or ahead. The number between its arrows sets how far: tap it to choose 1 to 10 seconds.

    ## Your goals

    • Each goal has a page symbol. Tap it to write the goal's details; tap the page to change them, and the key above the keyboard puts the keyboard away.
    • The tick marks a goal done. A completed goal and its details can be read, not changed.

    ## Speakers and TVs

    • The Playing on button in the last card shows where the song is playing. Tap it to choose a speaker, HomePod or Apple TV.
    • Hold your iPhone near a HomePod to hand the song over.
    • The Volume line sets the loudness of whatever Feel is playing on.
    • With an Apple TV on your Wi-Fi, a Feel TV button appears in the last card. Open the Feel TV app on the Apple TV and it shows this screen, and the song's film when you pull it down.

    ## Outside the app

    • Go to the Home Screen and Feel stays in the Dynamic Island, on the Lock Screen and in a widget, with Play and Pause.
    • The goals widget shows your goals, with Play and Pause and the volume.
    • A daily reminder comes at 9 PM. Change or turn it off with the notifications button at the top right of either side of the card.

    Swipe the card sideways, or tap the arrow at the top right, to turn between the player and this side.
    """
}
