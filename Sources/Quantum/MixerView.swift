// The mixer: the channels in groups that open and close, the speakers
// always in sight on the right. The line below says what the input faders set.

import DaemonLink
import OutputModel
import SwiftUI
import UCNetCore

enum MixerSetting {
    static let colorize = "mixer.colorize", holdPeak = "mixer.holdPeak", showLoopback = "mixer.showLoopback", fall = "mixer.meterFall"
    static let showSends = "mixer.showSends", inputsOpen = "mixer.open.inputs", usbOpen = "mixer.open.usb", outputsOpen = "mixer.open.outputs"
}

private enum StripSize {
    static let width: CGFloat = 54, gap: CGFloat = 2, padding: CGFloat = 6
    /// A closed group.
    static let closed: CGFloat = 58
}

/// What the key monitor of the popover has to close.
@MainActor
@Observable
final class MixerScreen {
    var showsSettings = false
}

struct MixerView: View {
    let output: OutputModel
    let login: LoginItem
    @Bindable var screen: MixerScreen
    /// The size that shows everything, whenever it changes.
    var onSize: (CGSize) -> Void = { _ in }
    @AppStorage(MixerSetting.colorize) private var colorize = true
    @AppStorage(MixerSetting.holdPeak) private var holdPeak = true
    @AppStorage(MixerSetting.showLoopback) private var showLoopback = true
    @AppStorage(MixerSetting.fall) private var fall = 40.0
    @AppStorage(MixerSetting.showSends) private var showSends = false
    @AppStorage(MixerSetting.inputsOpen) private var inputsOpen = true
    @AppStorage(MixerSetting.usbOpen) private var usbOpen = false
    @AppStorage(MixerSetting.outputsOpen) private var outputsOpen = false
    /// The last ones known: without the card the width must not change.
    @State private var strips = (1...8).map { InputStrip(number: $0, isLinked: false) }
        + stride(from: 9, to: Channel.lineCount, by: 2).map { InputStrip(number: $0, isLinked: true) }

    /// What the bar needs with all its controls.
    private static let barWidth: CGFloat = 450
    /// In 1...16 are on the card, the others come from the Mac.
    private static let analogInputs = 16

    private var model: MixerModel { output.mixer }
    private var outputs: [Channel] { showLoopback ? Channel.outputs : Array(Channel.outputs.dropLast()) }
    private var inputs: [InputStrip] { strips.filter { $0.number <= Self.analogInputs } }
    private var usb: [InputStrip] { strips.filter { $0.number > Self.analogInputs } }

    // MARK: Widths

    /// The choice of the faders, the sends and the copy act on these strips only:
    /// without them they are hidden, and the mixer can be narrow.
    private var showsInputs: Bool { inputsOpen || usbOpen }
    private var minWidth: CGFloat { showsInputs ? Self.barWidth : 0 }
    private func width(_ count: Int, isOpen: Bool) -> CGFloat {
        (isOpen ? CGFloat(count) * (StripSize.width + StripSize.gap) - StripSize.gap : StripSize.closed) + 2 * StripSize.padding
    }
    /// With a line after each.
    private var groupsWidth: CGFloat {
        width(inputs.count, isOpen: inputsOpen) + width(usb.count, isOpen: usbOpen) + width(outputs.count, isOpen: outputsOpen) + 2
    }
    /// Each send takes 39 points more.
    private var height: CGFloat { 427 + (showSends && showsInputs ? CGFloat(outputs.count) * 39 : 0) }
    private var idealWidth: CGFloat { max(minWidth, groupsWidth + 1 + width(1, isOpen: true)) }

