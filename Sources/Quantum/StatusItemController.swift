// The menu bar icon and the popover with the panel. The way the popover opens
// and closes comes from RoomEQ (StatusItemController.swift), where the reasons
// are explained: every close is decided here, because on macOS 26 AppKit's own
// `.transient` behaviour fights with the click on the icon.

import AppKit
import Observation
import OutputModel
import SwiftUI

@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let model: OutputModel
    private let login = LoginItem()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var monitors: [Any] = []

    let mixerWindow: MixerWindow

    init(model: OutputModel) {
        self.model = model
        mixerWindow = MixerWindow(model: model)
        super.init()
        let host = NSHostingController(rootView: PanelView(model: model, login: login, openMixer: { [weak self] in self?.openMixer() }))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .applicationDefined
        popover.delegate = self
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)
        observeIcon()
        // Activation can arrive after the popover is shown.
        NotificationCenter.default.addObserver(
            self, selector: #selector(makePanelKey), name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    private func observeIcon() {
        withObservationTracking {
            statusItem.button?.image = OutputIcon.image(for: model.look)
            statusItem.button?.setAccessibilityLabel("Quantum: \(model.statusText)")
            statusItem.button?.toolTip = "Quantum: \(model.statusText)"
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeIcon() }
        }
    }

    // MARK: Popover

    private var panelWindow: NSWindow? { popover.contentViewController?.view.window }

    func openMixer() {
        popover.close()
        mixerWindow.show()
    }

    @objc private func toggle() {
        guard let button = statusItem.button else { return }
        guard !popover.isShown else { return popover.close() }
        login.refresh()
        model.setPanelVisible(true)
        NSApp.activateNow()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        makePanelKey()
        button.highlight(true)
        installMonitors()
        DispatchQueue.main.async { [weak self] in self?.makePanelKey() }
    }

    @objc private func makePanelKey() {
        guard popover.isShown, let window = panelWindow, !window.isKeyWindow else { return }
        window.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        model.setPanelVisible(false)
        statusItem.button?.highlight(false)
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    #if DEBUG
    /// Opens and closes the panel as a click would, prints the result, quits.
    func checkPopover() {
        Task {
            for round in 1...2 {
                try? await Task.sleep(for: .seconds(1.5))
                statusItem.button?.performClick(nil)
                try? await Task.sleep(for: .seconds(1))
                print("round", round, "open:", popover.isShown, "key:", panelWindow?.isKeyWindow ?? false,
                      "status:", model.status, "meter:", model.meter.peak != nil, "size:", popover.contentSize)
                statusItem.button?.performClick(nil)
                try? await Task.sleep(for: .seconds(1))
                print("closed:", !popover.isShown, "monitors removed:", monitors.isEmpty)
            }
            await checkFader()
            if let view = popover.contentViewController?.view {
                // As a screen reader does: only then SwiftUI builds the elements.
                let setter = NSSelectorFromString("accessibilitySetValue:forAttribute:")
                NSApp.perform(setter, with: NSNumber(true), with: "AXEnhancedUserInterface")
                _ = view.accessibilityChildren()
                try? await Task.sleep(for: .seconds(0.5))
                printAccessibility(view)
                if let slider = find("AXSlider", in: view) {
                    for name in ["accessibilityPerformDecrement", "accessibilityPerformIncrement"] {
                        slider.perform(NSSelectorFromString(name))
                        try? await Task.sleep(for: .seconds(0.5))
                        print("slider,", name, model.decibels)
                    }
                }
                if let mute = find("AXCheckBox", in: view) {
                    mute.perform(NSSelectorFromString("accessibilityPerformPress"))
                    try? await Task.sleep(for: .seconds(0.5))
                    print("first button pressed, muted:", model.isMuted)
                }
            }
            NSApp.terminate(nil)
        }
    }

    /// What VoiceOver finds in the panel. SwiftUI's elements answer the
    /// messages of NSAccessibility without declaring the protocol.
    func printAccessibility(_ element: NSObject, depth: Int = 0) {
        func read(_ name: String) -> Any? {
            element.responds(to: NSSelectorFromString(name)) ? element.value(forKey: name) : nil
        }
        let texts = ["accessibilityRole", "accessibilityLabel", "accessibilityValue", "accessibilityValueDescription"].map { name in
            read(name).map { "\($0)" } ?? ""
        }
        let isEnabled = (read("isAccessibilityEnabled") as? Bool) ?? true
        print("AX", String(repeating: "  ", count: depth) + texts.joined(separator: " | "), isEnabled ? "" : "(disabled)")
        guard depth < 12 else { return }
        for case let child as NSObject in read("accessibilityChildren") as? [Any] ?? [] {
            printAccessibility(child, depth: depth + 1)
        }
    }

    private func find(_ role: String, in element: NSObject) -> NSObject? {
        if (element.value(forKey: "accessibilityRole") as? String) == role { return element }
        for case let child as NSObject in element.value(forKey: "accessibilityChildren") as? [Any] ?? [] {
            if let found = find(role, in: child) { return found }
        }
        return nil
    }

    /// Real mouse events on the fader (fake card only).
    private func checkFader() async {
        guard ProcessInfo.processInfo.environment["QUANTUM_FAKE"] == "1" else { return }
        statusItem.button?.performClick(nil)
        try? await Task.sleep(for: .seconds(1))
        guard let view = popover.contentViewController?.view, let window = view.window else { return }
        func mouse(_ type: NSEvent.EventType, _ fromTop: CGFloat, clicks: Int = 1) async {
            let y = view.isFlipped ? fromTop : view.bounds.height - fromTop
            let event = NSEvent.mouseEvent(
                with: type, location: view.convert(NSPoint(x: 42, y: y), to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: clicks, pressure: 1)
            if let event { NSApp.postEvent(event, atStart: false) }
            try? await Task.sleep(for: .milliseconds(30))
        }
        await mouse(.leftMouseDown, 420); await mouse(.leftMouseUp, 420)
        try? await Task.sleep(for: .seconds(0.6))
        print("after a click on the track:", model.decibels)
        await mouse(.leftMouseDown, 283)
        for y in stride(from: 288.0, through: 343, by: 5) { await mouse(.leftMouseDragged, y) }
        await mouse(.leftMouseUp, 343)
        try? await Task.sleep(for: .seconds(0.6))
        print("after dragging 60 points down:", model.decibels)
        for clicks in 1...2 { await mouse(.leftMouseDown, 343, clicks: clicks); await mouse(.leftMouseUp, 343, clicks: clicks) }
        try? await Task.sleep(for: .seconds(0.5))
        print("half a second after a double click:", model.decibels)
        try? await Task.sleep(for: .seconds(1))
        print("then:", model.decibels)
    }
    #endif

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        // Clicks in other apps.
        let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] _ in Task { @MainActor in self?.popover.close() }
        }
        // Esc, unless a question in the panel uses it.
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            nonisolated(unsafe) let event = event
            let swallow = MainActor.assumeIsolated {
                guard let self, event.keyCode == 53, let window = self.panelWindow, event.window === window else { return false }
                if self.model.question != nil { self.model.answer(false) } else { self.popover.close() }
                return true
            }
            return swallow ? nil : event
        }
        // Clicks in the mixer window.
        let inside = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            nonisolated(unsafe) let event = event
            MainActor.assumeIsolated { if let self, let window = self.mixerWindow.window, event.window === window { self.popover.close() } }
            return event
        }
        monitors = [outside, inside, escape].compactMap { $0 }
    }
}

/// `activate()` does not guarantee activation, and the first click in the
/// panel would be lost; the deprecated call does. Hidden behind a protocol to
/// avoid the warning.
@MainActor
private protocol ForcedActivation {
    func activate(ignoringOtherApps flag: Bool)
}

extension NSApplication: ForcedActivation {
    func activateNow() { (self as ForcedActivation).activate(ignoringOtherApps: true) }
}
