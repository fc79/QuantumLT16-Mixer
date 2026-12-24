// The parts of a mixer strip: fader, small sliders, values, meters, buttons.

import OutputModel
import SwiftUI
import UCNetCore

/// One value of one channel, wherever it is drawn.
struct Parameter {
    let model: MixerModel
    let channel: Channel
    let field: Field
    let isEnabled: Bool

    @MainActor var isKnown: Bool { model.isConnected }
    @MainActor var position: Float { model[channel].position(field) }
    /// Confirmed by the card.
    @MainActor var text: String { model.isConnected ? Format.value(model[channel].value(field), field) : "—" }
    @MainActor func reset() { model.reset(channel, field) }

    /// "In 1, Out 3/4"
    @MainActor var title: String { "\(model[channel].spokenName), \(Format.title(field))" }
}

/// Drag, double click, keys and VoiceOver: the same for faders and sliders.
private struct Adjustable: ViewModifier {
    let parameter: Parameter
    let axis: Axis
    /// The points between 0 and 1.
    let length: CGFloat
    @State private var start: Float?

    func body(content: Content) -> some View {
        let (model, channel, field) = (parameter.model, parameter.channel, parameter.field)
        return content
            // Relative to where the mouse goes down: a click alone never moves it.
            .gesture(DragGesture(minimumDistance: 3)
                .onChanged { drag in
                    if start == nil {
                        model.hold(channel, field)
                        start = parameter.position
                    }
                    let distance = axis == .vertical ? -drag.translation.height : drag.translation.width
                    model.drag(channel, field, to: (start ?? 0) + Float(distance / max(1, length)))
                }
                .onEnded { _ in
                    start = nil
                    model.endDrag(channel, field)
                })
            .simultaneousGesture(TapGesture(count: 2).onEnded { parameter.reset() })
            .allowsHitTesting(parameter.isEnabled)
            .help("\(Format.title(field)): trascina. Doppio clic: \(Format.standard(field))")
            .focusable(parameter.isEnabled, interactions: .activate)
            .onKeyPress(keys: [.upArrow, .rightArrow, .downArrow, .leftArrow, .pageUp, .pageDown, .return]) { press in
                switch press.key {
                case .upArrow, .rightArrow: model.nudge(channel, field, by: field.isLevel ? 0.5 : 1)
                case .downArrow, .leftArrow: model.nudge(channel, field, by: field.isLevel ? -0.5 : -1)
                case .pageUp: model.nudge(channel, field, by: field.isLevel ? 3 : 10)
                case .pageDown: model.nudge(channel, field, by: field.isLevel ? -3 : -10)
                default: parameter.reset()
                }
                return .handled
            }
            .accessibilityRepresentation {
                Slider(value: Binding(
                    get: { Double(parameter.position) },
                    set: { model.nudge(channel, field, by: ($0 > Double(parameter.position) ? 1 : -1) * (field.isLevel ? 1 : 5)) }),
                       in: 0...1, step: 0.01) { Text(verbatim: parameter.title) }
                    .accessibilityValue(parameter.text)
                    .disabled(!parameter.isEnabled)
            }
            .accessibilityAction(named: Text("Torna al valore standard")) { parameter.reset() }
    }
}

struct StripFader: View {
    static let width: CGFloat = 26
    let parameter: Parameter
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let lane = max(1, proxy.size.height - 18)
            let position = CGFloat(parameter.position)
            let enabled = parameter.isEnabled
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.edge.opacity(0.55)).frame(width: 4)
                if enabled { Capsule().fill(color).frame(width: 4, height: lane * position + 9) }
                Rectangle().fill(.primary).frame(width: StripFader.width, height: 2).offset(y: -8 - lane * CGFloat(FaderScale.unity))
                if parameter.isKnown {
                RoundedRectangle(cornerRadius: 5)
                    .fill(enabled ? Color.white : Color(nsColor: .windowBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(enabled ? color : Color.edge, style: StrokeStyle(lineWidth: enabled ? 2 : 1, dash: enabled ? [] : [3, 3])))
                    .overlay(Rectangle().fill(enabled ? Color.black : .soft).frame(height: 2).padding(.horizontal, 3))
                    .frame(width: StripFader.width, height: 18)
                    .shadow(color: .black.opacity(enabled ? 0.3 : 0), radius: 2, y: 1)
                    .offset(y: -lane * position)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
            .contentShape(Rectangle())
            .modifier(Adjustable(parameter: parameter, axis: .vertical, length: lane))
        }
        .frame(width: Self.width)
    }
}

