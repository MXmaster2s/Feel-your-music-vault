import Foundation

/// Lyrics with the moment each line is sung: a `.lrc` file with the song's name, beside it in
/// the Music Vault (the format most players and lyric sites use).
///
///     [00:12.40]First line of the song
///     [00:17.05]Second line
///
/// Feel lights every word when it is sung instead of one word per beat, so someone who reads
/// the song (and may not hear it) is on the right word. A line's words share the time until
/// the next line; a file that times each word (`<00:12.90>` before a word) is followed exactly.
enum TimedLyrics {
    /// The file's text, whatever it was saved as (UTF-8, UTF-16 or Latin-1).
    static func decode(_ data: Data) -> String? {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: .isoLatin1)
    }

    /// The words as a note (one line per sung line) and the second each word is sung.
    /// `times` has one entry per word of `text`, in order; empty when the file has no times.
    static func parse(_ lrc: String) -> (text: String, times: [Double]) {
        struct Line { var time: Double; var words: [String]; var wordTimes: [Double?] }
        var lines: [Line] = []
        var shift = 0.0
        for raw in lrc.components(separatedBy: .newlines) {
            var rest = Substring(raw.trimmingCharacters(in: .whitespaces))
            var stamps: [Double] = []
            // Every [..] at the start: a time (a line sung more than once has several), or a
            // tag such as [ar:Artist] or [offset:+250].
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let t = seconds(tag) {
                    stamps.append(t)
                } else if tag.lowercased().hasPrefix("offset:"),
                          let ms = Double(tag.dropFirst(7).trimmingCharacters(in: .whitespaces)) {
                    // A positive offset makes the words come sooner.
                    shift = -ms / 1000
                }
                rest = rest[rest.index(after: close)...]
            }
            guard !stamps.isEmpty else { continue }
            // Words, each with its own time when one stands before it.
            var words: [String] = [], times: [Double?] = []
            var pending: Double?
            for piece in rest.split(whereSeparator: { $0.isWhitespace }) {
                var word = Substring(piece)
                while word.hasPrefix("<"), let close = word.firstIndex(of: ">") {
                    if let t = seconds(word[word.index(after: word.startIndex)..<close]) { pending = t }
                    word = word[word.index(after: close)...]
                }
                // A time may also close a word (<00:13.20> at the end of a line): not a word.
                if let open = word.firstIndex(of: "<"), word.hasSuffix(">") { word = word[..<open] }
                // A leading # would make the line a heading on the note page.
                let clean = word.hasPrefix("#") ? String(word.drop { $0 == "#" }) : String(word)
                guard !clean.isEmpty else { continue }
                words.append(clean)
                times.append(pending)
                pending = nil
            }
            for t in stamps { lines.append(Line(time: t, words: words, wordTimes: times)) }
        }
        lines.sort { $0.time < $1.time }
        guard !lines.isEmpty else { return ("", []) }

        var text: [String] = [], out: [Double] = []
        for (i, line) in lines.enumerated() {
            guard !line.words.isEmpty else {
                // A time with no words is a pause in the singing: a gap on the page.
                if text.last?.isEmpty == false { text.append("") }
                continue
            }
            text.append(line.words.joined(separator: " "))
            // Until the next line begins, at an easy singing pace at most.
            let next = lines[(i + 1)...].first { $0.time > line.time }?.time
            let step = min(next.map { ($0 - line.time) * 0.85 / Double(line.words.count) } ?? 0.45, 0.7)
            var last = line.time
            for (k, own) in line.wordTimes.prefix(line.words.count).enumerated() {
                let t = own ?? max(last, line.time + Double(k) * step)
                last = max(last, t)
                out.append(max(0, last + shift))
            }
        }
        while text.last?.isEmpty == true { text.removeLast() }
        return (text.joined(separator: "\n"), out)
    }

    /// "01:23.45", "1:23" or "01:23:45" (minutes, seconds, hundredths) as seconds.
    private static func seconds(_ tag: Substring) -> Double? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3, let m = Double(parts[0]), m >= 0,
              parts[0].allSatisfy(\.isNumber) else { return nil }
        if parts.count == 2 {
            guard let s = Double(parts[1]) else { return nil }
            return m * 60 + s
        }
        guard let s = Double(parts[1]), let h = Double(parts[2]) else { return nil }
        return m * 60 + s + h / 100
    }
}
