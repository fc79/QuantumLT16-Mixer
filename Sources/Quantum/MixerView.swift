// The mixer window: inputs on the left (they scroll), outputs always in sight
// on the right. A line above always says what the input faders set.

import DaemonLink
import OutputModel
import SwiftUI
import UCNetCore

enum MixerSetting {
    static let colorize = "mixer.colorize", holdPeak = "mixer.holdPeak", showLoopback = "mixer.showLoopback", fall = "mixer.meterFall"
}

struct MixerView: View {
    let output: OutputModel
    @AppStorage(MixerSetting.colorize) private var colorize = true
    @AppStorage(MixerSetting.holdPeak) private var holdPeak = true
    @AppStorage(MixerSetting.showLoopback) private var showLoopback = true
    @AppStorage(MixerSetting.fall) private var fall = 40.0
    @State private var isShowingSettings = false

    private var model: MixerModel { output.mixer }
    private var outputs: [Channel] { showLoopback ? Channel.outputs : Array(Channel.outputs.dropLast()) }

    var body: some View {
        VStack(spacing: 0) {
            bar.padding(.horizontal, 16).padding(.vertical, 10)
            messages
            Divider()
            HStack(spacing: 0) {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(model.inputStrips) { InputStripView(model: model, strip: $0, colorize: colorize, sends: outputs.count) }
                    }
                    .padding(12)
                    .frame(maxHeight: .infinity)
                }
                .frame(minWidth: 220)
                Divider()
                HStack(spacing: 6) {
                    ForEach(outputs, id: \.self) { OutputStripView(model: model, channel: $0, colorize: colorize) }
                    OutputStripView(model: model, channel: .main, colorize: colorize)
                }
                .padding(12)
                .frame(maxHeight: .infinity)
                .background(Color.edge.opacity(0.12))
            }
        }
        .frame(minWidth: 960, minHeight: 640)
        .background(Color(nsColor: .windowBackgroundColor))
        .disabled(output.question != nil)
        .overlay {
            if let question = output.question {
                QuestionCard(question: question, answer: output.answer)
                    // Esc
                    .background { Button("Annulla") { output.answer(false) }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
            }
        }
        .environment(\.appearsActive, true)
        .onChange(of: model.failureText) { _, text in
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
        .onChange(of: Meter.Style(fall: fall, holdsPeak: holdPeak), initial: true) { _, style in model.meterStyle = style }
        .onChange(of: showLoopback) { if !showLoopback, model.faderMix == .output(4) { model.faderMix = .main } }
    }

    // MARK: Above the strips

    private func name(_ channel: Channel) -> String { model[channel].name.isEmpty ? "—" : model[channel].name }

    private var bar: some View {
        HStack(spacing: 14) {
            Text("I fader regolano:").font(.system(size: 13, weight: .semibold))
            Picker("I fader regolano:", selection: Binding(get: { model.faderMix }, set: { model.faderMix = $0 })) {
                Text(verbatim: name(.main)).tag(Channel.main)
                ForEach(outputs, id: \.self) { Text(verbatim: name($0)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Il primo è quello che senti dalle casse. Gli altri: quanto di ogni ingresso va a quell'uscita")
            mixMenu
            Spacer(minLength: 0)
            Toggle(!model.isConnected ? "Mixer" : model.isMixerOn ? "Mixer acceso" : "Mixer spento", isOn: Binding(get: { model.isMixerOn }, set: { _ in output.toggleMixer() }))
                .toggleStyle(.switch).tint(.switchBlue)
                .font(.system(size: 13, weight: .semibold))
                .disabled(!model.isConnected)
                .accessibilityLabel("Mixer")
            Button { isShowingSettings = true } label: { Image(systemName: "gearshape") }
                .help("Aspetto del mixer")
                .accessibilityLabel("Aspetto del mixer")
                .popover(isPresented: $isShowingSettings, arrowEdge: .bottom) { settings }
        }
        .controlSize(.large)
    }

    private var mixMenu: some View {
        let mix = model[model.faderMix].name
        return Menu("Copia mix") {
            Button("Copia i livelli di \(mix)") { model.copyMix(model.faderMix) }.disabled(!model.isConnected)
            if let copied = model.copiedMix {
                Button("Incolla in \(mix) i livelli di \(model[copied.from].name)") { model.pasteMix(into: model.faderMix) }
                    .disabled(!model.canControl || copied.from == model.faderMix)
            }
            Divider()
            Button("Annulla l'ultimo incolla") { model.undoPaste() }.disabled(!model.canUndoPaste)
        }
        .fixedSize()
        .help("Copia i livelli di tutti gli ingressi da un mix a un altro")
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Aspetto del mixer").font(.headline)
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
        }
        .padding(16)
    }

    @ViewBuilder private var messages: some View {
        if !model.isConnected {
            message(Text(verbatim: output.statusText).bold() + Text(verbatim: output.statusHelp.map { ". " + $0 } ?? ""), color: .redText,
                    button: output.canReconnect ? "Riprova" : nil) { model.reconnect() }
        } else if let failure = model.failureText {
            message(Text("La scheda non ha confermato").bold() + Text(verbatim: ": " + failure), color: .redText, button: "Riprova") { model.retryLast() }
        } else if !model.isMixerOn {
            message(Text("Mixer spento: la scheda ignora questi comandi. Il Mac va dritto alle casse."), color: .warning, button: nil) {}
        } else if !model.soloStrips.isEmpty {
            let names = model.soloStrips.map { model[$0.channel].name }.formatted(.list(type: .and))
            message(Text("Solo attivo su \(names): gli altri canali non si sentono."), color: .warning, button: "Togli il solo") { model.clearSolo() }
        } else if model.faderMix != .main {
            message(Text("I fader verdi regolano quanto di ogni ingresso va a \(model[model.faderMix].name), non quello che senti dalle casse."),
                    color: .sendGreenText, button: "Torna a \(name(.main))") { model.faderMix = .main }
        } else {
            // Always a line here: the strips must not move under the mouse.
            message(Text("I fader blu regolano quello che senti dalle casse."), color: .soft, button: nil) {}
        }
    }

    private func message(_ text: Text, color: Color, button: LocalizedStringKey?, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            text.font(.system(size: 13)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
            if let button { Button(button, action: action) }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 26)
        .padding(.horizontal, 16).padding(.bottom, 8)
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
        let color = isMain ? Color.faderBlue : .sendGreen
        VStack(spacing: 7) {
            ChannelHeader(model: model, channel: strip.channel, partner: strip.partner, colorize: colorize)
            ForEach(0..<sends, id: \.self) { i in
                small(Field.sends[i], label: Self.sendNames[i], color: .sendGreen)
            }
            Divider()
            small(strip.isLinked ? .width : .pan, label: strip.isLinked ? String(localized: "Ampiezza") : "Pan", color: .faderBlue)
            HStack(spacing: 4) {
                StripSwitch(title: "Muto", isOn: channel.isOn(.mute), color: .muteRed, isEnabled: isEnabled,
                            owner: channel.spokenName, help: "Silenzia questo ingresso") { model.toggle(strip.channel, .mute) }
                StripSwitch(title: "Solo", isOn: channel.isOn(.solo), color: .soloAmber, isEnabled: isEnabled,
                            owner: channel.spokenName, help: "Fa sentire solo i canali in solo") { model.toggle(strip.channel, .solo) }
            }
            StripSwitch(title: "Stereo", symbol: "link", isOn: strip.isLinked, color: .switchBlue, isEnabled: isEnabled,
                        owner: channel.spokenName, help: strip.isLinked ? "Separa i due canali" : "Unisce i due canali vicini, 1 e 2, 3 e 4…"
            ) { model.toggleLink(strip.number) }
            ValueButton(parameter: parameter(model.faderField), size: 15, color: isMain ? .primary : .sendGreenText)
            HStack(spacing: 8) {
                StripFader(parameter: parameter(model.faderField), color: color)
                VStack(spacing: 4) {
                    ClipButton(model: model, channels: channels)
                    StripMeter(model: model, channels: channels).frame(width: strip.isLinked ? 20 : 10)
                }
                .frame(width: 36)
            }
            .frame(minHeight: 130)
        }
        .padding(6)
        .frame(width: 104)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.edge.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.edge.opacity(0.5)))
        .help(Text(verbatim: channel.disabledHelp))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: channel.spokenName))
    }

    private func small(_ field: Field, label: String, color: Color) -> some View {
        VStack(spacing: 0) {
            ValueButton(parameter: parameter(field), label: label)
            StripSlider(parameter: parameter(field), color: color).frame(height: 18)
        }
    }
}

