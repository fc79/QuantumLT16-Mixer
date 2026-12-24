// The main output as the icon shows it, and the question asked before turning
// the mixer off.

import DaemonLink
import Foundation
import Observation
import UCNetCore

@MainActor
@Observable
public final class OutputModel {
    public enum Look: Sendable { case stereo, mono, muted, notConnected }

    /// Turning the mixer off would bring the sound back at full level: ask first.
    public enum Question: Equatable, Sendable {
        case turnOffWhileMuted
        case turnOffWithFaderDown
    }

    public let mixer: MixerModel
    public private(set) var question: Question?

    public init(settings: LinkSettings = LinkSettings(), found: @escaping @Sendable (Endpoint) -> Void = { _ in }) {
        mixer = MixerModel(settings: settings, found: found)
        mixer.changed = { [weak self] path in
            guard let self else { return }
            if !self.isConnected || path == Control.mixer.rawValue { self.question = nil }
        }
    }

    public func start() { mixer.start() }
    public func stop() { mixer.stop() }

    // MARK: State

    private var main: MixerChannel { mixer[.main] }

    public var status: LinkStatus { mixer.status }
    public var isConnected: Bool { mixer.isConnected }
    /// Plugged into this Mac; false until known.
    public var isCardPresent: Bool { mixer.isCardPresent }

    /// What is heard: with the mixer off the card keeps mute, mono and fader
    /// but applies none of them.
    public var isMuted: Bool { isMixerOn && main.isOn(.mute) }
    public var isMono: Bool { isMixerOn && main.isOn(.mono) }
    public var isMixerOn: Bool { mixer.isMixerOn }
    /// The main fader, confirmed, in dB.
    var decibels: Double { main.decibels(.volume) }

    public var look: Look {
        if !isConnected { return .notConnected }
        if isMuted { return .muted }
        return isMono ? .mono : .stereo
    }

    // MARK: Commands

    /// Turns the mixer on, or off; before turning it off it may set `question`.
    public func toggleMixer() {
        guard isConnected else { return }
        if isMixerOn {
            if isMuted { question = .turnOffWhileMuted; return }
            if decibels < -0.05 { question = .turnOffWithFaderDown; return }
        }
        mixer.setMixer(on: !isMixerOn)
    }

    public func answer(_ yes: Bool) {
        guard question != nil else { return }
        question = nil
        if yes { mixer.setMixer(on: false) }
    }

    /// The meters run only while somebody can see them.
    public func setVisible(_ visible: Bool) {
        mixer.setVisible(visible)
        if !visible { question = nil }
    }
}
