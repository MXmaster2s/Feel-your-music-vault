# Changelog

What changed in each build of Feel, newest first, and what is still open. Read this before starting
work: the top section says where things stand.

## Where things stand (16 Dec 2026)

- **Feel 2.0 (13)** for iPhone is attached to version 2.0 in App Store Connect, ready for review. Feel 1.0 (3)
  was taken out of review so 2.0 could go in its place. Feel Monthly is $4.89 (India Rs 89).
- **Feel TV 2.0 (14)** is attached to the Apple TV version 2.0, ready for review with the iPhone 2.0, and in
  TestFlight. Its privacy policy text (App Store Connect asks for one on Apple TV) is in App Information.
- **Checked on the simulators:** the Feel TV sync test (`-selfTestSync -quietTest`) keeps the TV within
  0.1 ms of the iPhone through seeks, delay changes, pause and the loop; Spark's Free button; the Feel TV
  goal title card, reflection and glow.
- **Not yet checked on real devices:** the AirPlay device symbol in "Playing on", the film on a real
  Apple TV, and the new Feel TV camera drift and film morph.

### Open work

1. Watch App Review for 2.0 and answer any questions in App Store Connect.
2. Try Feel TV 2.0 (13) from TestFlight on a real Apple TV: the film, the title card each lap, the drift.
3. Songs *Mirror of Nobility* and *Sunlight Through the Trees* wait for their films before they are sold.

## Feel TV 2.0 (14)

- The song map's glow is tighter (no grey haze behind the line); `_word_` and `*words*` in a note show as
  italics on the TV, without the marks.
- Debug builds started with `-storeShots` hide Feel TV's hints, for App Store screenshots.

## 2.0 (13)

- **Spark is free.** The first song by Rohit is called *Spark* (`Spark.mp3`, `Spark.md`, `Spark.mp4`).
  Its button shows the App Store price struck through, then "Free"; one tap and it is yours to loop.
- **Feel TV feels like the big-screen Feel**, with nothing added: one continuous scene (the record glides
  from the welcome into the player; the player is pulled into the film and back), lights and the grid
  with a soft glow, a still sheen on the turning record and its reflection on the floor, a slow camera
  that drifts while the song plays and settles when it stops (off with Reduce Motion), the goal shown
  like a film's title at the start of each lap, and a three-layer parallax app icon.
- The iPhone sends Feel TV the goals and the lap count (`MirrorState.goals`, `MirrorState.lap`); older
  builds send neither and Feel TV simply shows no title card.

## 2.0 (12)

- The song's own hits drive the full-screen lights: more random, never off the beat; the original rows
  have a red border.
- The grid in the play card is open at launch and wakes up as the song plays; a touch closes it.
- Feel TV button whenever an Apple TV is nearby, with a reminder to open Feel TV; "Playing on" shows the
  device and "AirPlay"; pulling the screen down shows the song's film inside Feel TV.
- A flip arrow on both sides of the card; the goal's border fades 2 s after pausing; the version shows in
  Settings > Apps > Feel.

## 2.0 (11) and earlier

See `git log`: goal details, timed words, vibration, exact Feel TV sync (11); the song film, black-hole
pull, Bluetooth delay, two goals (8–10); Songs by Rohit, gapless loop, "set your goal" (3–7).
