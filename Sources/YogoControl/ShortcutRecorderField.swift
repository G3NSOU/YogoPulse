import AppKit
import SwiftUI
import YogoCore

/// Native macOS-style keystroke capture field that records any pressed key (and modifiers)
/// directly into `(keyCode, modifiers)`. Built to be reused for v1.4 onboard key remapping.
struct ShortcutRecorderField: View {
    @Binding var keyCode: UInt16
    @Binding var modifiers: Set<ActionModifier>
    var includeModifiersInDisplay: Bool = true
    var placeholder: String = "点击后按下按键…"
    var onCaptured: ((UInt16, Set<ActionModifier>) -> Void)? = nil

    @State private var isRecording = false

    private var displayValue: String {
        if includeModifiersInDisplay {
            return MacKeyCodeCatalog.formatShortcut(keyCode: keyCode, modifiers: modifiers)
        }
        return MacKeyCodeCatalog.label(for: keyCode)
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                isRecording.toggle()
            } label: {
                HStack(spacing: 6) {
                    if isRecording {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6, height: 6)
                        Text("按下按键或组合键…")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(1)
                    } else {
                        Text(displayValue)
                            .font(.callout.monospaced().weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: isRecording ? "record.circle" : "keyboard")
                        .font(.caption)
                        .foregroundStyle(isRecording ? Color.accentColor : Color.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(minWidth: 148, maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isRecording ? Color.accentColor.opacity(0.11) : Color.primary.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            isRecording ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.14),
                            lineWidth: isRecording ? 1.2 : 0.7
                        )
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isRecording ? "按下任意按键或组合键即可录入；点击外部或右侧 × 取消" : "点击后按下任意按键或组合键即可录入")
            .background(
                ShortcutEventMonitorProbe(
                    isRecording: $isRecording,
                    onCapture: { capturedCode, capturedMods in
                        keyCode = capturedCode
                        modifiers = capturedMods
                        isRecording = false
                        onCaptured?(capturedCode, capturedMods)
                    }
                )
            )

            if isRecording {
                Button {
                    isRecording = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("取消录制")
            }
        }
        .onDisappear {
            isRecording = false
        }
    }
}

/// Invisible AppKit anchor that installs a local event monitor only while recording and uses
/// its own view bounds to cancel cleanly on clicks outside the recorder field.
private struct ShortcutEventMonitorProbe: NSViewRepresentable {
    @Binding var isRecording: Bool
    let onCapture: (UInt16, Set<ActionModifier>) -> Void

    func makeNSView(context: Context) -> ProbeNSView {
        let view = ProbeNSView()
        view.onCapture = onCapture
        view.onCancel = {
            DispatchQueue.main.async {
                self.isRecording = false
            }
        }
        return view
    }

    func updateNSView(_ nsView: ProbeNSView, context: Context) {
        nsView.onCapture = onCapture
        nsView.onCancel = {
            DispatchQueue.main.async {
                self.isRecording = false
            }
        }
        nsView.setMonitoringActive(isRecording)
    }

    static func dismantleNSView(_ nsView: ProbeNSView, coordinator: ()) {
        nsView.setMonitoringActive(false)
    }

    final class ProbeNSView: NSView {
        var onCapture: ((UInt16, Set<ActionModifier>) -> Void)?
        var onCancel: (() -> Void)?
        nonisolated(unsafe) private var monitor: Any?

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        func setMonitoringActive(_ active: Bool) {
            if active {
                installMonitorIfNeeded()
            } else {
                removeMonitor()
            }
        }

        private func installMonitorIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
                guard let self else { return event }
                if event.type == .leftMouseDown {
                    let point = self.convert(event.locationInWindow, from: nil)
                    if event.window == self.window && self.bounds.contains(point) {
                        return event
                    }
                    self.removeMonitor()
                    self.onCancel?()
                    return event
                }
                if event.type == .keyDown {
                    let keyCode = event.keyCode
                    let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
                    var mods: Set<ActionModifier> = []
                    if flags.contains(.command) { mods.insert(.command) }
                    if flags.contains(.control) { mods.insert(.control) }
                    if flags.contains(.option) { mods.insert(.option) }
                    if flags.contains(.shift) { mods.insert(.shift) }
                    self.removeMonitor()
                    let capture = self.onCapture
                    DispatchQueue.main.async {
                        capture?(keyCode, mods)
                    }
                    return nil // Swallow keyDown so combos like Cmd+W / Cmd+Q don't fire while recording.
                }
                return event
            }
        }

        private func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}