    var body: some View {
        VStack(spacing: 0) {
            bar.padding(.horizontal, 10).padding(.vertical, 7)
            Divider()
            HStack(spacing: 0) {
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        group("Ingressi", isOpen: $inputsOpen, channels: channels(inputs)) { inputStrips(inputs) }
                        Divider()
                        group("USB", isOpen: $usbOpen, channels: channels(usb)) { inputStrips(usb) }
                        Divider()
                        group("Uscite", isOpen: $outputsOpen, channels: outputs) {
                            ForEach(outputs, id: \.self) { OutputStripView(model: model, channel: $0, colorize: colorize) }
                        }
                        .background(Color.edge.opacity(0.12))
                    }
                    .frame(maxHeight: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxWidth: groupsWidth)
                Divider()
                VStack(spacing: 4) {
                    Text("Casse").font(.system(size: 13, weight: .bold)).frame(height: 24).accessibilityAddTraits(.isHeader)
                    OutputStripView(model: model, channel: .main, colorize: colorize)
                }
                .padding(StripSize.padding).padding(.top, -2)
                .frame(maxHeight: .infinity)
                .background(Color.edge.opacity(0.12))
            }
            .frame(maxWidth: .infinity)
            Divider()
            messages
        }
        .frame(minWidth: minWidth, maxHeight: .infinity)
        .disabled(output.question != nil)
        .overlay {
            if let question = output.question { QuestionCard(question: question, answer: output.answer) }
        }
        .environment(\.appearsActive, true)
        .onChange(of: model.isConnected ? model.inputStrips : nil, initial: true) { _, known in if let known { strips = known } }
        .onChange(of: CGSize(width: idealWidth, height: height), initial: true) { _, size in onSize(size) }
        .onChange(of: model.failureText) { _, text in
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
        .onChange(of: Meter.Style(fall: fall, holdsPeak: holdPeak), initial: true) { _, style in model.meterStyle = style }
        .onChange(of: showLoopback) { if !showLoopback, model.faderMix == .output(4) { model.faderMix = .main } }
    }

    private func channels(_ strips: [InputStrip]) -> [Channel] { strips.flatMap { [$0.channel] + ($0.partner.map { [$0] } ?? []) } }

    private func inputStrips(_ strips: [InputStrip]) -> some View {
        // Two by two, as they can be linked: 1 and 2, 3 and 4...
        ForEach(strips.filter { $0.number % 2 == 1 }) { left in
            VStack(spacing: 3) {
                HStack(spacing: StripSize.gap) {
                    ForEach(strips.filter { ($0.number + 1) / 2 == (left.number + 1) / 2 }) {
                        InputStripView(model: model, strip: $0, colorize: colorize, sends: showSends ? outputs.count : 0)
                    }
                }
                LinkButton(model: model, left: left)
            }
        }
    }

    /// A title that opens and closes it, then its strips or their summary.
    private func group(_ title: LocalizedStringKey, isOpen: Binding<Bool>, channels: [Channel], @ViewBuilder strips: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { isOpen.wrappedValue.toggle() } label: {
                HStack(spacing: isOpen.wrappedValue ? 4 : 1) {
                    Image(systemName: isOpen.wrappedValue ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .bold)).frame(width: 11)
                    Text(title).font(.system(size: 13, weight: .bold)).lineLimit(1).fixedSize()
                }
                .frame(height: 24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            // The title is a little wider than the closed group.
            .padding(.horizontal, isOpen.wrappedValue ? 0 : -4)
            .help(isOpen.wrappedValue ? "Chiudi il gruppo" : "Apri il gruppo")
            .accessibilityValue(isOpen.wrappedValue ? Text("Aperto") : Text("Chiuso"))
            .accessibilityAddTraits(.isHeader)
            if isOpen.wrappedValue {
                HStack(spacing: StripSize.gap) { strips() }
            } else {
                ClosedGroup(model: model, channels: channels) { isOpen.wrappedValue = true }}
        }
        .frame(width: isOpen.wrappedValue ? nil : StripSize.closed)
        .padding(StripSize.padding).padding(.top, -2)
    }

    // MARK: Above the strips

    private func name(_ channel: Channel) -> String { model[channel].name.isEmpty ? "—" : model[channel].name }

