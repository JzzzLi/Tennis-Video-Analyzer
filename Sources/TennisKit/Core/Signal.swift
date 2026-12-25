import Foundation

/// Signal-processing primitives written from scratch: gap filling, outlier rejection,
/// zero-lag Butterworth low-pass filtering, differentiation and peak picking.
/// NaN marks a missing sample throughout.
public enum Signal {

    // MARK: Gap filling

    /// Linearly interpolate interior NaN gaps that are at most `maxGap` samples long.
    public static func fillGaps(_ x: [Double], maxGap: Int) -> [Double] {
        var y = x
        let n = x.count
        var i = 0
        while i < n {
            if y[i].isFinite { i += 1; continue }
            let start = i
            while i < n && !y[i].isFinite { i += 1 }
            let end = i
            let gap = end - start
            guard start > 0, end < n, gap <= maxGap else { continue }
            let a = y[start - 1], b = y[end]
            for k in start..<end {
                let t = Double(k - start + 1) / Double(gap + 1)
                y[k] = a + (b - a) * t
            }
        }
        return y
    }

    // MARK: Butterworth low-pass (zero phase)

    /// Zero-phase low-pass filter: a 2nd-order Butterworth applied forward and backward
    /// (4th order overall, no lag), as is standard in biomechanics (Winter, 2009).
    /// Each finite run of samples is filtered independently; NaN gaps are preserved.
    public static func lowPass(_ x: [Double], cutoff: Double, sampleRate: Double) -> [Double] {
        guard sampleRate > 0, cutoff > 0 else { return x }
        let fc = min(cutoff, 0.4 * sampleRate)
        var out = x
        for run in finiteRuns(x) {
            let segment = Array(x[run])
            if segment.count < 5 {
                // Too short to filter meaningfully: light moving average instead.
                let sm = movingAverage(segment, halfWindow: 1)
                for (k, v) in sm.enumerated() { out[run.lowerBound + k] = v }
                continue
            }
            let filtered = filtfilt(segment, cutoff: fc, sampleRate: sampleRate)
            for (k, v) in filtered.enumerated() { out[run.lowerBound + k] = v }
        }
        return out
    }

