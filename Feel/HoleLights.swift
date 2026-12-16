import Foundation

/// The hole screen: every pill of six lights keeps its own time, and every change falls on
/// something heard in the song.
///
/// The song gives four clocks (see `PlayerModel.hitLog`): the beat itself, and the hits of its
/// three parts, the bass, the middle and the top (a kick, a voice or chord coming in, a cymbal).
/// Each pill is given, by its place on the grid:
///
/// - a part of the sound to show (half of the pills take the row that was tapped);
/// - a clock: the beat, or the hits of its own part;
/// - how it counts that clock: every one, every second or every fourth, starting on different
///   ones.
///
/// On each of its own steps a pill looks at how strongly its part stands out at that moment of
/// the song, lights that many of its six lights, and draws lots for which. Between its steps
/// it does not change, and a pill whose part has gone quiet goes dark at the next hit anywhere.
/// So no two pills blink alike, the screen never repeats, and nothing moves between the hits.
///
/// Nothing here flashes more than three times a second: each clock's hits are at least 0.34 s
/// apart, and a light needs two of its pill's steps to go off and on again, so it comes on at
/// most 1.5 times a second. The calm mode counts every second and fourth hit only.
extension PlayerModel {
    /// A well-mixed number from a pill's place (and a step), the same every time.
    static func holeHash(_ a: Int, _ b: Int, _ c: Int = 0) -> UInt32 {
        var h = UInt32(truncatingIfNeeded: a &* 73856093) ^ UInt32(truncatingIfNeeded: b &* 19349663)
            ^ UInt32(truncatingIfNeeded: c &* 83492791)
        h ^= h >> 13
        h = h &* 0x5bd1e995
        h ^= h >> 15
        h = h &* 0x27d4eb2d
        h ^= h >> 13
        return h
    }

    /// Which of the six lights are open (bit i is light i) in the pill at `column`, `row` of the
    /// hole screen's grid. `favour` is the row of the Volume card that was tapped: half of the
    /// pills show its part of the sound, the rest share the other two.
    func holeMask(column: Int, row: Int, favour: Int) -> Int {
        guard lightsRunning else { return 0 }
        let h = Self.holeHash(column, row)
        let pick = Int((h >> 8) % 100)
        let band = pick < 50 ? favour : (pick < 75 ? (favour + 1) % 3 : (favour + 2) % 3)
        // The beat for three pills in ten, its own part's hits for the rest (the beat for all
        // of them until the song's parts are measured, in its first seconds).
        let clock = holeBands && Int(h % 100) >= 30 ? band : 3
        let kind = Int((h >> 16) % 100)
        let every = calm ? (kind < 60 ? 2 : 4) : (kind < 55 ? 1 : (kind < 85 ? 2 : 4))
        let offset = Int((h >> 24) % 4)

        guard let last = hitLog[clock].last else { return 0 }
        let stepStart = last.index - (last.index + offset) % every
        guard let begun = hitLog[clock].first(where: { $0.index == stepStart }) ?? hitLog[clock].first else { return 0 }
        // Its part has been quiet for a while (as the song stood at the latest hit anywhere).
        let quiet = lastHitPosition - begun.position
        if quiet > 2.5 || quiet < -0.5 { return 0 }

        let draw = Self.holeHash(column &* 31 &+ row, stepStart &* 4 &+ clock, 7)
        var count: Int
        if holeBands {
            // Up to four lights for how strongly the part stands out, and up to two more by
            // lot, so pills on the same hit differ and few are ever full. A part that is
            // silent at that moment lights nothing.
            let level = bandLevel(band, at: begun.position)
            count = level < 0.12 ? 0 : Int((level * 4).rounded()) + Int(draw % 3)
        } else {
            count = Int((draw >> 20) % 5)
        }
        count = min(max(count, 0), 6)
        guard count > 0 else { return 0 }

        // Lots for which lights: a shuffle of the six from the step's own number.
        var order = [0, 1, 2, 3, 4, 5]
        var seed = draw
        for i in stride(from: 5, to: 0, by: -1) {
            seed = seed &* 1664525 &+ 1013904223
            order.swapAt(i, Int((seed >> 16) % UInt32(i + 1)))
        }
        return order.prefix(count).reduce(0) { $0 | (1 << $1) }
    }
}
