import AppKit
import SwiftUI
import YogoCore
import YogoHID

struct MainConsoleView: View {
    @Bindable var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationSplitView {
            List(ConsoleSection.allCases, selection: $coordinator.selectedSection) { section in
                Label(section.title, systemImage: section.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.vertical, 3)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                sidebarFooter
                    .padding(.horizontal, 10)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
            }
            .navigationSplitViewColumnWidth(min: 186, ideal: 204, max: 232)
        } detail: {
            Group {
                switch coordinator.selectedSection {
                case .overview:
                    OverviewView(coordinator: coordinator)
                case .controlsAndScenes:
                    ControlsAndScenesView(coordinator: coordinator)
                case .lightingStudio:
                    LightingStudioView(coordinator: coordinator)
                case .aiAndWidgets:
                    AIAndWidgetsView(coordinator: coordinator)
                case .settings:
                    SettingsAndDiagnosticsView(coordinator: coordinator)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                (colorScheme == .dark
                    ? Color(red: 0.085, green: 0.090, blue: 0.105)
                    : Color(nsColor: .windowBackgroundColor)),
                ignoresSafeAreaEdges: .all
            )
            .toolbarBackground(.hidden, for: .windowToolbar)
            .navigationTitle(coordinator.selectedSection.title)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    transportMenu

                    Button {
                        Task { await coordinator.readDeviceSnapshot() }
                    } label: {
                        Label("只读刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(
                        coordinator.isBusy
                            || !coordinator.availableTransports.contains(coordinator.selectedTransport)
                            || coordinator.engineStatus.phase == .active
                    )
                    .help("只读读取设备信息与当前灯效模式")

                    if coordinator.engineStatus.phase == .active || coordinator.engineStatus.hasPendingRecovery {
                        Button {
                            Task { await coordinator.recoverOrRestore() }
                        } label: {
                            Label("恢复原厂", systemImage: "arrow.counterclockwise")
                        }
                        .tint(coordinator.engineStatus.hasPendingRecovery ? .orange : .primary)
                        .disabled(coordinator.isBusy)
                        .help("停止软件接管并恢复原厂板载灯效")
                    }
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear {
            YogoAppDelegate.shared?.consoleWindowDidAppear()
        }
        .onDisappear {
            YogoAppDelegate.shared?.consoleWindowDidDisappear()
        }
        .task {
            coordinator.refreshPermissions()
            coordinator.refreshHookStatus()
            await coordinator.refreshLogs()
        }
    }

    private var transportMenu: some View {
        let online = coordinator.availableTransports.contains(coordinator.selectedTransport)
        return Menu {
            ForEach(YogoTransport.allCases, id: \.self) { transport in
                let isAvailable = coordinator.availableTransports.contains(transport)
                Button {
                    Task { await coordinator.selectTransport(transport) }
                } label: {
                    HStack {
                        Text("\(transport.label)\(isAvailable ? "（已连接）" : "（未检测到）")")
                        if coordinator.selectedTransport == transport {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(online ? Color.green : Color.secondary)
                    .frame(width: 7, height: 7)
                Text(coordinator.selectedTransport.label)
                    .font(.system(size: 12, weight: .medium))
            }
        }
        .help("切换目标连接通道")
    }

    private var sidebarFooter: some View {
        let online = coordinator.availableTransports.contains(coordinator.selectedTransport)
        return HStack(spacing: 9) {
            Circle()
                .fill(online ? Color.green : Color.secondary.opacity(0.6))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(online ? coordinator.selectedTransport.label : "设备未连接")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(sidebarSubtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .liquidGlassTile(isActive: false, cornerRadius: 10)
    }

    private var sidebarSubtitle: String {
        if let snapshot = coordinator.deviceSnapshot {
            return "固件 \(snapshot.info.firmwareVersion) · 协议 \(snapshot.info.protocolVersion)"
        }
        switch coordinator.engineStatus.phase {
        case .idle: return "原厂板载模式"
        case .active: return "软件接管中"
        case .recoveryPending: return "存在待恢复快照"
        case .suspendedForSleep: return "系统休眠挂起"
        case .error: return "通道异常"
        }
    }
}