    /// Ranges of consecutive finite samples.
    public static func finiteRuns(_ x: [Double]) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var i = 0
        while i < x.count {
            if !x[i].isFinite { i += 1; continue }
            let s = i
            while i < x.count && x[i].isFinite { i += 1 }
            runs.append(s..<i)
        }
        return runs
    }

    private static func filtfilt(_ x: [Double], cutoff: Double, sampleRate: Double) -> [Double] {
        // Odd reflection padding (like scipy.signal.filtfilt) to suppress edge transients.
        let pad = min(x.count - 1, 18)
        var padded: [Double] = []
        padded.reserveCapacity(x.count + 2 * pad)
        let first = x[0], last = x[x.count - 1]
        for k in stride(from: pad, through: 1, by: -1) { padded.append(2 * first - x[k]) }
        padded.append(contentsOf: x)
        for k in 1...max(1, pad) where pad > 0 { padded.append(2 * last - x[x.count - 1 - k]) }

        // Correction factor so the two passes together have the requested −3 dB cutoff.
        let correction = pow(pow(2.0, 0.5) - 1, 0.25)  // 0.802
        var y = butter2(padded, cutoff: cutoff, sampleRate: sampleRate, correction: correction)
        y.reverse()
        y = butter2(y, cutoff: cutoff, sampleRate: sampleRate, correction: correction)
        y.reverse()
        return Array(y[pad..<(pad + x.count)])
    }

    /// One pass of a 2nd-order Butterworth low-pass (bilinear transform).
    private static func butter2(_ x: [Double], cutoff: Double, sampleRate: Double, correction: Double) -> [Double] {
        let wc = tan(Double.pi * cutoff / sampleRate) / correction
        let k1 = 2.0.squareRoot() * wc
        let k2 = wc * wc
        let a0 = k2 / (1 + k1 + k2)
        let a1 = 2 * a0
        let a2 = a0
        let k3 = 2 * a0 / k2
        let b1 = -2 * a0 + k3
        let b2 = 1 - 2 * a0 - k3
        var y = [Double](repeating: 0, count: x.count)
        guard !x.isEmpty else { return y }
        var x1 = x[0], x2 = x[0], y1 = x[0], y2 = x[0]  // start in steady state
        for n in 0..<x.count {
            let v = a0 * x[n] + a1 * x1 + a2 * x2 + b1 * y1 + b2 * y2
            y[n] = v
            x2 = x1; x1 = x[n]; y2 = y1; y1 = v
        }
        return y
    }

    // MARK: Simple smoothing

    public static func movingAverage(_ x: [Double], halfWindow k: Int) -> [Double] {
        guard k > 0 else { return x }
        var y = x
        for i in x.indices where x[i].isFinite {
            var s = 0.0, n = 0.0
            for j in max(0, i - k)...min(x.count - 1, i + k) where x[j].isFinite { s += x[j]; n += 1 }
            y[i] = s / n
        }
        return y
    }

    /// Running median (robust smoothing), ignores NaN.
    public static func runningMedian(_ x: [Double], halfWindow k: Int) -> [Double] {
        var y = [Double](repeating: .nan, count: x.count)
        var buf: [Double] = []
        for i in x.indices {
            buf.removeAll(keepingCapacity: true)
            for j in max(0, i - k)...min(x.count - 1, i + k) where x[j].isFinite { buf.append(x[j]) }
            if !buf.isEmpty {
                buf.sort()
                y[i] = buf.count % 2 == 1 ? buf[buf.count / 2] : 0.5 * (buf[buf.count / 2 - 1] + buf[buf.count / 2])
            }
        }
        return y
    }

    /// Running percentile (e.g. 80th) — handy for robust "upper envelope" scale estimates.
    public static func runningPercentile(_ x: [Double], halfWindow k: Int, percentile p: Double) -> [Double] {
        var y = [Double](repeating: .nan, count: x.count)
        var buf: [Double] = []
        for i in x.indices {
            buf.removeAll(keepingCapacity: true)
            for j in max(0, i - k)...min(x.count - 1, i + k) where x[j].isFinite { buf.append(x[j]) }
            if let v = Stats.percentile(buf, p) { y[i] = v }
        }
        return y
    }

    // MARK: Differentiation

    /// Central-difference derivative using the actual timestamps.
    public static func derivative(_ x: [Double], times t: [Double]) -> [Double] {
        let n = x.count
        var d = [Double](repeating: .nan, count: n)
        guard n >= 2 else { return d }
        for i in 0..<n where x[i].isFinite {
            let i0 = (i > 0 && x[i - 1].isFinite) ? i - 1 : i
            let i1 = (i < n - 1 && x[i + 1].isFinite) ? i + 1 : i
            guard i0 != i1 else { continue }
            let dt = t[i1] - t[i0]
            if dt > 1e-9 { d[i] = (x[i1] - x[i0]) / dt }
        }
        return d
    }

    // MARK: Peaks

    /// Local maxima above `minHeight`, with non-maximum suppression within `minDistance` samples.
    public static func findPeaks(_ x: [Double], minHeight: Double, minDistance: Int) -> [Int] {
        let n = x.count
        var candidates: [Int] = []
        for i in 0..<n where x[i].isFinite && x[i] >= minHeight {
            let l = i > 0 ? x[i - 1] : -Double.infinity
            let r = i < n - 1 ? x[i + 1] : -Double.infinity
            let leftOK = !l.isFinite || x[i] > l
            let rightOK = !r.isFinite || x[i] >= r
            if leftOK && rightOK { candidates.append(i) }
        }
        let byHeight = candidates.sorted { x[$0] > x[$1] }
        var kept: [Int] = []
        for i in byHeight where kept.allSatisfy({ abs($0 - i) >= minDistance }) { kept.append(i) }
        return kept.sorted()
    }

    /// Topographic prominence of a peak, searching at most `window` samples each side.
    public static func prominence(_ x: [Double], peak p: Int, window: Int) -> Double {
        let h = x[p]
        var leftMin = h
        var i = p - 1
        while i >= max(0, p - window) {
            if x[i].isFinite {
                if x[i] > h { break }
                leftMin = min(leftMin, x[i])
            }
            i -= 1
        }
        var rightMin = h
        i = p + 1
        while i <= min(x.count - 1, p + window) {
            if x[i].isFinite {
                if x[i] > h { break }
                rightMin = min(rightMin, x[i])
            }
            i += 1
        }
        return h - max(leftMin, rightMin)
    }

    /// Resample a series to at most `maxPoints` (keeps the local maximum of each bucket so peaks survive).
    public static func downsample(times: [Double], values: [Double], maxPoints: Int) -> [TimeValue] {
        guard !times.isEmpty else { return [] }
        let bucket = max(1, Int((Double(times.count) / Double(maxPoints)).rounded(.up)))
        var out: [TimeValue] = []
        var i = 0
        while i < times.count {
            let end = min(times.count, i + bucket)
            if let k = Stats.argMax(values, in: i..<end) {
                out.append(TimeValue(t: times[k], v: values[k]))
            }
            i = end
        }
        return out
    }
}

/// A (time, value) sample used for charts.
public struct TimeValue: Codable, Hashable, Sendable {
    public var t: Double
    public var v: Double
    public init(t: Double, v: Double) { self.t = t; self.v = v }
}
