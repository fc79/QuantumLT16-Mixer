// The main output as the panel shows it: a view of the mixer model, plus the
// question asked before turning the mixer off.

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
    public func reconnect() { mixer.reconnect() }

    // MARK: State

    private var main: MixerChannel { mixer[.main] }

    public var status: LinkStatus { mixer.status }
    public var isConnected: Bool { mixer.isConnected }
    /// The control of the panel whose last change the card did not confirm.
    public var failure: Control? {
        mixer.failure.flatMap { [.volume, .mute, .mono, .mixer].contains($0) ? $0 : nil }
    }
    public var meter: Meter { mixer.panelMeter }

    /// What is heard: with the mixer off the card keeps mute, mono and fader
    /// but applies none of them.
    public var isMuted: Bool { isMixerOn && main.isOn(.mute) }
    public var isMono: Bool { isMixerOn && main.isOn(.mono) }
    public var isMixerOn: Bool { mixer.isMixerOn }
    public var canControlOutput: Bool { mixer.canControl }
    /// Confirmed, in dB.
    public var decibels: Double { main.decibels(.volume) }
    public var isAtUnity: Bool { abs(decibels) < 0.05 }
    /// Where to draw the fader, 0...1.
    public var faderPosition: Float { main.position(.volume) }

    /// Inputs heard directly in the speakers when the mixer is on.
    public var openInputs: Int {
        guard isConnected else { return 0 }
        return (1...16).count { !mixer[.line($0)].isOn(.mute) && mixer[.line($0)].value(.volume) > 0 }
    }

    public var look: Look {
        if !isConnected { return .notConnected }
        if isMuted { return .muted }
        return isMono ? .mono : .stereo
    }

    // MARK: Commands

    public func toggleMute() { mixer.toggle(.main, .mute) }
    public func toggleMono() { mixer.toggle(.main, .mono) }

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

    public func retryLast() { mixer.retryLast() }

    // MARK: Fader

    public func dragFader(to position: Float) { mixer.drag(.main, .volume, to: position) }
    public func endDrag() { mixer.endDrag(.main, .volume) }
    public func nudgeFader(by step: Double) { mixer.nudge(.main, .volume, by: step) }
    /// Back to 0 dB. Upwards it takes a second.
    public func returnToUnity() { if !isAtUnity { mixer.reset(.main, .volume) } }
    /// Stops the return to 0 dB where it is.
    public func holdFader() { mixer.hold(.main, .volume) }

    // MARK: Meter

    /// The meter runs only while somebody can see it.
    public func setPanelVisible(_ visible: Bool) {
        mixer.setVisible(visible, for: .panel)
        if !visible { question = nil }
    }

    public func clearClip() { mixer.clearPanelClip() }
}
