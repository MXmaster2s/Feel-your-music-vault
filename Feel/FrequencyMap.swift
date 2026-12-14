import Accelerate
import AVFoundation

/// Reads a song and measures how loud each of 7 frequency bands is over time, for the
/// GitHub-style grid in the display card. Runs off the main thread.
enum FrequencyMap {
    /// Low to high, in Hz.
    static let bands: [(Float, Float)] = [
        (40, 120), (120, 300), (300, 800), (800, 2000), (2000, 4000), (4000, 8000), (8000, 16000),
    ]

    /// Returns `columns` columns of 7 levels (0 = quiet … 4 = loudest for that band in this song).
    static func compute(url: URL, columns: Int) -> [[Int]] {
        guard let file = try? AVAudioFile(forReading: url) else { return [] }
        let format = file.processingFormat
        let n = 2048
        let total = file.length
        let sr = Float(format.sampleRate)
        guard total > Int64(n * 2),
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)),
              let dft = vDSP.DFT(count: n, direction: .forward, transformType: .complexComplex, ofType: Float.self)
        else { return [] }
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
        let perColumn = 4
        let chans = Int(format.channelCount)
        var energy = Array(repeating: Array(repeating: Float(0), count: bands.count), count: columns)
        var real = [Float](repeating: 0, count: n)
        let imag = [Float](repeating: 0, count: n)
        var outR = [Float](repeating: 0, count: n)
        var outI = [Float](repeating: 0, count: n)

        for c in 0..<columns {
            for k in 0..<perColumn {
                let frac = (Double(c) + (Double(k) + 0.5) / Double(perColumn)) / Double(columns)
                file.framePosition = Int64(Double(total - Int64(n)) * frac)
                do { try file.read(into: buf, frameCount: AVAudioFrameCount(n)) } catch { continue }
                guard Int(buf.frameLength) == n, let ch = buf.floatChannelData else { continue }
                for i in 0..<n {
                    var sum: Float = 0
                    for cc in 0..<chans { sum += ch[cc][i] }
                    real[i] = sum / Float(chans) * window[i]
                }
                dft.transform(inputReal: real, inputImaginary: imag, outputReal: &outR, outputImaginary: &outI)
                for (b, band) in bands.enumerated() {
                    let lo = max(1, Int(band.0 / sr * Float(n)))
                    let hi = min(n / 2, Int(band.1 / sr * Float(n)))
                    guard hi > lo else { continue }
                    var sum: Float = 0
                    for i in lo..<hi { sum += outR[i] * outR[i] + outI[i] * outI[i] }
                    energy[c][b] += sum / Float(hi - lo)
                }
            }
        }

        var grid = Array(repeating: Array(repeating: 0, count: bands.count), count: columns)
        for b in 0..<bands.count {
            let vals = energy.map { log10($0[b] + 1e-9) }
            let sorted = vals.sorted()
            let lo = sorted[Int(Double(sorted.count - 1) * 0.05)]
            let hi = sorted[Int(Double(sorted.count - 1) * 0.98)]
            for c in 0..<columns {
                let t = hi > lo ? (vals[c] - lo) / (hi - lo) : 0
                grid[c][b] = t <= 0.08 ? 0 : min(4, Int(t * 4) + 1)
            }
        }
        return grid
    }

    /// The three rows of lights each follow a part of the sound: the bass (drums' kick, bass
    /// line), the middle (voice, guitars, keys) and the top (cymbals, the air of the song).
    static let lightBands: [(Float, Float)] = [(40, 250), (250, 2000), (2000, 12000)]

    /// How strongly each of the three parts stands out, `rate` times a second, 0…1: the part's
    /// loudness now against its own average over the two seconds around it. A steady sound sits
    /// near the middle; a hit (a kick, a sung word, a cymbal) goes to the top; a gap goes dark.
    static func lightLevels(url: URL, rate: Double) -> [[Float]] {
        guard let file = try? AVAudioFile(forReading: url) else { return [] }
        let format = file.processingFormat
        let sr = Float(format.sampleRate)
        let n = 2048
        let hop = max(1, Int(format.sampleRate / rate))
        let chans = Int(format.channelCount)
        guard file.length > Int64(n), hop <= n,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(hop)),
              let dft = vDSP.DFT(count: n, direction: .forward, transformType: .complexComplex, ofType: Float.self)
        else { return [] }
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
        var ring = [Float](repeating: 0, count: n)
        var real = [Float](repeating: 0, count: n)
        let imag = [Float](repeating: 0, count: n)
        var outR = [Float](repeating: 0, count: n)
        var outI = [Float](repeating: 0, count: n)
        let bins: [(Int, Int)] = lightBands.map { (max(1, Int($0.0 / sr * Float(n))), min(n / 2, Int($0.1 / sr * Float(n)))) }
        var energy = [[Float]](repeating: [], count: lightBands.count)
        while file.framePosition < file.length {
            do { try file.read(into: buf, frameCount: AVAudioFrameCount(hop)) } catch { break }
            let got = Int(buf.frameLength)
            guard got > 0, let ch = buf.floatChannelData else { break }
            // The newest `hop` samples join the end of the 2048 the transform looks at.
            ring.removeFirst(got)
            for i in 0..<got {
                var sum: Float = 0
                for c in 0..<chans { sum += ch[c][i] }
                ring.append(sum / Float(max(chans, 1)))
            }
            vDSP.multiply(ring, window, result: &real)
            dft.transform(inputReal: real, inputImaginary: imag, outputReal: &outR, outputImaginary: &outI)
            for (b, r) in bins.enumerated() where r.1 > r.0 {
                var sum: Float = 0
                for i in r.0..<r.1 { sum += outR[i] * outR[i] + outI[i] * outI[i] }
                energy[b].append((sum / Float(r.1 - r.0)).squareRoot())
            }
        }
        return energy.map { standOut($0, rate: rate) }
    }

    /// Each value against the average of the two seconds around it (see `lightLevels`).
    static func standOut(_ e: [Float], rate: Double) -> [Float] {
        guard !e.isEmpty else { return [] }
        let half = max(1, Int(rate))
        var sums = [Float](repeating: 0, count: e.count + 1)
        for i in 0..<e.count { sums[i + 1] = sums[i] + e[i] }
        let loud = e.sorted()[Int(Double(e.count - 1) * 0.95)]
        guard loud > 0 else { return [Float](repeating: 0, count: e.count) }
        return e.indices.map { i in
            let a = max(0, i - half), b = min(e.count, i + half + 1)
            let avg = (sums[b] - sums[a]) / Float(b - a)
            // Far below the song's loud parts: silence, whatever the average says.
            guard e[i] > loud * 0.04 else { return 0 }
            let lo = avg * 0.6, hi = avg * 1.5 + loud * 0.03
            return min(max((e[i] - lo) / (hi - lo), 0), 1)
        }
    }

    /// The song's loudness (RMS of the mono mix, 0…1) `rate` times a second, for the beat lights.
    static func envelope(url: URL, rate: Double) -> [Float] {
        guard let file = try? AVAudioFile(forReading: url) else { return [] }
        let format = file.processingFormat
        let hop = max(1, Int(format.sampleRate / rate))
        let chunk = hop * 200
        let chans = Int(format.channelCount)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk)) else { return [] }
        var out: [Float] = []
        out.reserveCapacity(Int(Double(file.length) / Double(hop)) + 1)
        var mono = [Float](repeating: 0, count: chunk)
        while file.framePosition < file.length {
            do { try file.read(into: buf, frameCount: AVAudioFrameCount(chunk)) } catch { break }
            let n = Int(buf.frameLength)
            guard n > 0, let ch = buf.floatChannelData else { break }
            mono.withUnsafeMutableBufferPointer { m in
                for i in 0..<n { m[i] = ch[0][i] }
                for c in 1..<max(chans, 1) {
                    for i in 0..<n { m[i] += ch[c][i] }
                }
            }
            let scale = 1 / Float(max(chans, 1))
            var start = 0
            while start + hop <= n {
                let rms = vDSP.rootMeanSquare(mono[start..<start + hop]) * scale
                out.append(rms)
                start += hop
            }
        }
        // Scaled per song so its loud parts sit near 0.45, about what AVAudioPlayer's meter read,
        // so the beat test (louder than the running average, and above 0.12) behaves as before.
        guard !out.isEmpty else { return out }
        let loud = out.sorted()[Int(Double(out.count - 1) * 0.95)]
        return loud > 0 ? out.map { min($0 * 0.45 / loud, 1) } : out
    }
}
