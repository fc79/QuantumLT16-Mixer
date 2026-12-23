// The vertical fader and the stereo peak meter.

import OutputModel
import SwiftUI
import UCNetCore

private let laneHeight: CGFloat = 210

/// A large number with a small unit.
private struct BigNumber: View {
    let text: String
    let unit: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(text).font(.system(size: 27, weight: .semibold)).monospacedDigit()
            if let unit { Text(unit).font(.system(size: 14)) }
        }
        .lineLimit(1)
        .frame(height: 34)
        .accessibilityElement(children: .combine)
    }
}

/// Numbers beside a lane; `position` 0 is the bottom, 1 the top.
private struct Scale: View {
    let marks: [(label: String, position: Double, isStrong: Bool)]

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(marks, id: \.label) { mark in
                Text(mark.label)
                    .font(.callout.weight(mark.isStrong ? .bold : .regular)).monospacedDigit()
                    .foregroundStyle(mark.isStrong ? Color.primary : .soft)
                    .fixedSize()
                    .frame(height: 16)
                    .offset(y: laneHeight * (1 - mark.position) - 8)
            }
        }
        .frame(height: laneHeight, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

struct FaderColumn: View {
    let model: OutputModel
    @State private var start: Float?

    private static let marks: [(String, Double, Bool)] = [10.0, 0, -5, -10, -20, -30].map {
        (($0 < 0 ? "\u{2212}" : $0 > 0 ? "+" : "") + String(Int(abs($0))), Double(FaderScale.position(of: $0)), $0 == 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Fader principale").font(.system(size: 14, weight: .semibold))
            BigNumber(text: model.isConnected ? Format.decibels(model.decibels) : "—", unit: model.isConnected ? "dB" : nil)
                .foregroundStyle(model.canControlOutput ? Color.primary : .soft)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { model.returnToUnity() }
                .help("Doppio clic: torna a 0 dB")
                .accessibilityHidden(true)
            HStack(alignment: .top, spacing: 8) {
                fader
                Scale(marks: Self.marks)
            }
            .padding(.vertical, 14)
            ZStack {
                if model.canControlOutput && !model.isAtUnity {
                    Button("Torna a 0 dB") { model.returnToUnity() }
                } else if model.canControlOutput {
                    Text("Al valore standard").font(.callout).foregroundStyle(Color.soft)
                }
            }
            .frame(height: 28)
            .padding(.top, 8)
        }
    }

    private var fader: some View {
        let position = CGFloat(model.faderPosition)
        let enabled = model.canControlOutput
        return ZStack(alignment: .bottom) {
            Capsule().fill(Color.edge.opacity(0.55)).frame(width: 6, height: laneHeight + 16).offset(y: 8)
            if enabled {
                Capsule().fill(Color.faderBlue).frame(width: 6, height: laneHeight * position + 8).offset(y: 8)
            }
            Rectangle().fill(.primary).frame(width: 44, height: 2)
                .offset(y: 1 - laneHeight * CGFloat(FaderScale.unity))
            if model.isConnected {
                RoundedRectangle(cornerRadius: 6)
                    .fill(enabled ? Color.white : Color(nsColor: .windowBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.edge, style: StrokeStyle(lineWidth: 1, dash: enabled ? [] : [3, 3])))
                    .overlay(Rectangle().fill(enabled ? Color.black : .soft).frame(height: 2))
                    .frame(width: 42, height: 22)
                    .shadow(color: .black.opacity(enabled ? 0.35 : 0), radius: 2, y: 1)
                    .offset(y: 11 - laneHeight * position)
            }
        }
        .frame(width: 52, height: laneHeight, alignment: .bottom)
        .contentShape(Rectangle().inset(by: -8))
        // Relative to where the mouse goes down: a click alone never moves it.
        .gesture(DragGesture(minimumDistance: 3)
            .onChanged { drag in
                if start == nil {
                    model.holdFader()
                    start = model.faderPosition
                }
                model.dragFader(to: (start ?? 0) - Float(drag.translation.height / laneHeight))
            }
            .onEnded { _ in
                start = nil
                model.endDrag()
            })
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.returnToUnity() })
        .allowsHitTesting(enabled)
        .help("Trascina. Doppio clic: torna a 0 dB")
        .focusable(enabled, interactions: .activate)
        .onKeyPress(keys: [.upArrow, .rightArrow, .downArrow, .leftArrow, .pageUp, .pageDown, .return]) { press in
            switch press.key {
            case .upArrow, .rightArrow: model.nudgeFader(by: 0.5)
            case .downArrow, .leftArrow: model.nudgeFader(by: -0.5)
            case .pageUp: model.nudgeFader(by: 3)
            case .pageDown: model.nudgeFader(by: -3)
            default: model.returnToUnity()
            }
            return .handled
        }
        // For VoiceOver it is a slider in dB, one step at a time.
        .accessibilityRepresentation {
            Slider(value: Binding(
                get: { max(-96, model.decibels) },
                set: { model.nudgeFader(by: $0 > model.decibels ? 1 : -1) }), in: -96...10, step: 1) { Text("Fader principale") }
                .accessibilityValue(model.isConnected ? "\(Format.decibels(model.decibels)) dB" : String(localized: "sconosciuto"))
                .disabled(!enabled)
        }
        .accessibilityAction(named: "Torna a 0 dB") { model.returnToUnity() }
        .disabled(!enabled)
    }
}

