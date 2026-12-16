import Foundation
import Network

/// How Feel on the iPhone and Feel on the Apple TV talk over the local network.
///
/// Feel TV, while open, announces itself with Bonjour (`_feeltv._tcp`). Feel on the iPhone
/// connects to it over TCP and sends small control messages (JSON) and the song file itself,
/// in chunks. Feel TV then plays the song; the iPhone keeps the controls.
enum FeelTVService {
    static let type = "_feeltv._tcp"
}

struct TVMessage: Codable {
    enum Kind: String, Codable {
        /// Feel TV → iPhone, once connected: the TV's name. iPhone → TV, once connected: its
        /// name, and `text` "iphone" on a real iPhone or "simulator" in the simulator.
        case hello
        /// iPhone → TV: the light from the iPhone arrives; the TV glows.
        case glow
        /// iPhone → TV: a song follows, `size` bytes in chunk frames, called `name`.
        case load
        /// iPhone → TV: play from `position` seconds.
        case play
        /// iPhone → TV: pause at `position`.
        case pause
        /// iPhone → TV: move to `position`.
        case seek
        /// iPhone → TV: loop on or off (`loop`).
        case loop
        /// iPhone → TV: volume 0…1 (`volume`).
        case volume
        /// iPhone → TV: the iPhone stopped sending sound to the TV (mirroring goes on).
        case stop
        /// iPhone → TV: what the iPhone's screen shows now (`mirror`).
        case mirror
        /// iPhone → TV: the note on the back of the card (`text`).
        case note
        /// iPhone → TV: the song's frequency grid (`grid`).
        case grid
        /// TV → iPhone: a press on the Apple TV remote (`name`: toggle, back, forward, flip, loop).
        case remote
        /// iPhone → TV: "what does your clock say?", with the iPhone's clock (`t0`). TV → iPhone:
        /// the answer, `t0` sent back and the TV's clock when it was asked (`at`). From a few of
        /// these the iPhone knows how far the two clocks are apart, to about a millisecond.
        case clock
        /// iPhone → TV, every 2 seconds while the TV plays the sound: the song is at `position`
        /// at the moment `at` on the TV's clock. The TV checks itself against it and steps back
        /// in line when it has drifted. TV → iPhone: how far off it was (`position`, seconds).
        case sync
        /// iPhone → TV: the song's film follows, `size` bytes in film frames, called `name`.
        /// The TV keeps it and shows it, silent and on the song's time, whenever the iPhone
        /// has the film open (`mirror.film`).
        case film
    }
    var kind: Kind
    var name: String? = nil
    var size: Int? = nil
    var position: Double? = nil
    var loop: Bool? = nil
    var volume: Float? = nil
    var mirror: MirrorState? = nil
    var text: String? = nil
    var grid: [[Int]]? = nil
    /// With play, seek and sync: the moment, on the TV's clock (seconds), at which the song is
    /// at `position`. The TV starts the sound for exactly that moment instead of "when the
    /// message arrives", so the two devices stay a fixed, known distance apart.
    var at: Double? = nil
    /// With clock: the asker's own clock when it asked.
    var t0: Double? = nil
}

/// The iPhone's screen, as Feel TV copies it while both apps are open.
struct MirrorState: Codable, Equatable {
    var track: String
    var isPlaying: Bool
    /// Seconds into the song when sent; while playing, the TV counts on from there.
    var position: Double
    var duration: Double
    var loop: Bool
    /// The three rows of lights.
    var lit: [Int]
    var volume: Float
    /// The card is turned to the note side.
    var flipped: Bool
    /// Words of the note lit so far; nil lights the whole note.
    var litWords: Int?
    /// The frequency grid is open in the display card.
    var showFreq: Bool
    /// The sound plays on the TV (otherwise on the iPhone).
    var soundOnTV: Bool
    /// The iPhone plays through AirPlay (to this TV, as Feel TV asks); nil from older builds.
    var onAirPlay: Bool? = nil
    /// How far the note side is scrolled on the iPhone: 0 top, 1 bottom; nil from older builds.
    var noteScroll: Double? = nil
    /// Which lights are on in each row (bit i is light i); nil from older builds, which fill
    /// each row from the left.
    var masks: [Int]? = nil
    /// The song's film is open on the iPhone (pulled down): Feel TV shows it too. Nil from
    /// older builds.
    var film: Bool? = nil
    /// The goals on the back of the card, and how many times the song has come round; Feel TV
    /// shows the goal like a film's title at the start of each lap. Nil from older builds.
    var goals: [String]? = nil
    var lap: Int? = nil
}

