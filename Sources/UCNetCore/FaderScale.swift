// Fader position (0...1) <-> dB. Points measured on a Quantum HD 8 by
// https://github.com/jpfaria/quantum-hd8 (MIT, see THIRD_PARTY_NOTICES.md).
// On the LT 16 we measured 0.2, 0.4, 0.5135, 0.6 and 0.735: they agree.
// Above 0 dB the curve has not been checked on the LT 16.

public enum FaderScale {
    /// Position of 0 dB, the standard value.
    public static let unity: Float = 0.735
    public static let minDecibels = -96.0
    public static let maxDecibels = 10.0

    private static let points: [(position: Double, decibels: Double)] = [
        (0.05, -49.48), (0.1, -39.3), (0.15, -35.27), (0.2, -31.32), (0.3, -23.44), (0.4, -15.53),
        (0.5, -8.87), (0.6, -5.1), (0.65, -3.21), (0.7, -1.32), (0.735, 0), (0.75, 0.57), (0.8, 2.45),
        (0.85, 4.34), (0.9, 6.23), (0.95, 8.11), (1, 10),
    ]

    public static func decibels(at position: Float) -> Double {
        let x = Double(position)
        guard x > 0 else { return minDecibels }  // also NaN
        guard x < 1 else { return maxDecibels }
        // Below the first point its segment is extended, down to the floor.
        let i = max(1, points.firstIndex { x <= $0.position } ?? points.count - 1)
        let (a, b) = (points[i - 1], points[i])
        let y = a.decibels + (x - a.position) / (b.position - a.position) * (b.decibels - a.decibels)
        return max(minDecibels, y)
    }

    public static func position(of decibels: Double) -> Float {
        guard decibels > minDecibels else { return 0 }  // also NaN
        guard decibels < maxDecibels else { return 1 }
        if decibels == 0 { return unity }
        let i = max(1, points.firstIndex { decibels <= $0.decibels } ?? points.count - 1)
        let (a, b) = (points[i - 1], points[i])
        let x = a.position + (decibels - a.decibels) / (b.decibels - a.decibels) * (b.position - a.position)
        return Float(max(0, x))
    }
}
