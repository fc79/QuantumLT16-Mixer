// How the peak meter moves: up at once, down gradually, with the highest peak
// held for a while and a clip warning that stays until cleared.

import Foundation
import UCNetCore

public struct Meter: Equatable, Sendable {
    public struct Channel: Equatable, Sendable {
        public internal(set) var level = Meter.floor
        public internal(set) var held = Meter.floor
        var heldAt: TimeInterval = 0
    }

    public struct Style: Equatable, Sendable {
        /// dB per second.
        public var fall: Double
        public var holdsPeak: Bool

        public init(fall: Double = 40, holdsPeak: Bool = true) {
            self.fall = fall
            self.holdsPeak = holdsPeak
        }
    }

    public static let floor = -60.0
    static let hold: TimeInterval = 1.5

    public private(set) var left = Channel()
    public private(set) var right = Channel()
    public private(set) var hasClipped = false
    private var last: TimeInterval?

    public init() {}

    /// The highest held peak, nil in silence.
    public var peak: Double? {
        let peak = max(left.held, right.held)
        return peak > Self.floor ? peak : nil
    }

    /// `peaks` nil: nothing received, as silence.
    public mutating func update(_ peaks: StereoPeaks?, at now: TimeInterval, style: Style = Style()) {
        let elapsed = max(0, now - (last ?? now))
        last = now
        for (path, value) in [(\Meter.left, peaks?.left), (\Meter.right, peaks?.right)] {
            let decibels = value.map { $0 > 0 ? 20 * log10(Double($0)) : Self.floor } ?? Self.floor
            if decibels >= -0.001 { hasClipped = true }
            var channel = self[keyPath: path]
            channel.level = max(Self.floor, min(0, decibels), channel.level - style.fall * elapsed)
            if !style.holdsPeak || channel.level >= channel.held || now - channel.heldAt > Self.hold {
                channel.held = channel.level
                channel.heldAt = now
            }
            self[keyPath: path] = channel
        }
    }

    /// The card itself says that the channel clipped.
    mutating func markClip() { hasClipped = true }
    public mutating func clearClip() { hasClipped = false }

    /// Whether the two would be drawn the same.
    func looksLike(_ other: Meter) -> Bool {
        left.level == other.left.level && left.held == other.left.held && right.level == other.right.level
            && right.held == other.right.held && hasClipped == other.hasClipped
    }
}
