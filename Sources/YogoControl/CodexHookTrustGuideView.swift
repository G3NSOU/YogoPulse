import AppKit
import SwiftUI
import YogoCore

/// Native SwiftUI illustrated trust walkthrough for Codex CLI/Desktop `/hooks` approval,
/// rendered directly inside the Codex card in 「Hooks管理」 without external images.
struct CodexHookTrustGuideView: View {
    let state: CodexHookInstallState

    @State private var copiedCommand = false
    @State private var copyResetTask: Task<Void, Never>?

    private var isFullyTrusted: Bool {
        state == .enabled
    }

    private var badgeText: String {
        switch state {
        case .enabled:
            "10/10 已信任"
        case .pendingTrust(let trusted, let installed):
            "待信任 \(trusted)/\(installed)"
        case .partial(let installed, let expected):
            "已写入 \(installed)/\(expected)"
        case .notInstalled:
            "未写入"
        case .missingConfigFile:
            "待初始化"
        }
    }

    private var badgeColor: Color {
        isFullyTrusted
            ? Color(red: 0.25, green: 0.85, blue: 0.50)
            : Color(red: 0.98, green: 0.65, blue: 0.20)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            stepsList
            terminalSchematic
            quickActionsRow
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    // MARK: - 3-Step Walkthrough

    private var stepsList: some View {
        VStack(alignment: .leading, spacing: 7) {
            stepRow(
                number: "1",
                title: "写入规则",
                detail: "点击上方「启用」，将 10 条事件规则安全写入 ~/.codex/hooks.json（保留现有条目）。",
                isDone: isFullyTrusted || {
                    if case .pendingTrust = state { return true }
                    return false
                }()
            )
            stepRow(
                number: "2",
                title: "终端放行",
                detail: "打开终端运行 codex，输入 /hooks 并选择「全部信任」（Codex 会写入 ~/.codex/config.toml）。",
                isDone: isFullyTrusted
            )
            stepRow(
                number: "3",
                title: "刷新生效",
                detail: "回到此处点「刷新状态」，变为绿色已启用（10/10）即可实时联动；放行前由会话日志自动兜底。",
                isDone: isFullyTrusted
            )
        }
    }

    private func stepRow(number: String, title: String, detail: String, isDone: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ZStack {
                Circle()
                    .fill(isDone ? Color.green.opacity(0.18) : Color.accentColor.opacity(0.16))
                    .frame(width: 18, height: 18)
                if isDone {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.green)
                } else {
                    Text(number)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Native macOS Terminal Schematic

    private var terminalSchematic: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Title bar with macOS traffic lights
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 8, height: 8)
                    Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 8, height: 8)
                    Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 8, height: 8)
                }

                Spacer(minLength: 4)

                Text("zsh — codex")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.68))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(badgeText)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(badgeColor.opacity(0.16)))
                    .overlay(Capsule().strokeBorder(badgeColor.opacity(0.35), lineWidth: 0.6))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.05))

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)

            // Terminal body
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("%")
                        .foregroundStyle(Color(red: 0.35, green: 0.90, blue: 0.55))
                    Text("codex")
                        .foregroundStyle(Color.white.opacity(0.95))
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11, weight: .medium, design: .monospaced))

                HStack(spacing: 6) {
                    Text("›")
                        .foregroundStyle(Color(red: 0.42, green: 0.78, blue: 1.0))
                    Text("/hooks")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(red: 0.56, green: 0.88, blue: 1.0))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color(red: 0.25, green: 0.65, blue: 1.0).opacity(0.20))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(Color(red: 0.42, green: 0.78, blue: 1.0).opacity(0.45), lineWidth: 0.6)
                        )
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11, design: .monospaced))

                // Simulated Codex /hooks review panel
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(isFullyTrusted ? "Trusted hooks" : "Pending hooks")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.86))
                        Text("· ~/.codex/hooks.json (10)")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.48))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }

                    Rectangle()
                        .fill(Color.white.opacity(0.08))
                        .frame(height: 0.8)
                        .padding(.vertical, 1)

                    terminalHookRow(eventName: "UserPromptSubmit")
                    terminalHookRow(eventName: "PermissionRequest")
                    terminalHookRow(eventName: "Stop")

                    Text("  … 及其他 7 项 YogoPulse 规则")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .padding(.top, 1)

                    // Highlighted "Trust all" action row
                    HStack(spacing: 6) {
                        Text("❯ [✓] Trust all pending hooks（全部信任）")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color(red: 0.56, green: 0.96, blue: 0.70))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)

                        Spacer(minLength: 4)

                        Text("⏎")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color(red: 0.65, green: 0.98, blue: 0.78))
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .fill(Color.white.opacity(0.10))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .strokeBorder(Color(red: 0.42, green: 0.90, blue: 0.60).opacity(0.45), lineWidth: 0.6)
                            )
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(red: 0.14, green: 0.58, blue: 0.34).opacity(0.26))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color(red: 0.32, green: 0.88, blue: 0.56).opacity(0.50), lineWidth: 0.8)
                    )
                    .padding(.top, 3)
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(0.035))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                )
            }
            .padding(10)
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 0.085, green: 0.095, blue: 0.125))
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.9)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Codex 终端 /hooks 信任示意图")
    }

    private func terminalHookRow(eventName: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: isFullyTrusted ? "checkmark.circle.fill" : "circle.fill")
                .font(.system(size: isFullyTrusted ? 8.5 : 6))
                .foregroundStyle(badgeColor)
                .frame(width: 10)
            Text(eventName)
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.90))
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("yogopulse-cli event")
                .font(.system(size: 8.8, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.45))
                .lineLimit(1)
        }
    }

    // MARK: - Quick Actions

    private var quickActionsRow: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            Button {
                copyCodexCommand()
            } label: {
                Label(copiedCommand ? "已复制" : "复制 codex", systemImage: copiedCommand ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                openTerminalApp()
            } label: {
                Label("打开终端", systemImage: "terminal")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private func copyCodexCommand() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString("codex", forType: .string)

        copyResetTask?.cancel()
        copiedCommand = true
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            copiedCommand = false
        }
    }

    private func openTerminalApp() {
        let terminalURL = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: terminalURL, configuration: configuration) { _, _ in }
    }
}
