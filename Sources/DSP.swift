import Foundation
import os

struct Filter {
    enum Kind { case peak, lowShelf, highShelf }
    var kind: Kind
    var fc, gain, q: Double
}

struct Profile {
    var preamp = 0.0
    var filters: [Filter] = []

    /// Equalizer APO / AutoEq text format.
    static func parse(_ text: String) throws -> Profile {
        var p = Profile()
        for raw in text.components(separatedBy: .newlines) {
            let t = raw.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let head = t.first?.lowercased() else { continue }
            func value(after key: String) -> Double? {
                guard let i = t.firstIndex(where: { $0.caseInsensitiveCompare(key) == .orderedSame }),
                      i + 1 < t.count, let v = Double(t[i + 1]), v.isFinite else { return nil }
                return v
            }
            if head == "preamp:" {
                guard let v = value(after: "Preamp:") else { throw EQError(L("Could not read preamp line: \(raw)", "Preamp satırı okunamadı: \(raw)")) }
                p.preamp = v
            } else if head == "filter" {
                guard let on = t.firstIndex(where: { $0.uppercased() == "ON" }), on + 1 < t.count else { continue }
                let kind: Filter.Kind
                switch t[on + 1].uppercased() {
                case "PK", "PEQ": kind = .peak
                case "LSC", "LS": kind = .lowShelf
                case "HSC", "HS": kind = .highShelf
                default: throw EQError(L("Unsupported filter type: \(raw)", "Desteklenmeyen filtre türü: \(raw)"))
                }
                let q = value(after: "Q") ?? 0.707
                guard let fc = value(after: "Fc"), let gain = value(after: "Gain"), fc > 0, q > 0 else {
                    throw EQError(L("Could not read filter line: \(raw)", "Filtre satırı okunamadı: \(raw)"))
                }
                p.filters.append(Filter(kind: kind, fc: fc, gain: gain, q: q))
            }
        }
        if p.filters.isEmpty { throw EQError(L("The file has no enabled (ON) filters.", "Dosyada açık (ON) filtre yok.")) }
        if p.filters.count > Processor.maxFilters - 1 { throw EQError(L("Too many filters.", "Çok fazla filtre.")) }
        return p
    }
}

struct EQError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    init() {}

    /// RBJ Audio EQ Cookbook.
    init(_ f: Filter, sampleRate: Double) {
        let A = pow(10, f.gain / 40)
        let w = 2 * Double.pi * min(f.fc, sampleRate * 0.49) / sampleRate
        let c = cos(w), alpha = sin(w) / (2 * f.q), s = 2 * A.squareRoot() * alpha
        let b: (Double, Double, Double), a: (Double, Double, Double)
        switch f.kind {
        case .peak:
            b = (1 + alpha * A, -2 * c, 1 - alpha * A)
            a = (1 + alpha / A, -2 * c, 1 - alpha / A)
        case .lowShelf:
            b = (A * ((A + 1) - (A - 1) * c + s), 2 * A * ((A - 1) - (A + 1) * c), A * ((A + 1) - (A - 1) * c - s))
            a = ((A + 1) + (A - 1) * c + s, -2 * ((A - 1) + (A + 1) * c), (A + 1) + (A - 1) * c - s)
        case .highShelf:
            b = (A * ((A + 1) + (A - 1) * c + s), -2 * A * ((A - 1) + (A + 1) * c), A * ((A + 1) + (A - 1) * c - s))
            a = ((A + 1) - (A - 1) * c + s, 2 * ((A - 1) - (A + 1) * c), (A + 1) - (A - 1) * c - s)
        }
        b0 = b.0 / a.0; b1 = b.1 / a.0; b2 = b.2 / a.0; a1 = a.1 / a.0; a2 = a.2 / a.0
    }

    func magnitudeDB(_ f: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * f / sampleRate
        func power(_ x: Double, _ y: Double, _ z: Double) -> Double {
            let re = x + y * cos(w) + z * cos(2 * w), im = y * sin(w) + z * sin(2 * w)
            return re * re + im * im
        }
        return 10 * log10(power(b0, b1, b2) / power(1, a1, a2))
    }
}

