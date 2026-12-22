import SwiftUI
import YogoCore
import YogoHID

struct MainConsoleView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(ConsoleSection.allCases, selection: $coordinator.selectedSection) { section in
                    Label(section.title, systemImage: section.systemImage)
                        .font(.system(size: 13, weight: .medium))
                        .padding(.vertical, 3)
                        .tag(section)
                }
                .listStyle(.sidebar)

                Divider()
                    .opacity(0.4)

                sidebarFooter
                    .padding(12)
            }
            .navigationSplitViewColumnWidth(min: 188, ideal: 204, max: 230)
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
                    .help("只读读取设备信息与 0x14 模式快照")

                    if coordinator.engineStatus.phase == .active || coordinator.engineStatus.hasPendingRecovery {
                        Button {
                            Task { await coordinator.recoverOrRestore() }
                        } label: {
                            Label("恢复原厂", systemImage: "arrow.counterclockwise")
                        }
                        .tint(coordinator.engineStatus.hasPendingRecovery ? .orange : .primary)
                        .disabled(coordinator.isBusy)
                    }
                }
            }
        }
        .task {
            coordinator.refreshPermissions()
            coordinator.refreshHookStatus()
            await coordinator.refreshLogs()
        }
    }

    private var transportMenu: some View {
        Menu {
            ForEach(YogoTransport.allCases, id: \.self) { transport in
                let online = coordinator.availableTransports.contains(transport)
                Button {
                    Task { await coordinator.selectTransport(transport) }
                } label: {
                    HStack {
                        Text("\(transport.label)\(online ? "（已连接）" : "")")
                        if coordinator.selectedTransport == transport {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(coordinator.availableTransports.contains(coordinator.selectedTransport) ? Color.green : Color.secondary)
                    .frame(width: 7, height: 7)
                Text(coordinator.selectedTransport.label)
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
        }
    }

    private var sidebarFooter: some View {
        let online = coordinator.availableTransports.contains(coordinator.selectedTransport)
        return HStack(spacing: 8) {
            Circle()
                .fill(online ? Color.green : Color.secondary.opacity(0.6))
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(online ? coordinator.selectedTransport.label : "设备未连接")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(coordinator.deviceSnapshot.map { "固件 \($0.info.firmwareVersion) · 协议 \($0.info.protocolVersion)" } ?? coordinator.phaseDisplayText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .liquidGlassTile(isActive: false, cornerRadius: 10)
    }
}