/// A thin horizontal slider. The pan fills from the center.
struct StripSlider: View {
    let parameter: Parameter
    let color: Color
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { proxy in
            let knob = height + 7
            let lane = max(1, proxy.size.width - knob)
            let x = lane * CGFloat(parameter.position) + knob / 2
            let origin = parameter.field == .pan ? proxy.size.width / 2 : 0
            let enabled = parameter.isEnabled
            ZStack(alignment: .leading) {
                Capsule().fill(Color.edge.opacity(0.55)).frame(height: height)
                if enabled { Rectangle().fill(color).frame(width: abs(x - origin), height: height).offset(x: min(x, origin)) }
                if parameter.isKnown {
                Circle().fill(enabled ? Color.white : Color(nsColor: .windowBackgroundColor))
                    .overlay(Circle().strokeBorder(enabled ? color : Color.edge, lineWidth: 2))
                    .frame(width: knob, height: knob)
                    .offset(x: x - knob / 2)
                }
            }
            .frame(height: proxy.size.height)
            .contentShape(Rectangle())
            .modifier(Adjustable(parameter: parameter, axis: .horizontal, length: lane))
        }
    }
}

/// The value, a button: opens a larger slider and a field to type it.
struct ValueButton: View {
    let parameter: Parameter
    var label: String?
    var size: CGFloat = 12
    var height: CGFloat = 17
    /// Whole dB, and nothing for "off": the slider beside it already shows it.
    var isShort = false
    var color = Color.primary
    @State private var isOpen = false

    private var text: String {
        guard isShort, parameter.isKnown else { return parameter.text }
        let state = parameter.model[parameter.channel]
        guard state.value(parameter.field) > 0 else { return "" }
        let decibels = Int(state.decibels(parameter.field).rounded())
        return decibels < 0 ? "\u{2212}\(-decibels)" : "\(decibels)"
    }

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 2) {
                if let label {
                    Text(verbatim: label).foregroundStyle(Color.soft)
                    Spacer(minLength: 0)
                }
                Text(verbatim: text).monospacedDigit()
                    .foregroundStyle(parameter.isEnabled ? color : .soft)
            }
            .font(.system(size: size, weight: label == nil ? .semibold : .regular))
            .lineLimit(1)
            .minimumScaleFactor(0.9)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(!parameter.isEnabled)
        .help("Clic: scrivi il valore")
        .accessibilityLabel(Text("Scrivi il valore: \(parameter.title)"))
        .popover(isPresented: $isOpen, arrowEdge: .top) { ValueEditor(parameter: parameter, close: { isOpen = false }) }
    }
}

/// A popover does not always take the keyboard by itself: what is typed would
/// go to the mixer behind.
struct TakesKeyboard: NSViewRepresentable {
    let done: () -> Void

    final class Anchor: NSView {
        var done: () -> Void = {}
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeKey()
                self.done()
            }
        }
    }

    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.done = done
        return view
    }
    func updateNSView(_ view: Anchor, context: Context) {}
}