    private var bar: some View {
        HStack(spacing: 8) {
            if showsInputs { inputControls }
            Spacer(minLength: 0)
            Toggle("Mixer", isOn: Binding(get: { model.isMixerOn }, set: { _ in output.toggleMixer() }))
                .toggleStyle(.switch).tint(.switchBlue)
                .font(.system(size: 13, weight: .semibold)).fixedSize()
                .disabled(!model.isConnected)
                .accessibilityLabel("Mixer")
            Button { screen.showsSettings = true } label: { Image(systemName: "gearshape") }
                .help("Impostazioni")
                .accessibilityLabel("Impostazioni")
                .popover(isPresented: $screen.showsSettings, arrowEdge: .bottom) { settings }
        }
    }

    @ViewBuilder private var inputControls: some View {
        Text("Fader:").font(.system(size: 13, weight: .semibold))
        Picker("I fader regolano:", selection: Binding(get: { model.faderMix }, set: { model.faderMix = $0 })) {
            Text(verbatim: name(.main)).tag(Channel.main)
            ForEach(outputs, id: \.self) { Text(verbatim: name($0)).tag($0) }
        }
        .labelsHidden().frame(width: 112)
        .help("Il primo è quello che senti dalle casse. Gli altri: quanto di ogni ingresso va a quell'uscita")
        Toggle("Mandate", isOn: $showSends).toggleStyle(.button)
            .help("Mostra in ogni ingresso quanto va a ciascuna uscita")
        mixMenu
    }

    private var mixMenu: some View {
        let mix = model[model.faderMix].name
        return Menu {
            Button("Copia i livelli di \(mix)") { model.copyMix(model.faderMix) }.disabled(!model.isConnected)
            if let copied = model.copiedMix {
                Button("Incolla in \(mix) i livelli di \(model[copied.from].name)") { model.pasteMix(into: model.faderMix) }
                    .disabled(!model.canControl || copied.from == model.faderMix)
            }
            Divider()
            Button("Annulla l'ultimo incolla") { model.undoPaste() }.disabled(!model.canUndoPaste)
        } label: {
            Image(systemName: "doc.on.doc")
        }
        .fixedSize()
        .accessibilityLabel("Copia mix")
        .help("Copia i livelli di tutti gli ingressi da un mix a un altro")
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Impostazioni").font(.headline)
            Toggle("Colora i canali", isOn: $colorize)
            Toggle("Mostra il Loopback", isOn: $showLoopback)
            Toggle("Tieni il picco per un attimo", isOn: $holdPeak)
            Picker("Discesa dei misuratori", selection: $fall) {
                // dB per second
                Text("Lenta").tag(20.0)
                Text("Media").tag(40.0)
                Text("Veloce").tag(80.0)
            }
            .fixedSize()
            Divider()
            Toggle("Apri all'accesso", isOn: Binding(
                get: { login.state == .on || login.state == .needsApproval }, set: { _ in login.toggle() }))
                .disabled(login.state == .notInstalled)
            if login.state == .notInstalled {
                note("Per attivarlo sposta prima l'app nella cartella Applicazioni.")
            } else if login.state == .needsApproval {
                note("Manca il tuo permesso nelle Impostazioni di Sistema.")
                Button("Apri Impostazioni") { login.openSettings() }
            } else if login.hasFailed {
                note("macOS non ha accettato la modifica. Riprova.")
            }
            Button { NSApp.terminate(nil) } label: { Text("Esci da Quantum").frame(maxWidth: .infinity) }.controlSize(.large)
        }
        .padding(16)
        .frame(width: 270)
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.callout).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var messages: some View {
        if !model.isConnected {
            message(Text(verbatim: output.statusText).bold() + Text(verbatim: output.statusHelp.map { ". " + $0 } ?? ""), color: .redText,
                    button: output.canReconnect ? "Riprova" : nil, isWhole: true) { model.reconnect() }
        } else if let failure = model.failureText {
            message(Text("La scheda non ha confermato").bold() + Text(verbatim: ": " + failure), color: .redText, button: "Riprova") { model.retryLast() }
        } else if !model.isMixerOn {
            message(Text("Mixer spento: la scheda ignora questi comandi. Il Mac va dritto alle casse."), color: .warning, button: nil) {}
        } else if !model.soloStrips.isEmpty {
            let names = model.soloStrips.map { model[$0.channel].name }.formatted(.list(type: .and))
            message(showsInputs ? Text("Solo attivo su \(names): gli altri canali non si sentono.") : Text("Solo attivo su \(names)"), color: .warning, button: "Togli il solo") { model.clearSolo() }
        } else if !showsInputs {
            message(Text("Ogni fader regola la sua uscita."), color: .soft, button: nil) {}
        } else if model.faderMix != .main {
            message(Text("I fader verdi regolano quanto va a \(model[model.faderMix].name), non alle casse."),
                    color: .sendGreenText, button: "Torna a \(name(.main))") { model.faderMix = .main }
        } else {
            // Always a line here: the strips must not move under the mouse.
            message(Text("I fader blu regolano le casse."), color: .soft, button: nil) {}
        }
    }

    /// `isWhole`: on as many lines as it takes, as the strips cannot be used anyway.
    private func message(_ text: Text, color: Color, button: LocalizedStringKey?, isWhole: Bool = false, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            text.font(.system(size: 13)).foregroundStyle(color).lineLimit(isWhole ? nil : 2).help(text)
            Spacer(minLength: 0)
            if let button { Button(button, action: action).fixedSize() }
        }
        .padding(.vertical, isWhole ? 6 : 0)
        .frame(height: isWhole ? nil : 36).frame(minHeight: 36)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10)
    }
}

