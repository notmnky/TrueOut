import Foundation

/// RBJ Audio EQ Cookbook biquads, shared by the audio path and the graph.
enum EQ {
    struct Coeffs { var b0, b1, b2, a1, a2: Double }

    static func coefficients(_ f: Filter, sampleRate fs: Double) -> Coeffs {
        let freq = min(max(f.freq, 10), fs * 0.49)
        let A = pow(10, f.gain / 40)
        let w0 = 2 * Double.pi * freq / fs
        let cw = cos(w0), sw = sin(w0)
        let alpha = sw / (2 * max(f.q, 0.05))
        var b0, b1, b2, a0, a1, a2: Double
        switch f.kind {
        case .peak:
            b0 = 1 + alpha * A; b1 = -2 * cw; b2 = 1 - alpha * A
            a0 = 1 + alpha / A; a1 = -2 * cw; a2 = 1 - alpha / A
        case .lowShelf:
            let s = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) - (A - 1) * cw + s)
            b1 = 2 * A * ((A - 1) - (A + 1) * cw)
            b2 = A * ((A + 1) - (A - 1) * cw - s)
            a0 = (A + 1) + (A - 1) * cw + s
            a1 = -2 * ((A - 1) + (A + 1) * cw)
            a2 = (A + 1) + (A - 1) * cw - s
        case .highShelf:
            let s = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) + (A - 1) * cw + s)
            b1 = -2 * A * ((A - 1) + (A + 1) * cw)
            b2 = A * ((A + 1) + (A - 1) * cw - s)
            a0 = (A + 1) - (A - 1) * cw + s
            a1 = 2 * ((A - 1) - (A + 1) * cw)
            a2 = (A + 1) - (A - 1) * cw - s
        }
        return Coeffs(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    static func parameters(for profile: Profile, sampleRate: Double) -> TOParams {
        var params = TOParams()
        let filters = Array(profile.filters.prefix(Int(TO_MAX_BANDS)))
        params.count = Int32(filters.count)
        params.preampLin = Float(pow(10, min(profile.preampDB, 0) / 20))
        withUnsafeMutablePointer(to: &params.bq) { tuple in
            tuple.withMemoryRebound(to: TOBiquad.self, capacity: Int(TO_MAX_BANDS)) { bq in
                for (i, f) in filters.enumerated() {
                    let c = coefficients(f, sampleRate: sampleRate)
                    bq[i] = TOBiquad(b0: Float(c.b0), b1: Float(c.b1), b2: Float(c.b2),
                                     a1: Float(c.a1), a2: Float(c.a2))
                }
            }
        }
        return params
    }

    /// Magnitude of the filter chain (without preamp), in dB, at each frequency.
    static func response(_ profile: Profile, at freqs: [Double], sampleRate fs: Double = 48_000) -> [Double] {
        let coeffs = profile.filters.map { coefficients($0, sampleRate: fs) }
        return freqs.map { f in
            let w = 2 * Double.pi * f / fs
            let c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
            var db = 0.0
            for c in coeffs {
                let nr = c.b0 + c.b1 * c1 + c.b2 * c2, ni = -(c.b1 * s1 + c.b2 * s2)
                let dr = 1 + c.a1 * c1 + c.a2 * c2, di = -(c.a1 * s1 + c.a2 * s2)
                db += 10 * log10((nr * nr + ni * ni) / max(dr * dr + di * di, 1e-30))
            }
            return db
        }
    }

    static let graphFrequencies: [Double] = (0..<180).map { i in
        20 * pow(1000, Double(i) / 179)   // 20 Hz ... 20 kHz, log-spaced
    }
}