private struct ValueEditor: View {
    let parameter: Parameter
    let close: () -> Void
    @State private var text = ""
    @State private var isWrong = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: parameter.title).font(.headline)
            StripSlider(parameter: parameter, color: .faderBlue, height: 9).frame(height: 28)
            HStack {
                TextField("Valore", text: $text)
                    .textFieldStyle(.roundedBorder).frame(width: 90)
                    .focused($isFocused)
                    .onSubmit(apply)
                if parameter.field.isLevel { Text(verbatim: "dB") }
                if parameter.field == .width { Text(verbatim: "%") }
                Spacer()
                Button(Format.standard(parameter.field)) { parameter.reset() }
            }
            if isWrong { Text(hint).font(.callout).foregroundStyle(Color.redText) }
        }
        .controlSize(.large)
        .padding(16)
        .frame(width: 320)
        .background(TakesKeyboard { isFocused = true })
        .onAppear { refresh() }
        .onChange(of: parameter.text) { refresh() }
    }

    private var hint: LocalizedStringKey {
        switch parameter.field {
        case .pan: "Scrivi C, oppure S o D e un numero fino a 100."
        case .width: "Scrivi un numero da 0 a 100."
        default: "Scrivi un numero di dB, per esempio \u{2212}6, oppure «spento»."
        }
    }

    private func refresh() { text = Format.value(parameter.model[parameter.channel].value(parameter.field), parameter.field, unit: false) }

    private func apply() {
        guard let position = ValueText.position(of: text, for: parameter.field) else { return isWrong = true }
        parameter.model.set(parameter.channel, parameter.field, to: position)
        close()
    }
}

/// Lights up when a peak reached the maximum, until clicked. For an output, by
/// how much, if the sum of its channels tells.
struct ClipButton: View {
    let model: MixerModel
    let channels: [Channel]
    /// In a strip the word does not fit.
    var isGroup = false

    var body: some View {
        let hasClipped = model.isConnected && channels.contains { model[$0].hasClipped }
        let excess = channels.compactMap { model[$0].excess }.max().map(Format.decibels)
        Button { channels.forEach(model.clearClip) } label: {
            Text(verbatim: excess.map { isGroup ? "CLIP \($0)" : $0 } ?? (isGroup ? "CLIP" : "!"))
                .font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.9)
                .frame(maxWidth: .infinity).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.muteRed))
        }
        .buttonStyle(PressStyle())
        .help(excess.map { "CLIP: abbassa di \(String($0.dropFirst())) dB per stare sotto il massimo (calcolo, caso peggiore). Clic: azzera l'avviso" }
            ?? "CLIP: il segnale ha raggiunto il massimo. Clic: azzera l'avviso")
        .accessibilityLabel("CLIP")
        .accessibilityValue(Text(verbatim: excess.map { "\($0) dB" } ?? ""))
        .opacity(hasClipped ? 1 : 0)
        .disabled(!hasClipped)
        .accessibilityHidden(!hasClipped)
    }
}

/// Mute, solo, mono: a letter or a symbol, filled when on.
struct StripSwitch: View {
    let title: LocalizedStringKey
    var letter: String?
    var symbol: String?
    let isOn: Bool
    let color: Color
    let isEnabled: Bool
    let owner: String
    let help: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol) }
                if let letter { Text(verbatim: letter) }
            }
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(isOn ? Color.white : isEnabled ? .primary : .soft)
            .frame(maxWidth: .infinity)
            .frame(height: 24)
            .background { if isOn { shape.fill(isEnabled ? color : .soft) } else if isEnabled { shape.fill(Color.control) } }
            .overlay { if !isOn { shape.strokeBorder(Color.edge, style: StrokeStyle(lineWidth: 1, dash: isEnabled ? [] : [3, 3])) } }
            .contentShape(shape)
        }
        .buttonStyle(PressStyle())
        .disabled(!isEnabled)
        .help(Text(title) + Text(verbatim: ": ") + Text(help))
        .accessibilityLabel(Text(verbatim: owner) + Text(verbatim: ", ") + Text(title))
        .accessibilityValue(isOn ? Text("Acceso") : Text("Spento"))
        .accessibilityAddTraits(.isToggle)
    }
}
