// Debug only: `QUANTUM_FAKE=1 Quantum --check-mixer` uses the mixer window with
// real mouse and keyboard events against the fake card, prints what happens
// and quits.

#if DEBUG
import AppKit
import OutputModel
import UCNetCore

@MainActor
struct MixerCheck {
    let model: MixerModel
    let item: StatusItemController

    /// How the window starts here; what was saved comes back at the end.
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
        await pause(1.5)
        item.openMixer()
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: "AXEnhancedUserInterface")
        await pause(1)
        guard let window = item.mixerWindow.window, let view = window.contentView else { return print("no window") }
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
        // From the least height, where growing twice would show.
        var least = window.frame
        least.size.height = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).height
        window.setFrame(least, display: true)
        let wide = window.frame
        await click("USB")
        print("USB opened, wider by:", window.frame.width - wide.width, "from", wide, "to", window.frame)
        await click("USB")
        print("closed again:", window.frame)
        await click("Mandate")
        print("sends hidden, shorter by:", wide.height - window.frame.height)
        await click("Mandate")
        print("shown again:", window.frame)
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
        for popover in NSApp.windows where popover.className.contains("Popover") { popover.close() }
        await pause(0.5)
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
        await click("In 7, Pan")
        window.makeFirstResponder(nil)

        if CommandLine.arguments.contains("--no-cpu") { return }
        model.setVisible(true, for: .window)  // also with a locked screen
        let used = await cpu(6)
        print(String(format: "CPU with the window open: %.1f%%", used))
        window.orderOut(nil)
        await pause(1)
        let hidden = await cpu(3)
        print(String(format: "CPU with the window hidden: %.1f%%", hidden))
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
        guard let view = item.mixerWindow.window?.contentView else { return nil }
        // A popover first: it is in front.
        var queue: [NSObject] = NSApp.windows.filter { $0.isVisible && $0.className.contains("Popover") }.compactMap(\.contentView) + [view]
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
        let popover = NSApp.windows.last { $0.isVisible && $0.className.contains("Popover") && $0.frame.contains(point) }
        guard let window = popover ?? item.mixerWindow.window, let event = NSEvent.mouseEvent(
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
        let popover = NSApp.windows.last { $0.isVisible && $0.className.contains("Popover") }
        guard let window = popover ?? NSApp.keyWindow else { return print("no window to type in") }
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
