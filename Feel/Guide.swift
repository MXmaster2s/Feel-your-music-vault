/// What the back of the card ("hear the lyrics") shows until a song's own note is open:
/// how to use Feel. Markdown, read by MarkdownText.
enum Guide {
    static let howTo = """
    # How to use Feel

    Feel plays the songs in a folder on your iPhone, and shows each song's note beside it.

    ## Your music folder

    • Tap the folder button in the last card and choose a folder of MP3 or WAV files.
    • Put a note next to a song as a .md file with the same name, for example song.md for song.mp3 or song.wav. It appears here while the song plays.
    • Pick an MP3 file opens a searchable list of the folder's songs. Tap one to play it.

    ## Playing

    • Play and Pause are in the second card. Drag the line to move through the song.
    • Tap loop to play the song again and again. The loop symbol turns until loop is on.
    • The record turns while the song plays, and the lights in the Volume card blink on the beat.
    • Tap the hand to tap along with the beat for 10 seconds; the lights then follow your taps.

    ## Speakers and TVs

    • The Playing on button in the last card shows where the song is playing. Tap it to choose a speaker, HomePod or Apple TV.
    • While Feel TV is open on your Apple TV, a Feel TV button appears under it; it opens the same list.
    • Choose your Apple TV with Feel open on it, and the TV shows the record and lights with the song.
    • Hold your iPhone near a HomePod to hand the song over.
    • The Volume line sets the loudness of whatever Feel is playing on.

    ## Outside the app

    • Go to the Home Screen and Feel stays in the Dynamic Island, on the Lock Screen and in a widget, with Play and Pause.
    • A daily reminder comes at 9 PM. Change or turn it off with the notifications button at the top right of either side of the card.

    Swipe the card sideways to turn between the player and this side.
    """
}