private struct OutputStripView: View {
    let model: MixerModel
    let channel: Channel
    let colorize: Bool

    var body: some View {
        let state = model[channel]
        let isEnabled = model.canControl && !state.isDisabled
        let parameter = Parameter(model: model, channel: channel, field: .volume, isEnabled: isEnabled)
        VStack(spacing: 7) {
            ChannelHeader(model: model, channel: channel, partner: nil, colorize: colorize)
            HStack(spacing: 4) {
                StripSwitch(title: "Muto", isOn: state.isOn(.mute), color: .muteRed, isEnabled: isEnabled,
                            owner: state.spokenName, help: "Silenzia questa uscita") { model.toggle(channel, .mute) }
                StripSwitch(title: "Mono", isOn: state.isOn(.mono), color: .switchBlue, isEnabled: isEnabled,
                            owner: state.spokenName, help: "Unisce sinistra e destra") { model.toggle(channel, .mono) }
            }
            ValueButton(parameter: parameter, size: 15)
            HStack(spacing: 8) {
                StripFader(parameter: parameter, color: .faderBlue)
                VStack(spacing: 4) {
                    ClipButton(model: model, channels: [channel])
                    StripMeter(model: model, channels: [channel]).frame(width: 20)
                }
                .frame(width: 36)
            }
        }
        .padding(6)
        .frame(width: 104)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.edge.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 9)
            .strokeBorder(channel == model.faderMix && channel != .main ? Color.sendGreen : .edge.opacity(channel == .main ? 1 : 0.5),
                          lineWidth: channel == model.faderMix && channel != .main ? 2 : 1))
        .help(Text(verbatim: state.disabledHelp))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: state.spokenName))
    }
}

