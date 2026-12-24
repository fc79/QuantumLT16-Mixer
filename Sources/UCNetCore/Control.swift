// The parameters of the LT 16 mixer the app can write. SAFETY: this closed list
// is what keeps the app from touching anything else on the card. A `Control`
// cannot be made from an arbitrary path. Never add preset, reset, firmware or
// `global/msdEnabled` (the card's USB drive).

public enum Channel: Hashable, Sendable {
    /// 1...16 analog inputs, 17...24 USB returns, 25...26 virtual returns.
    case line(Int)
    /// 1...3 Out 3/4, 5/6, 7/8; 4 loopback.
    case output(Int)
    case main

    public static let lineCount = 26
    public static let outputCount = 4
    public static let lines = (1...lineCount).map(Channel.line)
    public static let outputs = (1...outputCount).map(Channel.output)
    public static let all = lines + outputs + [.main]

    public var path: String {
        switch self {
        case .line(let n): "line/ch\(n)"
        case .output(let n): "aux/ch\(n)"
        case .main: "main/ch1"
        }
    }
}

public enum Field: String, CaseIterable, Sendable {
    case volume, mute, solo, pan, mono, link
    /// Width of a linked pair.
    case width = "stereopan"
    /// Levels sent to the four outputs.
    case send1 = "aux1", send2 = "aux2", send3 = "aux3", send4 = "aux4"
    case name = "username", icon = "icon_id", color

    public enum Kind: Sendable { case number, text, color }

    public var kind: Kind {
        switch self {
        case .name, .icon: .text
        case .color: .color
        default: .number
        }
    }

    /// On the fader scale, in dB.
    public var isLevel: Bool { self == .volume || Self.sends.contains(self) }

    public static let sends: [Field] = [.send1, .send2, .send3, .send4]

    static func of(_ channel: Channel) -> [Field] {
        if case .line = channel { return allCases.filter { $0 != .mono } }
        return [.volume, .mute, .mono, .name, .icon, .color]
    }
}

public struct Control: Hashable, Sendable {
    /// The path in the daemon's tree.
    public let rawValue: String
    /// Nil for the mixer switch.
    public let channel: Channel?
    public let field: Field?

    public var kind: Field.Kind { field?.kind ?? .number }

    private init(checked channel: Channel, _ field: Field) {
        rawValue = "\(channel.path)/\(field.rawValue)"
        self.channel = channel
        self.field = field
    }

    private init() {
        rawValue = "global/mixerMode"
        channel = nil
        field = nil
    }

    public static let mixer = Control()
    /// Of the main output.
    public static let volume = Control(checked: .main, .volume)
    public static let mute = Control(checked: .main, .mute)
    public static let mono = Control(checked: .main, .mono)

    public static let all: [Control] = [mixer] + Channel.all.flatMap { channel in
        Field.of(channel).map { Control(checked: channel, $0) }
    }
    private static let byPath = Dictionary(uniqueKeysWithValues: all.map { ($0.rawValue, $0) })

    /// Nil unless the path is in the list.
    public init?(rawValue: String) {
        guard let known = Self.byPath[rawValue] else { return nil }
        self = known
    }

    /// Nil when the channel has no such parameter.
    public init?(_ channel: Channel, _ field: Field) {
        self.init(rawValue: "\(channel.path)/\(field.rawValue)")
    }
}
