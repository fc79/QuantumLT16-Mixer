// The panel, as approved in docs/mockup/index.html.

import AppKit
import DaemonLink
import OutputModel
import SwiftUI
import UCNetCore

struct PanelView: View {
    let model: OutputModel
    let login: LoginItem
    var openMixer: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            HStack(spacing: 10) {
                SwitchButton(title: "Muto", look: .muted, isOn: model.isMuted, color: .muteRed,
                             isConnected: model.isConnected, isEnabled: model.canControlOutput) { model.toggleMute() }
                SwitchButton(title: "Mono", look: .mono, isOn: model.isMono, color: .switchBlue,
                             isConnected: model.isConnected, isEnabled: model.canControlOutput) { model.toggleMono() }
            }
            if model.isConnected && !model.isMixerOn {
                Text("A mixer spento muto, mono e fader non agiscono.").font(.callout).foregroundStyle(Color.soft)
            }
            Divider()
            HStack(alignment: .top, spacing: 0) {
                FaderColumn(model: model).frame(maxWidth: .infinity, alignment: .leading)
                Divider().padding(.trailing, 18)
                MeterColumn(model: model).frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            mixer
            Button(action: openMixer) { Text("Apri il mixer: ingressi e uscite").frame(maxWidth: .infinity) }.controlSize(.large)
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 340)
        .disabled(model.question != nil)
        // The controls keep their colors while another app is active.
        .environment(\.appearsActive, true)
        // VoiceOver would not notice the message that appears above.
        .onChange(of: model.failureText) { _, text in
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
        .overlay { if let question = model.question { QuestionCard(question: question, answer: model.answer) } }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: "Quantum").font(.title2.weight(.bold))
            HStack(spacing: 8) {
                Image(nsImage: OutputIcon.image(for: model.look, width: 20)).accessibilityHidden(true)
                Text(model.statusText).font(.system(size: 14, weight: isCalm ? .regular : .semibold))
            }
            .foregroundStyle(isCalm ? Color.soft : .primary)
            if let help = model.statusHelp {
                MessageBox(title: nil, text: help, action: model.canReconnect ? { model.reconnect() } : nil)
            } else if let failure = model.failureText {
                MessageBox(title: "La scheda non ha confermato", text: failure) { model.retryLast() }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle("Apri all'accesso", isOn: Binding(
                    get: { login.state == .on || login.state == .needsApproval }, set: { _ in login.toggle() }))
                    .toggleStyle(.checkbox)
                    .disabled(login.state == .notInstalled)
                Spacer()
                Button("Esci") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
            }
            if login.state == .notInstalled {
                note("Per attivarlo sposta prima l'app nella cartella Applicazioni.")
            } else if login.state == .needsApproval {
                note("Manca il tuo permesso nelle Impostazioni di Sistema.")
                Button("Apri Impostazioni") { login.openSettings() }
            } else if login.hasFailed {
                note("macOS non ha accettato la modifica. Riprova.")
            }
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.callout).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
    }

    private var isCalm: Bool { model.look == .stereo || model.status == .searching }

    private var mixer: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Mixer").font(.system(size: 14, weight: .semibold))
                Text(model.mixerText)
                    .font(.callout)
                    .foregroundStyle(warnsAboutInputs ? Color.warning : Color.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Toggle("Mixer", isOn: Binding(get: { model.isMixerOn }, set: { _ in model.toggleMixer() }))
                .toggleStyle(.switch).controlSize(.large).labelsHidden().tint(.switchBlue)
                .disabled(!model.isConnected)
                .accessibilityHint(model.mixerText)
        }
    }

    private var warnsAboutInputs: Bool { model.isMixerOn && model.openInputs > 0 }
}

extension Color {
    static let muteRed = Color(light: 0xC42B26, dark: 0xC42B26)
    static let switchBlue = Color(light: 0x0A62D0, dark: 0x0A62D0)
    static let faderBlue = Color(light: 0x0A62D0, dark: 0x2F7DE8)
    /// Secondary text; the system one is too pale on the panel.
    static let soft = Color(light: 0x55565B, dark: 0xB9BAC0)
    static let redText = Color(light: 0xB3221D, dark: 0xFF8F88)
    static let warning = Color(light: 0x8A4B00, dark: 0xFFBF66)
    static let edge = Color(light: 0x85868D, dark: 0x85868D)
    static let control = Color(light: 0xFFFFFF, dark: 0x47484D)

    init(light: Int, dark: Int) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

/// Muto / Mono: large, with the state written inside.
private struct SwitchButton: View {
    let title: LocalizedStringKey
    let look: OutputModel.Look
    let isOn: Bool
    let color: Color
    let isConnected: Bool
    let isEnabled: Bool
    let action: () -> Void

    private var state: LocalizedStringKey {
        !isConnected ? "—" : !isEnabled ? "Non agisce" : isOn ? "Acceso" : "Spento"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        Button(action: action) {
            HStack(spacing: 10) {
                Image(nsImage: OutputIcon.image(for: look, width: 26))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold))
                    Text(state).font(.callout).foregroundStyle(isOn ? Color.white : .soft)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 60)
            .foregroundStyle(isOn ? Color.white : isEnabled ? .primary : .soft)
            .background { if isOn { shape.fill(color) } else if isEnabled { shape.fill(Color.control) } }
            .overlay {
                if !isOn { shape.strokeBorder(Color.edge, style: StrokeStyle(lineWidth: 1, dash: isEnabled ? [] : [3, 3])) }
            }
            .contentShape(shape)
        }
        .buttonStyle(PressStyle())
        .disabled(!isEnabled)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(state))
        .accessibilityAddTraits(.isToggle)
    }
}

/// Like `.plain`, but does not fade a disabled button: it must stay readable.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private struct MessageBox: View {
    let title: LocalizedStringKey?
    let text: String
    let action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title).fontWeight(.semibold).foregroundStyle(Color.redText) }
            Text(text).fixedSize(horizontal: false, vertical: true)
            if let action { Button("Riprova", action: action) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.redText))
        .padding(.top, 5)
    }
}

/// A question over the dimmed panel (a separate window would close it).
struct QuestionCard: View {
    let question: OutputModel.Question
    let answer: (Bool) -> Void
    @AccessibilityFocusState private var isCancelFocused: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.4)
            VStack(alignment: .leading, spacing: 10) {
                Text("Spegnere il mixer?").font(.headline)
                Text(question.message).fixedSize(horizontal: false, vertical: true)
                Button { answer(true) } label: {
                    Text("Spegni il mixer").frame(maxWidth: .infinity)
                }
                Button { answer(false) } label: { Text("Annulla").frame(maxWidth: .infinity) }
                    // Return gives the safe answer; Esc too (StatusItemController).
                    .keyboardShortcut(.defaultAction)
                    .accessibilityFocused($isCancelFocused)
            }
            .controlSize(.large)
            .padding(16)
            .frame(maxWidth: 330)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
            .padding(16)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear { isCancelFocused = true }
    }
}
