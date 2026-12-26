import AppKit
import SwiftUI
import YogoCore
import YogoHID

struct MainConsoleView: View {
    @Bindable var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredSection: ConsoleSection?
    @State private var detailScrollDepth: CGFloat = 0
    @State private var detailTopSafeArea: CGFloat = 52

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(ConsoleSection.allCases) { section in
                    sidebarItem(section)
                }
                Spacer(minLength: 0)
                sidebarFooter
                    .padding(.top, 8)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .navigationSplitViewColumnWidth(min: 186, ideal: 204, max: 232)
        } detail: {
            let detailBackground = colorScheme == .dark
                ? Color(red: 0.085, green: 0.090, blue: 0.105)
                : Color(nsColor: .windowBackgroundColor)
            let toolbarBlurProgress = min(1.0, max(0.0, (detailScrollDepth - 2.0) / 16.0))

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
            .onPreferenceChange(ConsoleScrollOffsetPreferenceKey.self) { offset in
                detailScrollDepth = offset
            }
            .onChange(of: coordinator.selectedSection) { _, _ in
                detailScrollDepth = 0
            }
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear {
                            if proxy.safeAreaInsets.top > 0 {
                                detailTopSafeArea = proxy.safeAreaInsets.top
                            }
                        }
                        .onChange(of: proxy.safeAreaInsets.top) { _, newValue in
                            if newValue > 0 {
                                detailTopSafeArea = newValue
                            }
                        }
                }
            }
            .overlay {
                VStack(spacing: 0) {
                    ZStack(alignment: .bottom) {
                        Rectangle()
                            .fill(.bar)
                        Rectangle()
                            .fill(detailBackground.opacity(colorScheme == .dark ? 0.74 : 0.80))
                        Rectangle()
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.09))
                            .frame(height: 0.5)
                    }
                    .frame(height: max(detailTopSafeArea, 52))
                    .opacity(toolbarBlurProgress)
                    .animation(.easeOut(duration: 0.15), value: toolbarBlurProgress > 0.02)

                    Spacer(minLength: 0)
                }
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            }
            .background(
                detailBackground,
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

                    if coordinator.engineStatus.hasPendingRecovery {
                        Button {
                            Task { await coordinator.recoverOrRestore() }
                        } label: {
                            Label("恢复原厂", systemImage: "arrow.counterclockwise")
                        }
                        .tint(.orange)
                        .disabled(coordinator.isBusy)
                        .help("恢复上次异常中断前的原厂板载灯效")
                    } else if coordinator.isLightingStreamingPaused {
                        Button {
                            Task { await coordinator.setLightingStreamingPaused(false) }
                        } label: {
                            Label("继续推流", systemImage: "play.fill")
                        }
                        .tint(.orange)
                        .disabled(coordinator.isBusy)
                        .help("开始 / 继续软件灯效推流")
                    } else if coordinator.engineStatus.phase == .active {
                        Button {
                            Task { await coordinator.setLightingStreamingPaused(true) }
                        } label: {
                            Label("暂停推流", systemImage: "stop.fill")
                        }
                        .disabled(coordinator.isBusy)
                        .help("停止软件灯效推流并恢复原厂板载灯效")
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

    private func sidebarItem(_ section: ConsoleSection) -> some View {
        let isSelected = (coordinator.selectedSection == section)
        let isHovered = (hoveredSection == section)
        let selectionFill: Color = colorScheme == .dark
            ? Color.white.opacity(0.13)
            : Color.black.opacity(0.085)
        let hoverFill: Color = colorScheme == .dark
            ? Color.white.opacity(0.06)
            : Color.black.opacity(0.04)

        return Button {
            coordinator.selectedSection = section
        } label: {
            HStack(spacing: 9) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .frame(width: 18, alignment: .center)
                Text(section.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.86))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? selectionFill : (isHovered ? hoverFill : Color.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredSection = hovering ? section : (hoveredSection == section ? nil : hoveredSection)
        }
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