extension Color {
    static let sendGreen = Color(light: 0x1E7A34, dark: 0x37A853)
    static let sendGreenText = Color(light: 0x1B6B2E, dark: 0x7FD894)
    static let soloAmber = Color(light: 0x9A5200, dark: 0xA85A00)
}

extension MixerModel {
    var failureText: String? {
        guard let failure else { return nil }
        guard let channel = failure.channel, let field = failure.field else { return String(localized: "interruttore del mixer") }
        return "\(self[channel].spokenName), \(Format.title(field))"
    }
}

// MARK: Strips

private struct InputStripView: View {
    let model: MixerModel
    let strip: InputStrip
    let colorize: Bool
    /// How many outputs are shown.
    let sends: Int

    private var channel: MixerChannel { model[strip.channel] }
    private var channels: [Channel] { [strip.channel] + (strip.partner.map { [$0] } ?? []) }
    private var isEnabled: Bool { model.canControl && !channel.isDisabled }
    private static let sendNames = ["3/4", "5/6", "7/8", "Loop"]

    private func parameter(_ field: Field) -> Parameter {
        Parameter(model: model, channel: strip.channel, field: field, isEnabled: isEnabled)
    }

    var body: some View {
        let isMain = model.faderMix == .main
        VStack(spacing: 4) {
            ChannelHeader(model: model, channel: strip.channel, partner: strip.partner, colorize: colorize)
            ForEach(0..<sends, id: \.self) { i in
                small(Field.sends[i], label: Self.sendNames[i], color: .sendGreen)
            }
            small(strip.isLinked ? .width : .pan, label: nil, color: .faderBlue)
            HStack(spacing: 2) {
                StripSwitch(title: "Muto", letter: "M", isOn: channel.isOn(.mute), color: .muteRed, isEnabled: isEnabled,
                            owner: channel.spokenName, help: "Silenzia questo ingresso") { model.toggle(strip.channel, .mute) }
                StripSwitch(title: "Solo", letter: "S", isOn: channel.isOn(.solo), color: .soloAmber, isEnabled: isEnabled,
                            owner: channel.spokenName, help: "Fa sentire solo i canali in solo") { model.toggle(strip.channel, .solo) }
            }
            StripLane(parameter: parameter(model.faderField), channels: channels,
                      color: isMain ? .faderBlue : .sendGreen, ink: isMain ? .primary : .sendGreenText)
        }
        .modifier(StripFrame(isTarget: false))
        .help(Text(verbatim: channel.disabledHelp))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: channel.spokenName))
    }

    private func small(_ field: Field, label: String?, color: Color) -> some View {
        VStack(spacing: 0) {
            ValueButton(parameter: parameter(field), label: label, isShort: label != nil)
            StripSlider(parameter: parameter(field), color: color).frame(height: 18)
        }
    }
}

