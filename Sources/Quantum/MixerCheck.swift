// Debug only: `QUANTUM_FAKE=1 Quantum --check-mixer` uses the mixer with
// real mouse and keyboard events against the fake card, prints what happens
// and quits.

#if DEBUG
import AppKit
import FakeDaemon
import OutputModel
import UCNetCore

@MainActor
struct MixerCheck {
    let model: MixerModel
    let item: StatusItemController
    let cable: FakeCable

    /// How the mixer starts here; what was saved comes back at the end.
    private static let start = [MixerSetting.inputsOpen: true, MixerSetting.usbOpen: false, MixerSetting.outputsOpen: true, MixerSetting.showSends: true]

    func run() {
        let defaults = UserDefaults.standard, saved = Self.start.keys.map { ($0, defaults.object(forKey: $0)) }
        for (key, value) in Self.start { defaults.set(value, forKey: key) }
        Task {
            await check()
            for (key, value) in saved { defaults.set(value, forKey: key) }
            NSApp.terminate(nil)
        }
    }

    private func check() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        item.clicksElsewhere = 0
        defer { print("clicks elsewhere meanwhile, ignored:", item.clicksElsewhere ?? 0) }
        await pause(1.5)
        item.open()
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: "AXEnhancedUserInterface")
        await pause(1)
        guard let window = item.panelWindow, let view = window.contentView else { return print("no popover") }
        print("window:", window.frame.size, "key:", window.isKeyWindow, "visible:", window.occlusionState.contains(.visible))
        _ = view.accessibilityChildren()
        await pause(0.5)
        if CommandLine.arguments.contains("--tree") { item.printAccessibility(view) }

        await drag("In 1, Mandata a Out 3/4", by: CGSize(width: 40, height: 0))
        print("send dragged 40 points right:", model[.line(1)].decibels(.send1))
        await click("In 1, Mandata a Out 3/4", times: 2)
        print("double click, off:", model[.line(1)].value(.send1))
        await drag("In 4, Fader", by: CGSize(width: 0, height: 50))
        print("fader dragged 50 points down:", model[.line(4)].decibels(.volume))
        await click("In 4, Fader", times: 2)
        await pause(1.2)
        print("double click, 0 dB:", model[.line(4)].decibels(.volume))
        let before = frame("In 3, Muto")
        await click("In 3, Solo")
        print("solo:", model[.line(3)].isOn(.solo), "strips still:", before == frame("In 3, Muto"))
        model.clearSolo()
        let wide = window.frame
        await click("USB")
        print("USB opened, wider by:", window.frame.width - wide.width, "from", wide, "to", window.frame)
        await click("USB")
        print("closed again:", window.frame)
        await click("Mandate")
        print("sends hidden, shorter by:", wide.height - window.frame.height)
        await click("Mandate")
        print("shown again:", window.frame)
        await click("Ingressi")
        await click("Uscite")
        print("all closed:", window.frame.size, "input controls gone:", frame("Mandate") == nil)
        await click("Uscite")
        await click("Ingressi")
        print("open again:", window.frame.size == wide.size, "input controls back:", frame("Mandate") != nil)
        for n in [1, 7] {
            await click("In \(n), In \(n + 1), Stereo")
            await pause(1.5)
            print("\(n) and \(n + 1) linked by the button:", model.inputStrips.contains { $0.number == n && $0.isLinked })
            await click("In \(n), In \(n + 1), Stereo")
            print("split again:", model.inputStrips.contains { $0.number == n + 1 })
        }
        await click("In 5: nome, icona e colore")
        await click("Coppia stereo con In 6")
        await pause(1.5)
        await escape()
        print("editor closed by Esc:", inner == nil, "mixer still open:", window.isVisible)
        print("5 and 6 linked:", model.inputStrips.contains { $0.number == 5 && $0.isLinked })
        await click("Scrivi il valore: In 2, Fader")
        await type("-6\r")
        await pause(0.4)
        print("typed -6:", model[.line(2)].decibels(.volume))
        await click("Out 5/6, Mono")
        print("output mono:", model[.output(2)].isOn(.mono))
        await click("In 1: nome, icona e colore")
        await type("Voce\r")
        await pause(0.4)
        print("renamed:", model[.line(1)].name)
        if inner != nil { await escape() }
        await click("Impostazioni")
        print("settings:", inner?.frame.size ?? .zero, "quit is there:", frame("Esci da Quantum") != nil)
        await escape()
        print("closed by Esc:", inner == nil, "mixer still open:", window.isVisible)
        await click("Out 3/4, Muto")
        await click("Main L/R, Muto")
        await click("Mixer")
        print("question:", item.isAsking)
        await escape()
        print("Esc answers no:", !item.isAsking && window.isVisible && model.isMixerOn)
        await click("Main L/R, Muto")
        await escape()
        print("Esc closes the mixer:", !window.isVisible)
        item.open()
        await pause(1)

        cable.setPlugged(false)
        await pause(1)
        print("cable out, mixer and icon gone:", !window.isVisible && !item.isIconVisible)
        item.openAnyway()
        await pause(1)
        print("opened from the Finder:", window.isVisible && item.isIconVisible)
        await escape()
        print("closed, icon gone:", !window.isVisible && !item.isIconVisible)
        cable.setPlugged(true)
        await pause(1.5)
        print("cable in, icon back:", item.isIconVisible, "connected:", model.isConnected)
        item.open()
        await pause(1)
        if CommandLine.arguments.contains("--no-cpu") { return }
        model.setVisible(true)  // also with a locked screen
        let used = await cpu(6)
        print(String(format: "CPU with the mixer open: %.1f%%", used))
        item.close()
        await pause(2)
        let hidden = await cpu(5)
        print(String(format: "CPU with the mixer closed: %.1f%%", hidden))
    }

    /// A name, a value or the settings, open above the mixer.
    private var inner: NSWindow? { NSApp.windows.last { $0.isVisible && $0.className.contains("Popover") && $0 !== item.panelWindow } }

    private func escape() async {
        guard let window = inner ?? item.panelWindow, let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false, keyCode: 53) else { return }
        NSApp.postEvent(event, atStart: false)
        await pause(0.7)
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    /// Percent of one core.
    private func cpu(_ seconds: Double) async -> Double {
        func used() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        }
        let start = used()
        await pause(seconds)
        return (used() - start) / seconds * 100
    }

    // MARK: Events

    /// On screen, from the accessibility tree.
    private func frame(_ label: String) -> NSRect? {
        guard let view = item.panelWindow?.contentView else { return nil }
        // A popover first: it is in front.
        var queue: [NSObject] = [inner?.contentView, view].compactMap { $0 }
        while !queue.isEmpty {
            let element = queue.removeFirst()
            func read(_ name: String) -> Any? { element.responds(to: NSSelectorFromString(name)) ? element.value(forKey: name) : nil }
            if read("accessibilityLabel") as? String == label, let frame = read("accessibilityFrame") as? NSRect { return frame }
            queue += (read("accessibilityChildren") as? [Any] ?? []).compactMap { $0 as? NSObject }
        }
        print("NOT FOUND:", label)
        return nil
    }

    private func mouse(_ type: NSEvent.EventType, _ point: NSPoint, clicks: Int = 1) async {
        let inner = inner.flatMap { $0.frame.contains(point) ? $0 : nil }
        guard let window = inner ?? item.panelWindow, let event = NSEvent.mouseEvent(
            with: type, location: window.convertPoint(fromScreen: point), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: clicks, pressure: 1) else { return }
        NSApp.postEvent(event, atStart: false)
        await pause(0.03)
    }

    private func click(_ label: String, times: Int = 1) async {
        guard let frame = frame(label) else { return }
        let point = NSPoint(x: frame.midX, y: frame.midY)
        for n in 1...times { await mouse(.leftMouseDown, point, clicks: n); await mouse(.leftMouseUp, point, clicks: n) }
        await pause(0.5)
    }

    private func drag(_ label: String, by distance: CGSize) async {
        guard let frame = frame(label) else { return }
        let start = NSPoint(x: frame.midX, y: frame.midY)
        func point(_ part: CGFloat) -> NSPoint { NSPoint(x: start.x + distance.width * part, y: start.y - distance.height * part) }
        await mouse(.leftMouseDown, start)
        for step in 1...10 { await mouse(.leftMouseDragged, point(CGFloat(step) / 10)) }
        await mouse(.leftMouseUp, point(1))
        await pause(0.5)
    }

    /// Replaces what is in the focused field.
    private func type(_ text: String) async {
        // The popover, or with a locked screen nothing would be the key window.
        guard let window = inner ?? NSApp.keyWindow else { return print("no window to type in") }
        print("typing in:", window.className, "key:", window.isKeyWindow, window.firstResponder?.className ?? "nothing")
        window.firstResponder?.tryToPerform(#selector(NSText.selectAll(_:)), with: nil)
        for character in text {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: String(character),
                    charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: character == "\r" ? 36 : 0)
                if let event { window.sendEvent(event) }
            }
            await pause(0.02)
        }
    }
}
#endif