/// One TCP connection carries frames: a 4-byte big-endian length, one type byte, then the payload.
enum TVFrame {
    static let control: UInt8 = 1
    static let chunk: UInt8 = 2
    /// A piece of the song's film (after a `film` message naming it).
    static let film: UInt8 = 3

    static func send(_ message: TVMessage, on c: NWConnection) {
        guard let json = try? JSONEncoder().encode(message) else { return }
        send(type: control, payload: json, on: c)
    }

    static func send(type: UInt8, payload: Data, on c: NWConnection) {
        let length = UInt32(payload.count + 1)
        var frame = Data([UInt8(length >> 24 & 0xff), UInt8(length >> 16 & 0xff),
                          UInt8(length >> 8 & 0xff), UInt8(length & 0xff), type])
        frame.append(payload)
        c.send(content: frame, completion: .contentProcessed { _ in })
    }

    /// Sends a whole file as chunk frames, after a `load` message naming it.
    static func sendFile(_ url: URL, name: String, on c: NWConnection) {
        guard let data = try? Data(contentsOf: url) else { return }
        send(TVMessage(kind: .load, name: name, size: data.count), on: c)
        let size = 64 * 1024
        var offset = 0
        while offset < data.count {
            let end = min(offset + size, data.count)
            send(type: chunk, payload: data.subdata(in: offset..<end), on: c)
            offset = end
        }
    }

    /// Sends a large file a piece at a time, each piece only once the one before has gone out:
    /// the whole file is never in memory, and other messages (the screen, the clock) are never
    /// kept waiting behind it. `keepGoing` is asked before each piece; `done` says whether all
    /// of it went. Call it on the connection's queue: every later piece is read there.
    static func stream(_ handle: FileHandle, type: UInt8, on c: NWConnection, piece: Int = 256 * 1024,
                       keepGoing: @escaping () -> Bool, done: @escaping (Bool) -> Void) {
        guard keepGoing() else { done(false); return }
        let data = (try? handle.read(upToCount: piece)) ?? Data()
        guard !data.isEmpty else { done(true); return }
        let length = UInt32(data.count + 1)
        var frame = Data([UInt8(length >> 24 & 0xff), UInt8(length >> 16 & 0xff),
                          UInt8(length >> 8 & 0xff), UInt8(length & 0xff), type])
        frame.append(data)
        c.send(content: frame, completion: .contentProcessed { error in
            if error != nil { done(false); return }
            stream(handle, type: type, on: c, piece: piece, keepGoing: keepGoing, done: done)
        })
    }

    /// Reads frames one after another until the connection closes.
    static func receive(on c: NWConnection, frame: @escaping (UInt8, Data) -> Void, closed: @escaping () -> Void) {
        c.receive(minimumIncompleteLength: 4, maximumLength: 4) { head, _, _, error in
            guard let head, head.count == 4, error == nil else { closed(); return }
            let b = [UInt8](head)
            let length = Int(b[0]) << 24 | Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
            guard length >= 1 else { closed(); return }
            c.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, _, error in
                guard let body, body.count == length, error == nil else { closed(); return }
                frame(body[body.startIndex], body.dropFirst())
                receive(on: c, frame: frame, closed: closed)
            }
        }
    }
}