struct MeterColumn: View {
    let model: OutputModel

    private static let marks: [(String, Double, Bool)] = [0.0, -6, -12, -20, -40, -60].map {
        (($0 < 0 ? "\u{2212}" : "") + String(Int(abs($0))), fraction($0), false)
    }

    private static func fraction(_ decibels: Double) -> Double { (decibels - Meter.floor) / -Meter.floor }

    var body: some View {
        let peak = model.meter.peak
        VStack(alignment: .leading, spacing: 0) {
            Text("Picco in uscita").font(.system(size: 14, weight: .semibold))
            BigNumber(
                text: !model.isConnected ? "—" : peak.map(Format.decibels) ?? String(localized: "silenzio"),
                unit: model.isConnected && peak != nil ? "dB" : nil)
            HStack(alignment: .top, spacing: 6) {
                bar(model.meter.left, name: "L")
                bar(model.meter.right, name: "R")
                Scale(marks: Self.marks).padding(.leading, 4)
            }
            .padding(.vertical, 14)
            ZStack {
                if model.isConnected && model.meter.hasClipped {
                    Button { model.clearClip() } label: {
                        Text("CLIP: azzera").fontWeight(.bold).foregroundStyle(.white)
                            .padding(.horizontal, 12).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.muteRed))
                    }
                    .buttonStyle(PressStyle())
                    .help("Azzera l'avviso")
                } else if model.isConnected {
                    Text("Nessun clip").font(.callout).foregroundStyle(Color.soft)
                }
            }
            .frame(height: 28)
            .padding(.top, 8)
        }
        .accessibilityElement(children: .contain)
    }

    private func bar(_ channel: Meter.Channel, name: String) -> some View {
        let level = model.isConnected ? Self.fraction(channel.level) : 0
        let held = model.isConnected ? Self.fraction(channel.held) : 0
        return ZStack(alignment: .bottom) {
            Color.edge.opacity(0.3)
            // Fixed colors by height, uncovered as the level rises.
            VStack(spacing: 0) {
                Color(light: 0xD5302A, dark: 0xE5483F).frame(height: laneHeight * 0.5 / 60)
                Color(light: 0xE08A00, dark: 0xE8962A).frame(height: laneHeight * 5.5 / 60)
                Color(light: 0x2EA34A, dark: 0x4FBF62)
            }
            .mask(alignment: .bottom) { Rectangle().frame(height: laneHeight * level) }
            if held > 0 {
                Rectangle().fill(.primary).frame(height: 3).offset(y: min(0, 3 - laneHeight * held))
            }
        }
        .frame(width: 18, height: laneHeight)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(alignment: .bottom) { Text(name).font(.callout).foregroundStyle(Color.soft).offset(y: 19) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Picco \(name)")
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityValue(channel.held > Meter.floor ? "\(Format.decibels(channel.held)) dB" : String(localized: "silenzio"))
    }
}
