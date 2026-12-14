import Accelerate
import Foundation

/// Finds a few seconds of sound heard by the microphone inside the song they came from.
///
/// The song as the file holds it and the song as the microphone hears it (out of a speaker,
/// across a room) look nothing alike sample for sample, but their timing is the same. A
/// cross-correlation slides one over the other and scores every shift; the true shift scores
/// far above the rest. Done in the frequency domain (one transform each, a multiply, one
/// transform back) with every frequency weighted nearly equally (the "phase transform"), so a
/// boomy speaker or an echoing room does not smear the peak.
enum DelayMath {
    /// The rate both sounds are brought to before comparing: speech-band sound is plenty to
    /// time by, and a sample is an eighth of a millisecond.
    static let rate: Double = 8000

    struct Found {
        /// `heard[0]` sits at `song[offset]`.
        var offset: Int
        /// How far the best shift stands above the rest (its score over the typical score):
        /// about 4 for noise, 10 and up for a sound really found.
        var clarity: Float
    }

    /// Where `heard` sits inside `song`, looking only at shifts `range` (in samples of `song`).
    static func locate(_ heard: [Float], in song: [Float], range: ClosedRange<Int>) -> Found? {
        guard heard.count >= 1024, song.count >= heard.count else { return nil }
        let lo = max(range.lowerBound, 0), hi = min(range.upperBound, song.count - heard.count)
        guard hi > lo else { return nil }
        var n = 1
        while n < song.count + heard.count { n <<= 1 }
        guard let forward = vDSP.DFT(count: n, direction: .forward, transformType: .complexComplex, ofType: Float.self),
              let inverse = vDSP.DFT(count: n, direction: .inverse, transformType: .complexComplex, ofType: Float.self)
        else { return nil }
        let zeros = [Float](repeating: 0, count: n)
        func spectrum(_ x: [Float]) -> (re: [Float], im: [Float]) {
            // The steady part (the microphone's hum, a DC offset) says nothing about timing.
            let mean = vDSP.mean(x)
            var padded = [Float](repeating: 0, count: n)
            for i in 0..<x.count { padded[i] = x[i] - mean }
            var re = [Float](repeating: 0, count: n), im = [Float](repeating: 0, count: n)
            forward.transform(inputReal: padded, inputImaginary: zeros, outputReal: &re, outputImaginary: &im)
            return (re, im)
        }
        let s = spectrum(song), h = spectrum(heard)
        // song × conj(heard), each frequency scaled towards equal weight, and only the band a
        // small speaker and a phone's microphone both carry well (150 Hz to 3.4 kHz).
        var cr = [Float](repeating: 0, count: n), ci = [Float](repeating: 0, count: n)
        let binLo = Int(150 / rate * Double(n)), binHi = Int(3400 / rate * Double(n))
        var level: Float = 0
        for k in binLo...binHi {
            let re = s.re[k] * h.re[k] + s.im[k] * h.im[k]
            let im = s.im[k] * h.re[k] - s.re[k] * h.im[k]
            level += (re * re + im * im).squareRoot()
        }
        level /= Float(binHi - binLo + 1)
        guard level > 0 else { return nil }
        for k in binLo...binHi {
            let re = s.re[k] * h.re[k] + s.im[k] * h.im[k]
            let im = s.im[k] * h.re[k] - s.re[k] * h.im[k]
            // Fully equal weights would let frequencies with no sound in them (noise only)
            // count as much as the music: the 0.8 power keeps a little of the loudness.
            let w = 1 / (pow((re * re + im * im).squareRoot(), 0.8) + pow(level, 0.8) * 0.02)
            cr[k] = re * w; ci[k] = im * w
            // The mirror half, so the result comes out real.
            cr[n - k] = cr[k]; ci[n - k] = -ci[k]
        }
        var out = [Float](repeating: 0, count: n), outI = [Float](repeating: 0, count: n)
        inverse.transform(inputReal: cr, inputImaginary: ci, outputReal: &out, outputImaginary: &outI)
        var best = lo
        for k in lo...hi where out[k] > out[best] { best = k }
        // The typical score across the shifts looked at.
        let spread = vDSP.rootMeanSquare(Array(out[lo...hi]))
        guard spread > 0 else { return nil }
        return Found(offset: best, clarity: out[best] / spread)
    }

    /// Brings sound from `from` Hz down to `rate`: averaged over each new sample's stretch
    /// (which also removes what the lower rate cannot carry), then read off in between.
    static func resample(_ x: [Float], from: Double) -> [Float] {
        guard from > 0, !x.isEmpty else { return [] }
        if abs(from - rate) < 1 { return x }
        // A running sum makes each stretch's average one subtraction.
        var sums = [Double](repeating: 0, count: x.count + 1)
        for i in 0..<x.count { sums[i + 1] = sums[i] + Double(x[i]) }
        let step = from / rate
        let count = Int(Double(x.count) / step)
        func sum(to t: Double) -> Double {
            let c = min(max(t, 0), Double(x.count))
            let i = min(Int(c), x.count - 1)
            return sums[i] + (c - Double(i)) * Double(x[i])
        }
        return (0..<count).map { j in
            let a = Double(j) * step
            return Float((sum(to: a + step) - sum(to: a)) / step)
        }
    }
}
