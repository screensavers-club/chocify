import AppKit
import ApplicationServices

// Finds the spot the HUD should stay clear of: the text caret of the focused app when
// Accessibility exposes it, otherwise the mouse pointer. Rects are in Cocoa screen
// coordinates (origin bottom-left of the primary screen).
enum Avoid {
    private static let system: AXUIElement = {
        let el = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(el, 0.1) // never stall the HUD on a hung app
        return el
    }()

    /// Asks for Accessibility access once; without it the HUD falls back to the mouse pointer.
    static func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Where the last target came from ("caret", "field", "mouse", "mouse (no access)"), for debugging.
    private(set) static var source = ""
    // Debug log: `defaults write studio.screensavers.chocofi-hud debug -bool true`, restart the HUD,
    // then `tail -f ~/Library/Logs/ChocofiHUD.log`. (Launching from a terminal would make macOS check
    // the terminal's Accessibility permission instead of the HUD's, so this goes to a file.)
    private static var debug: Bool {
        ProcessInfo.processInfo.environment["CHOCOFI_DEBUG"] != nil || UserDefaults.standard.bool(forKey: "debug")
    }
    private static let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/ChocofiHUD.log")
    private static func write(_ line: String) {
        let data = Data((ISO8601DateFormatter().string(from: Date()) + " " + line + "\n").utf8)
        if let h = try? FileHandle(forWritingTo: logURL) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? data.write(to: logURL) }
    }

    static func target() -> NSRect {
        if AXIsProcessTrusted(), let r = caretRect() { log(r); return r }
        source = AXIsProcessTrusted() ? "mouse" : "mouse (no access)"
        let m = NSEvent.mouseLocation
        let r = NSRect(x: m.x - 12, y: m.y - 12, width: 24, height: 24)
        log(r)
        return r
    }

    private static var lastLog = ""
    private static func log(_ r: NSRect) {
        guard debug else { return }
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        let line = "avoid: \(source) in \(app) at \(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))"
        if line != lastLog { write(line); lastLog = line }
    }

    // Electron apps (Slack, VS Code, Discord, Notion…) build their accessibility tree only after an
    // assistive app sets AXManualAccessibility on them. Ask each frontmost app once; apps that
    // don't know the attribute just return an error. Not AXEnhancedUserInterface: that one
    // breaks window animations in some apps.
    private static var askedPids = Set<pid_t>()
    private static func enableAccessibility() {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, !askedPids.contains(pid) else { return }
        askedPids.insert(pid)
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 0.1)
        let err = AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if debug { write("avoid: AXManualAccessibility for \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"): \(err == .success ? "on" : "unsupported (\(err.rawValue))")") }
    }

    private static func caretRect() -> NSRect? {
        enableAccessibility()
        guard let el: AXUIElement = copy(system, kAXFocusedUIElementAttribute) else { return nil }
        if let rangeValue: AXValue = copy(el, kAXSelectedTextRangeAttribute) {
            var range = CFRange()
            if AXValueGetValue(rangeValue, .cfRange, &range) {
                // an empty selection often reports a zero rect; the character before the caret doesn't
                var tries = [range]
                if range.location > 0 { tries.append(CFRange(location: range.location - 1, length: 1)) }
                for var r in tries {
                    guard let v = AXValueCreate(.cfRange, &r),
                          let b: AXValue = copyParam(el, kAXBoundsForRangeParameterizedAttribute, v) else { continue }
                    var rect = CGRect.zero
                    if AXValueGetValue(b, .cgRect, &rect), rect.height > 0, rect.origin != .zero {
                        rect.size.width = max(rect.width, 2)
                        source = "caret"
                        return cocoa(rect)
                    }
                }
            }
        }
        // Chromium/Electron (Slack, Chrome, VS Code…) answer the text-marker API that VoiceOver uses
        if let r = markerCaret(el) { source = "caret (marker)"; return cocoa(r) }
        // no caret: use the focused element itself if it's a text box, not a whole editor or window
        if let pv: AXValue = copy(el, kAXPositionAttribute), let sv: AXValue = copy(el, kAXSizeAttribute) {
            var p = CGPoint.zero, s = CGSize.zero
            if AXValueGetValue(pv, .cgPoint, &p), AXValueGetValue(sv, .cgSize, &s), s.height > 0, s.height < 300 {
                source = "field"
                return cocoa(CGRect(origin: p, size: s))
            }
        }
        return nil
    }

    // Caret bounds via text markers: the selected marker range, or if that's collapsed to a zero
    // rect, the range from the character before the caret up to the caret.
    private static func markerCaret(_ el: AXUIElement) -> CGRect? {
        guard let sel: CFTypeRef = copy(el, "AXSelectedTextMarkerRange") else { return nil }
        func bounds(_ range: CFTypeRef) -> CGRect? {
            guard let b: AXValue = copyParam(el, "AXBoundsForTextMarkerRange", range) else { return nil }
            var rect = CGRect.zero
            guard AXValueGetValue(b, .cgRect, &rect), rect.height > 0, rect.origin != .zero else { return nil }
            rect.size.width = max(rect.width, 2)
            return rect
        }
        if let r = bounds(sel) { return r }
        guard let start: CFTypeRef = copyParam(el, "AXStartTextMarkerForTextMarkerRange", sel),
              let prev: CFTypeRef = copyParam(el, "AXPreviousTextMarkerForTextMarker", start),
              let range: CFTypeRef = copyParam(el, "AXTextMarkerRangeForUnorderedTextMarkers", [prev, start] as CFArray)
        else { return nil }
        return bounds(range)
    }

    // AX uses top-left origin of the primary screen; Cocoa uses bottom-left.
    private static func cocoa(_ r: CGRect) -> NSRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }

    private static func copy<T>(_ el: AXUIElement, _ attr: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
        return v as? T
    }

    private static func copyParam<T>(_ el: AXUIElement, _ attr: String, _ param: CFTypeRef) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, attr as CFString, param, &v) == .success else { return nil }
        return v as? T
    }
}