/// Below the two channels that it joins, as wide as both.
private struct LinkButton: View {
    let model: MixerModel
    let left: InputStrip

    var body: some View {
        let (one, two) = (model[.line(left.number)], model[.line(left.number + 1)])
        StripSwitch(title: "Stereo", letter: left.isLinked ? nil : "Stereo", symbol: "link", isOn: left.isLinked, color: .switchBlue,
                    isEnabled: model.canControl && !one.isDisabled, owner: "\(one.label), \(two.label)",
                    help: left.isLinked ? "Separa i due canali" : "Unisce i due canali qui sopra") { model.toggleLink(left.number) }
            .frame(width: left.isLinked ? StripSize.width : 2 * StripSize.width + StripSize.gap)
    }
}

private struct OutputStripView: View {
    let model: MixerModel
    let channel: Channel
    let colorize: Bool

    var body: some View {
        let state = model[channel]
        let isEnabled = model.canControl && !state.isDisabled
        VStack(spacing: 4) {
            ChannelHeader(model: model, channel: channel, partner: nil, colorize: colorize)
            HStack(spacing: 2) {
                StripSwitch(title: "Muto", letter: "M", isOn: state.isOn(.mute), color: .muteRed, isEnabled: isEnabled,
                            owner: state.spokenName, help: "Silenzia questa uscita") { model.toggle(channel, .mute) }
                StripSwitch(title: "Mono", symbol: "smallcircle.filled.circle", isOn: state.isOn(.mono), color: .switchBlue, isEnabled: isEnabled,
                            owner: state.spokenName, help: "Unisce sinistra e destra") { model.toggle(channel, .mono) }
            }
            StripLane(parameter: Parameter(model: model, channel: channel, field: .volume, isEnabled: isEnabled), channels: [channel], color: .faderBlue)
        }
        .modifier(StripFrame(isTarget: channel == model.faderMix && channel != .main))
        .help(Text(verbatim: state.disabledHelp))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: state.spokenName))
    }
}

/// The level, its fader and the meter.
private struct StripLane: View {
    let parameter: Parameter
    let channels: [Channel]
    let color: Color
    var ink = Color.primary

    var body: some View {
        ValueButton(parameter: parameter, size: 13, height: 24, color: ink)
        // The number of an output needs the whole width.
        if parameter.channel.isOutput { ClipButton(model: parameter.model, channels: channels) }
        HStack(spacing: 0) {
            StripFader(parameter: parameter, color: color)
            VStack(spacing: 3) {
                if !parameter.channel.isOutput { ClipButton(model: parameter.model, channels: channels) }
                StripMeter(model: parameter.model, channels: channels).frame(width: 14)
            }
            .frame(width: 24)
        }
        .frame(minHeight: 130)
    }
}

private struct StripFrame: ViewModifier {
    /// The output that the input faders are setting.
    let isTarget: Bool

    func body(content: Content) -> some View {
        content
            .padding(2)
            .frame(width: StripSize.width)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.edge.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(isTarget ? Color.sendGreen : .edge.opacity(0.5), lineWidth: isTarget ? 2 : 1))
    }
}

/// What must not be missed in a closed group: a solo, a clip, the loudest channel.
private struct ClosedGroup: View {
    let model: MixerModel
    let channels: [Channel]
    let open: () -> Void
    @State private var loudest: Channel?