/// Profile + bass boost + manual preamp -> coefficients and total preamp.
struct Chain {
    var biquads: [Biquad]
    var preampDB: Double
    var mayClip: Bool

    init(profile: Profile, bass: Double, preamp: Double = 0, sampleRate: Double) {
        var filters = profile.filters
        if bass != 0 { filters.append(Filter(kind: .lowShelf, fc: 100, gain: bass, q: 1)) }
        let list = filters.map { Biquad($0, sampleRate: sampleRate) }
        var peak = 0.0
        let top = min(20_000, sampleRate * 0.49)
        for i in 0...1000 {
            let f = 10 * pow(top / 10, Double(i) / 1000)
            peak = max(peak, list.reduce(0) { $0 + $1.magnitudeDB(f, sampleRate: sampleRate) })
        }
        biquads = list
        // Keep the file's preamp, lower it further if needed (e.g. bass added),
        // then apply the user's own offset on top.
        preampDB = min(profile.preamp, -peak) + preamp
        mayClip = preampDB + peak > 0.05
    }
}

/// Runs on the audio thread without allocating.
final class Processor {
    static let maxFilters = 64
    static let channels = 2

    private struct Shared {
        var count = 0
        var gain = 1.0
        var version = 0
    }

    private let lock = OSAllocatedUnfairLock(initialState: Shared())
    private let pending = UnsafeMutablePointer<Biquad>.allocate(capacity: maxFilters)
    private let active = UnsafeMutablePointer<Biquad>.allocate(capacity: maxFilters)
    private let state = UnsafeMutablePointer<Double>.allocate(capacity: maxFilters * channels * 2)
    private var count = 0
    private var version = 0
    private var gain = 0.0 // starts at 0 for a soft fade-in
    private var targetGain = 1.0

    init() {
        pending.initialize(repeating: Biquad(), count: Self.maxFilters)
        active.initialize(repeating: Biquad(), count: Self.maxFilters)
        state.initialize(repeating: 0, count: Self.maxFilters * Self.channels * 2)
    }

    func update(_ chain: Chain) {
        lock.withLockUnchecked { s in
            s.count = min(chain.biquads.count, Self.maxFilters)
            for i in 0..<s.count { pending[i] = chain.biquads[i] }
            s.gain = pow(10, chain.preampDB / 20)
            s.version += 1
        }
    }

    /// Call only while IO is stopped.
    func reset() {
        state.update(repeating: 0, count: Self.maxFilters * Self.channels * 2)
        gain = 0
    }

    /// Once at the start of each callback.
    func prepare() {
        _ = lock.withLockIfAvailableUnchecked { s in
            guard s.version != version else { return }
            for i in 0..<s.count { active[i] = pending[i] }
            for i in (min(count, s.count) * Self.channels * 2)..<(Self.maxFilters * Self.channels * 2) { state[i] = 0 }
            count = s.count
            targetGain = s.gain
            version = s.version
        }
    }

    func process(_ input: UnsafePointer<Float>, _ output: UnsafeMutablePointer<Float>,
                 frames: Int, inStride: Int, outStride: Int, channel: Int) {
        var g = gain
        for n in 0..<frames {
            g += (targetGain - g) * 0.002
            var x = Double(input[n * inStride]) * g
            if channel < Self.channels {
                for i in 0..<count {
                    let c = active[i]
                    let z = state + (i * Self.channels + channel) * 2
                    let y = c.b0 * x + z[0]
                    z[0] = c.b1 * x - c.a1 * y + z[1]
                    z[1] = c.b2 * x - c.a2 * y
                    x = y
                }
            }
            output[n * outStride] = Float(max(-1, min(1, x)))
        }
    }

    /// Advances preamp smoothing after all channels of a callback are processed.
    func advance(frames: Int) {
        gain = targetGain + (gain - targetGain) * pow(0.998, Double(frames))
    }
}
