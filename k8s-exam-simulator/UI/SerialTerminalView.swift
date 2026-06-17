//
//  SerialTerminalView.swift
//  k8s-exam-simulator
//

import AppKit
import SwiftUI

/// Serial console: shows `consoleOutput` and forwards keys via `onSendKey`.
struct SerialTerminalView: NSViewRepresentable {
    var consoleOutput: String
    var onSendKey: @MainActor (String?) -> Void

    final class Coordinator {
        var renderedUTF16Count = 0
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor.black
        scrollView.autohidesScrollers = false
        scrollView.borderType = .noBorder

        let textView = ConsoleNSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        textView.drawsBackground = true
        textView.backgroundColor = NSColor.black
        textView.textColor = NSColor.white
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? ConsoleNSTextView else { return }
        let send = onSendKey
        textView.onCharacters = { chars in
            Task { @MainActor in
                send(chars)
            }
        }
        let full = consoleOutput
        let fullUTF16 = full.utf16.count

        // Mutating the NSTextView synchronously here runs inside SwiftUI's layout pass and
        // triggers "NSHostingView is being laid out reentrantly" (which skips the pass and
        // can leave sibling views like the docs WKWebView blank). Defer AppKit mutations to
        // the next runloop tick; coordinator counters update synchronously so deferred
        // appends stay contiguous and ordered (main queue is FIFO).
        if fullUTF16 < context.coordinator.renderedUTF16Count {
            context.coordinator.renderedUTF16Count = 0
            DispatchQueue.main.async { textView.string = "" }
        }

        if fullUTF16 > context.coordinator.renderedUTF16Count {
            let start = String.Index(utf16Offset: context.coordinator.renderedUTF16Count, in: full)
            let suffix = String(full[start...])
            context.coordinator.renderedUTF16Count = fullUTF16
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular),
                .foregroundColor: NSColor.white
            ]
            DispatchQueue.main.async {
                textView.textStorage?.append(NSAttributedString(string: suffix, attributes: attrs))
                textView.scrollToEndOfDocument(nil)
            }
        }
    }
}

private final class ConsoleNSTextView: NSTextView {
    var onCharacters: ((String?) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    /// Cmd+V — forward macOS clipboard into the serial stream rather than
    /// trying to paste into the (non-editable) text view.
    override func paste(_ sender: Any?) {
        guard let str = NSPasteboard.general.string(forType: .string) else { return }
        onCharacters?(str)
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            super.keyDown(with: event)
            return
        }
        if let payload = Self.terminalPayload(for: event) {
            onCharacters?(payload)
            return
        }
        super.keyDown(with: event)
    }

    /// Bytes for Linux serial + bash/readline: do not rely on `event.characters` alone (backspace can
    /// map to BS or wrong sequences; readline then echoes partial escapes like `[K`).
    private static func terminalPayload(for event: NSEvent) -> String? {
        switch event.keyCode {
        case 51: return "\u{7f}" // Backspace → DEL (matches typical stty erase ^?)
        case 117: return "\u{1b}[3~" // Forward delete
        case 36: return "\r" // Return
        case 48: return "\t" // Tab
        case 53: return "\u{1b}" // Escape
        case 123: return "\u{1b}[D" // Left
        case 124: return "\u{1b}[C" // Right
        case 125: return "\u{1b}[B" // Down
        case 126: return "\u{1b}[A" // Up
        default: break
        }
        guard let chars = event.characters, !chars.isEmpty else { return nil }
        if chars == "\u{8}" { return "\u{7f}" } // BS → DEL for Linux TTY
        return chars
    }
}