    var body: some View {
        let hasSolo = channels.contains { model[$0].isOn(.solo) }
        VStack(spacing: 4) {
            Text("Solo").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.soloAmber))
                .opacity(hasSolo ? 1 : 0).accessibilityHidden(!hasSolo)
                .padding(.horizontal, 3)
            ClipButton(model: model, channels: channels, isGroup: true).padding(.horizontal, 3)
            GroupMeter(model: model, channels: channels, loudest: $loudest).frame(width: 14)
            Text(verbatim: loudest.map(name) ?? "")
                .font(.system(size: 12, weight: .semibold)).lineLimit(1).frame(height: 18)
        }
        .padding(.vertical, 4).padding(.horizontal, 1)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.edge.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.edge.opacity(0.5)))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .help("Livello del canale più forte tra quelli aperti. Clic: apri il gruppo")
    }

    /// The right channel of a pair has the name of its strip.
    private func name(_ channel: Channel) -> String {
        let strip = model.inputStrips.first { $0.partner == channel || $0.channel == channel }
        let id = strip?.channel ?? channel, state = model[id]
        return state.name == state.label ? model.shortLabel(id, partner: strip?.partner) : state.name
    }
}

extension MixerModel {
    /// The printed name: "In 9-10", "USB 1-2", "Out 3/4".
    fileprivate func shortLabel(_ channel: Channel, partner: Channel?) -> String {
        let label = self[channel].label.replacingOccurrences(of: "Loopback", with: "Loop")
        guard let partner, let last = self[partner].label.split(separator: " ").last else { return label }
        // A hyphen that does not break the line.
        return last == "R" ? "Virtual L\u{2011}R" : "\(label)\u{2011}\(last)"
    }
}

/// Icon, name and color. A click opens what changes them.
private struct ChannelHeader: View {
    let model: MixerModel
    let channel: Channel
    let partner: Channel?
    let colorize: Bool
    @State private var isOpen = false

    var body: some View {
        let state = model[channel]
        let color = colorize ? state.color : nil
        let ink = color.map(Color.ink) ?? .primary
        let emoji = ChannelIcon.emoji(for: state.icon)
        let hasName = state.name != state.label
        let label = model.shortLabel(channel, partner: partner)
        // On two lines when one would touch the borders.
        let broken = label.count > 7 || label.hasPrefix("USB") ? label.replacingOccurrences(of: " ", with: "\n") : label
        Button { isOpen = true } label: {
            VStack(spacing: 0) {
                Text(verbatim: state.label.isEmpty ? "—" : hasName ? state.name : emoji == nil ? broken : label)
                    .font(.system(size: 12, weight: .semibold)).lineLimit(hasName || emoji != nil ? 1 : 2)
                // Under a chosen name, the one printed on the card.
                if hasName || emoji != nil {
                    Text(verbatim: [emoji, hasName ? label : nil].compactMap { $0 }.joined(separator: " "))
                        .font(.system(size: 12)).lineLimit(1)
                }
            }
            .foregroundStyle(ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 1)
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 5).fill(color.map(Color.init(channel:)) ?? Color.control))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.edge.opacity(0.6)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(!model.isConnected)
        .help(channel.isOutput ? "\(state.spokenName). Clic: nome, icona e colore" : "\(state.spokenName). Clic: nome, icona, colore e coppia stereo")
        .accessibilityLabel(Text("\(state.spokenName): nome, icona e colore"))
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { ChannelEditor(model: model, channel: channel, close: { isOpen = false }) }
    }
}

extension Color {
    /// 0xAABBGGRR
    init(channel color: UInt32) {
        self.init(.sRGB, red: Double(color & 255) / 255, green: Double(color >> 8 & 255) / 255, blue: Double(color >> 16 & 255) / 255)
    }

    /// Black or white, whichever reads better on a channel color (WCAG luminance).
    static func ink(on color: UInt32) -> Color {
        func linear(_ shift: UInt32) -> Double {
            let c = Double(color >> shift & 255) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(0) + 0.7152 * linear(8) + 0.0722 * linear(16) > 0.179 ? .black : .white
    }
}

extension Channel {
    fileprivate var isOutput: Bool { if case .line = self { false } else { true } }
}
