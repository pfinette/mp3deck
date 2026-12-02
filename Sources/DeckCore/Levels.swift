import Foundation

/// 0 VU sits at −10 dBFS RMS, so loud modern masters swing the needles around zero.
public let vuReferenceDBFS: Float = -10

/// Where a level in VU falls on the scale, from 0 (−20 VU) to 1 (+3 VU). The scale is linear in
/// amplitude, which crowds the low end, as on a real VU meter.
public func vuPosition(_ vu: Float) -> Float {
    let lo: Float = 0.1, hi = powf(10, 3 / 20)
    return min(max((powf(10, vu / 20) - lo) / (hi - lo), 0), 1)
}

/// Where an RMS amplitude puts a VU needle, 0…1.
public func needleTarget(rms: Float) -> Float {
    rms > 1e-6 ? vuPosition(20 * log10f(rms) - vuReferenceDBFS) : 0
}

/// RMS and peak per channel of interleaved or planar samples. Mono feeds both meters, and
/// channels past the second fold into the right one.
public func levels(channels: [UnsafeBufferPointer<Float>]) -> (rms: [Float], peak: [Float]) {
    var sum: [Float] = [0, 0], peak: [Float] = [0, 0], count: [Int] = [0, 0]
    for (c, samples) in channels.enumerated() {
        let ch = min(c, 1)
        for s in samples {
            let v = abs(s)
            sum[ch] += v * v
            peak[ch] = max(peak[ch], v)
        }
        count[ch] += samples.count
    }
    if channels.count == 1 { sum[1] = sum[0]; peak[1] = peak[0]; count[1] = count[0] }
    let rms = [0, 1].map { count[$0] > 0 ? (sum[$0] / Float(count[$0])).squareRoot() : 0 }
    return (rms, peak)
}

/// Collects the RMS of every 50 ms of mono samples, for the waveform overview.
public struct Windows: Sendable {
    /// Windows per second.
    public static let rate = 20
    private let size: Int
    private var n = 0
    private var sum: Float = 0
    public private(set) var values: [Float] = []

    public init(sampleRate: Double) { size = max(Int(sampleRate) / Windows.rate, 1) }

    public mutating func push(_ v: Float) {
        sum += v * v
        n += 1
        if n == size {
            values.append((sum / Float(n)).squareRoot())
            n = 0
            sum = 0
        }
    }

    /// Takes the finished windows, leaving the partial one in place.
    public mutating func drain() -> [Float] {
        defer { values = [] }
        return values
    }

    /// The last partial window, if any.
    public mutating func finish() -> [Float] {
        if n > 0 { values.append((sum / Float(n)).squareRoot()); n = 0; sum = 0 }
        return drain()
    }
}