/// Icon, name and color. A click opens what changes them.
private struct ChannelHeader: View {
    let model: MixerModel
    let channel: Channel
    let partner: Channel?
    let colorize: Bool
    @State private var isOpen = false

    /// The printed name, short: "In 9-10", "USB 1-2", "Out 3/4".
    private var label: String {
        let label = model[channel].label
        guard let partner, let last = model[partner].label.split(separator: " ").last else { return label }
        return last == "R" ? "Virtual L-R" : "\(label)-\(last)"
    }

    var body: some View {
        let state = model[channel]
        let color = colorize ? state.color : nil
        let ink = color.map(Color.ink) ?? .primary
        let emoji = ChannelIcon.emoji(for: state.icon)
        let hasName = state.name != state.label
        Button { isOpen = true } label: {
            VStack(spacing: 1) {
                Text(verbatim: state.label.isEmpty ? "—" : hasName ? state.name : label)
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.92)
                // Under a chosen name, the one printed on the card.
                if hasName || emoji != nil {
                    Text(verbatim: [emoji, hasName ? label : nil].compactMap { $0 }.joined(separator: " "))
                        .font(.system(size: 12)).lineLimit(1)
                }
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(RoundedRectangle(cornerRadius: 6).fill(color.map(Color.init(channel:)) ?? Color.control))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.edge.opacity(0.6)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(!model.isConnected)
        .help("Clic: cambia nome, icona e colore")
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
