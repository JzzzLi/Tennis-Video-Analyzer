import Foundation

/// Small, dependency-free statistics helpers. NaN / infinite values are ignored everywhere.
public enum Stats {
    public static func finite(_ a: [Double]) -> [Double] { a.filter { $0.isFinite } }

    public static func mean(_ a: [Double]) -> Double? {
        let f = finite(a)
        guard !f.isEmpty else { return nil }
        return f.reduce(0, +) / Double(f.count)
    }

    public static func median(_ a: [Double]) -> Double? { percentile(a, 50) }

    /// Linear-interpolated percentile, `p` in 0...100.
    public static func percentile(_ a: [Double], _ p: Double) -> Double? {
        let f = finite(a).sorted()
        guard !f.isEmpty else { return nil }
        if f.count == 1 { return f[0] }
        let rank = Swift.max(0, Swift.min(1, p / 100)) * Double(f.count - 1)
        let lo = Int(rank.rounded(.down)), hi = Swift.min(lo + 1, f.count - 1)
        let t = rank - Double(lo)
        return f[lo] + (f[hi] - f[lo]) * t
    }

    public static func standardDeviation(_ a: [Double]) -> Double? {
        let f = finite(a)
        guard f.count >= 2, let m = mean(f) else { return nil }
        let v = f.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(f.count - 1)
        return v.squareRoot()
    }

    /// Median absolute deviation scaled to be a consistent estimator of sigma.
    public static func robustSigma(_ a: [Double]) -> Double? {
        guard let m = median(a) else { return nil }
        guard let mad = median(finite(a).map { abs($0 - m) }) else { return nil }
        return 1.4826 * mad
    }

    public static func max(_ a: [Double]) -> Double? { finite(a).max() }
    public static func min(_ a: [Double]) -> Double? { finite(a).min() }

    /// Index of the maximum finite value in `range`.
    public static func argMax(_ a: [Double], in range: Range<Int>) -> Int? {
        var best: Int? = nil
        for i in range where i >= 0 && i < a.count && a[i].isFinite {
            if best == nil || a[i] > a[best!] { best = i }
        }
        return best
    }

    /// Index of the minimum finite value in `range`.
    public static func argMin(_ a: [Double], in range: Range<Int>) -> Int? {
        var best: Int? = nil
        for i in range where i >= 0 && i < a.count && a[i].isFinite {
            if best == nil || a[i] < a[best!] { best = i }
        }
        return best
    }

    /// Ordinary least squares fit y = a + b·x. Returns (a, b).
    public static func linearFit(x: [Double], y: [Double]) -> (intercept: Double, slope: Double)? {
        var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0, n = 0.0
        for (xi, yi) in zip(x, y) where xi.isFinite && yi.isFinite {
            sx += xi; sy += yi; sxx += xi * xi; sxy += xi * yi; n += 1
        }
        guard n >= 2 else { return nil }
        let d = n * sxx - sx * sx
        guard abs(d) > 1e-12 else { return nil }
        let b = (n * sxy - sx * sy) / d
        return ((sy - b * sx) / n, b)
    }
}

extension Comparable {
    @inlinable public func clamped(to r: ClosedRange<Self>) -> Self { Swift.min(Swift.max(self, r.lowerBound), r.upperBound) }
}

extension Array where Element == Double {
    /// Value at `i` or NaN when out of range.
    @inlinable public func at(_ i: Int) -> Double { (i >= 0 && i < count) ? self[i] : .nan }
}

/// Deterministic pseudo-random generator (SplitMix64) so synthetic data and tests are reproducible.
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    /// Uniform in [0, 1).
    public mutating func uniform() -> Double { Double(next() >> 11) / Double(1 << 53) }
    /// Standard normal via Box–Muller.
    public mutating func gaussian() -> Double {
        let u1 = Swift.max(uniform(), 1e-12), u2 = uniform()
        return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
}
