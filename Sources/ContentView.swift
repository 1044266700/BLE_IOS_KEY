import SwiftUI

struct ContentView: View {
    @StateObject private var bluetooth = BluetoothManager()
    @State private var showingDiagnostics = false

    private let pageBackground = Color(red: 0.955, green: 0.961, blue: 0.969)
    private let primaryText = Color(red: 0.10, green: 0.12, blue: 0.15)
    private let accentBlue = Color(red: 0.16, green: 0.39, blue: 0.67)
    // 比 .secondary 更深的辅助文字色，白底上读得更清楚
    private let secondaryText = Color(red: 0.32, green: 0.35, blue: 0.42)

    var body: some View {
        ZStack {
            pageBackground.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    header
                    vehicleCard
                    controlSection
                    connectionCard
                    bindingSection
                    utilitySection
                    footer
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
        }
        .sheet(isPresented: $showingDiagnostics) {
            TimingDiagnosticsView(bluetooth: bluetooth)
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Mercedes Benz C350eL")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(primaryText)
                HStack(spacing: 5) {
                    Circle()
                        .fill(bluetooth.isAuthenticated ? Color.green : Color(red: 0.45, green: 0.50, blue: 0.58))
                        .frame(width: 6, height: 6)
                    Text(bluetooth.isAuthenticated ? "车辆状态已同步" : "等待车辆状态同步")
                        .font(.caption)
                        .foregroundColor(secondaryText)
                }
            }

            Spacer()

            Button {
                showingDiagnostics = true
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(primaryText)
                    .frame(width: 42, height: 42)
                    .background(Color.white)
                    .clipShape(Circle())
                    .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
            }
            .accessibilityLabel("连接诊断")
        }
    }

    private var vehicleCard: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("AstraKey")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundColor(primaryText)
                    Text("智能蓝牙车辆钥匙")
                        .font(.caption)
                        .foregroundColor(secondaryText)
                }

                Spacer()

                HStack(spacing: 5) {
                    Image(systemName: bluetooth.isConnected
                        ? "bluetooth"
                        : "antenna.radiowaves.left.and.right.slash")
                    Text(bluetooth.isConnected ? "已连接" : "未连接")
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(bluetooth.isConnected ? accentBlue : secondaryText)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(bluetooth.isConnected ? accentBlue.opacity(0.12) : Color(.systemGray6))
                .clipShape(Capsule())
            }
            .padding(.horizontal, 20)
            .padding(.top, 19)
            .padding(.bottom, 5)

            VehicleHeroView(
                isConnected: bluetooth.isConnected,
                isUnlocked: bluetooth.isAuthenticated && bluetooth.isUnlocked
            )
            .padding(.horizontal, 8)

            HStack(spacing: 0) {
                VehicleStateItem(
                    systemImage: bluetooth.isUnlocked ? "lock.open" : "lock",
                    title: "车门状态",
                    value: bluetooth.isAuthenticated ? (bluetooth.isUnlocked ? "已解锁" : "已闭锁") : "--",
                    tint: bluetooth.isUnlocked ? .green : primaryText
                )

                stateDivider

                VehicleStateItem(
                    systemImage: bluetooth.isNearStable ? "location.fill" : "location",
                    title: "近场检测",
                    value: bluetooth.isNearStable ? "信号稳定" : "等待稳定",
                    tint: bluetooth.isNearStable ? accentBlue : secondaryText
                )

                stateDivider

                VehicleStateItem(
                    systemImage: "battery.100",
                    title: "钥匙电量",
                    value: bluetooth.batteryLevel.map { "\($0)%" } ?? "--",
                    tint: primaryText
                )
            }
            .padding(.horizontal, 8)
            .padding(.top, 5)
            .padding(.bottom, 18)
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.06), radius: 18, y: 8)
    }

    private var stateDivider: some View {
        Rectangle()
            .fill(Color(.systemGray5))
            .frame(width: 1, height: 33)
    }

    private var controlSection: some View {
        let unlockEnabled = bluetooth.isAuthenticated && !bluetooth.isCalibrationBusy &&
                            !bluetooth.isWaitingForProximity
        let lockEnabled = bluetooth.isAuthenticated && !bluetooth.isCalibrationBusy

        return VStack(alignment: .leading, spacing: 12) {
            sectionTitle("车辆控制", subtitle: "安全认证后执行，解锁可重复操作")

            HStack(spacing: 12) {
                Button(action: {
                    bluetooth.unlock()
                }) {
                    VStack(spacing: 9) {
                        if bluetooth.isWaitingForProximity {
                            ProgressView()
                                .frame(height: 25)
                        } else {
                            Image(systemName: "lock.open")
                                .font(.system(size: 24, weight: .light))
                                .frame(height: 25)
                        }
                        Text(bluetooth.isWaitingForProximity ? "确认距离" : "解锁车辆")
                            .font(.subheadline.weight(.medium))
                    }
                }
                .buttonStyle(VehicleControlButtonStyle(
                    tint: .green,
                    isActive: bluetooth.isUnlocked,
                    isEnabled: unlockEnabled
                ))
                .disabled(!unlockEnabled)

                Button(action: {
                    bluetooth.lock()
                }) {
                    VStack(spacing: 9) {
                        Image(systemName: "lock")
                            .font(.system(size: 24, weight: .light))
                            .frame(height: 25)
                        Text("闭锁车辆")
                            .font(.subheadline.weight(.medium))
                    }
                }
                .buttonStyle(VehicleControlButtonStyle(
                    tint: primaryText,
                    isActive: bluetooth.isAuthenticated && !bluetooth.isUnlocked,
                    isEnabled: lockEnabled
                ))
                .disabled(!lockEnabled)
            }
        }
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: bluetooth.isAuthenticated ? "checkmark.shield" : "shield")
                    .font(.system(size: 19))
                    .foregroundColor(bluetooth.isAuthenticated ? .green : accentBlue)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(bluetooth.isAuthenticated ? "安全连接已建立" : "车辆连接状态")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(primaryText)
                    Text(bluetooth.statusText)
                        .font(.caption)
                        .foregroundColor(secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 15)

            Divider()

            HStack {
                HStack(spacing: 5) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .foregroundColor(accentBlue)
                    Text("实时信号")
                        .foregroundColor(primaryText)
                }
                Spacer()
                Text(bluetooth.filteredRSSI.map { "\($0) dBm" } ?? "--")
                    .foregroundColor(primaryText)
                    .fontWeight(.semibold)
            }
            .font(.caption)
            .padding(.vertical, 13)

            if bluetooth.isCalibrating {
                calibrationNotice(
                    "正在标定，请保持手机在 1 米处静止 3 秒",
                    systemImage: "ruler",
                    tint: .orange
                )
            } else if bluetooth.isCalibrationBusy {
                calibrationNotice("正在等待标定保存结果", systemImage: "hourglass", tint: .orange)
            } else if let result = bluetooth.calibrationResultText {
                calibrationNotice(
                    result,
                    systemImage: bluetooth.calibrationSucceeded ?
                        "checkmark.circle" : "exclamationmark.triangle",
                    tint: bluetooth.calibrationSucceeded ? .green : .red
                )
            }
        }
        .padding(17)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.035), radius: 12, y: 5)
    }

    private var bindingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(
                "车辆钥匙",
                subtitle: bluetooth.pairedPeripheralIdentifier == nil ? "首次使用，请手动选择要绑定的钥匙" : "只自动连接这台已绑定钥匙"
            )

            if bluetooth.pairedPeripheralIdentifier != nil {
                HStack(spacing: 12) {
                    Image(systemName: "car.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(accentBlue)
                        .frame(width: 42, height: 42)
                        .background(accentBlue.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(bluetooth.pairedDeviceName ?? "已绑定钥匙")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(primaryText)
                        Text("已绑定 · 不会连接其他编号")
                            .font(.caption)
                            .foregroundColor(secondaryText)
                    }

                    Spacer()

                    Button("更换车辆") {
                        bluetooth.unbindAndScan()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundColor(accentBlue)
                }
                .padding(13)
                .background(pageBackground)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                if bluetooth.discoveredDevices.isEmpty {
                    HStack(spacing: 12) {
                        if bluetooth.isScanning || bluetooth.isConnecting {
                            ProgressView()
                                .scaleEffect(0.85)
                        } else {
                            Image(systemName: "magnifyingglass")
                                .foregroundColor(secondaryText)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(bluetooth.isConnecting ? "正在连接所选钥匙" : "等待发现车辆钥匙")
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(primaryText)
                            Text(bluetooth.statusText)
                                .font(.caption)
                                .foregroundColor(secondaryText)
                                .lineLimit(2)
                        }
                        Spacer()
                    }
                    .padding(13)
                    .background(pageBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    ForEach(bluetooth.discoveredDevices) { device in
                        discoveredDeviceRow(device)
                    }
                }

                Button {
                    bluetooth.rescan()
                } label: {
                    Label("刷新设备列表", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(accentBlue)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
            }
        }
        .padding(17)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.035), radius: 12, y: 5)
    }

    private func discoveredDeviceRow(_ device: DiscoveredDevice) -> some View {
        Button {
            bluetooth.selectAndPair(device)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "key.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(accentBlue)
                    .frame(width: 38, height: 38)
                    .background(accentBlue.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(device.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(primaryText)
                    Text("信号 \(device.rssi) dBm")
                        .font(.caption)
                        .foregroundColor(secondaryText)
                }

                Spacer()

                if bluetooth.connectingDeviceID == device.id {
                    ProgressView()
                        .scaleEffect(0.8)
                } else {
                    Text("绑定")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(accentBlue)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(secondaryText)
                }
            }
            .padding(12)
            .background(pageBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func calibrationNotice(_ text: String, systemImage: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
            Text(text)
                .font(.caption)
        }
            .foregroundColor(tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
    }

    private var utilitySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(
                "连接与标定",
                subtitle: bluetooth.pairedPeripheralIdentifier == nil ? "绑定车辆后开启后台自动连接" :
                    (bluetooth.autoConnectEnabled ? "后台自动连接已开启" : "后台自动连接已暂停")
            )

            HStack(spacing: 12) {
                Button(action: {
                    if bluetooth.isConnected || bluetooth.autoConnectEnabled {
                        bluetooth.disconnect()
                    } else {
                        bluetooth.startScan()
                    }
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: bluetooth.autoConnectEnabled ? "pause" : "play")
                        Text(bluetooth.pairedPeripheralIdentifier == nil ?
                                (bluetooth.autoConnectEnabled ? "停止扫描" : "扫描车辆") :
                                (bluetooth.autoConnectEnabled ? "暂停自动连接" : "开启自动连接"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(UtilityButtonStyle(tint: bluetooth.autoConnectEnabled ? .red : accentBlue))

                Button(action: {
                    bluetooth.calibrateAtOneMeter()
                }) {
                    HStack(spacing: 7) {
                        if bluetooth.isCalibrationBusy {
                            ProgressView()
                        } else {
                            Image(systemName: "ruler")
                        }
                        Text(bluetooth.isCalibrating ? "正在标定" :
                                (bluetooth.isCalibrationBusy ? "等待保存" : "一米标定"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(UtilityButtonStyle(tint: accentBlue))
                .disabled(!bluetooth.isAuthenticated || bluetooth.isCalibrationBusy)
            }
        }
    }

    private func sectionTitle(_ title: String, subtitle: String) -> some View {
        HStack(alignment: .bottom) {
            Text(title)
                .font(.headline)
                .foregroundColor(primaryText)
            Spacer()
            Text(subtitle)
                .font(.caption2)
                .foregroundColor(secondaryText)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 2)
    }

    private var footer: some View {
        HStack(spacing: 22) {
            Button {
                showingDiagnostics = true
            } label: {
                Label("连接诊断", systemImage: "timer")
            }

            if bluetooth.autoConnectEnabled && !bluetooth.isConnected {
                Button {
                    bluetooth.rescan()
                } label: {
                    Label("重新扫描", systemImage: "arrow.clockwise")
                }
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundColor(accentBlue)
        .padding(.top, 1)
    }
}

private struct VehicleStateItem: View {
    let systemImage: String
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(tint)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color(red: 0.30, green: 0.33, blue: 0.38))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct VehicleHeroView: View {
    let isConnected: Bool
    let isUnlocked: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var signalAnimating = false
    @StateObject private var doors = VehicleDoorController()

    private var statusColor: Color {
        isUnlocked ? .green : Color(red: 0.20, green: 0.43, blue: 0.68)
    }

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.65, green: 0.72, blue: 0.79), location: 0),
                        .init(color: Color(red: 0.88, green: 0.91, blue: 0.94), location: 0.52),
                        .init(color: .white, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                RadialGradient(
                    colors: [.white.opacity(0.50), .white.opacity(0)],
                    center: .center,
                    startRadius: 12,
                    endRadius: 190
                )

                ShowroomStarField()

                if isConnected {
                    ForEach(0..<3, id: \.self) { index in
                        Ellipse()
                            .stroke(statusColor.opacity(0.13), lineWidth: 1)
                            .frame(
                                width: 190 + CGFloat(index) * 55,
                                height: 90 + CGFloat(index) * 25
                            )
                            .scaleEffect(signalAnimating ? 1.06 : 0.94)
                            .opacity(signalAnimating ? 0.18 : 0.7)
                            .animation(
                                reduceMotion ? nil : .easeInOut(duration: 2.4)
                                    .repeatForever(autoreverses: true)
                                    .delay(Double(index) * 0.2),
                                value: signalAnimating
                            )
                    }
                    .offset(y: 35)
                }

                VehicleSceneView(controller: doors)

                if let errorMessage = doors.errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundColor(.red)
                        .multilineTextAlignment(.center)
                        .padding()
                } else if !doors.isLoaded {
                    ProgressView("正在加载 3D 车辆")
                }
            }
            .frame(height: 218)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.white.opacity(0.65), lineWidth: 1)
            )

        }
        .onAppear {
            signalAnimating = isConnected
            doors.setAll(open: isUnlocked, animated: false)
            doors.setLights(on: isUnlocked, animated: false)
        }
        .onChange(of: isConnected) { connected in
            signalAnimating = connected
        }
        .onChange(of: isUnlocked) { unlocked in
            doors.setAll(open: unlocked, animated: !reduceMotion)
            // 解锁：大灯常亮；闭锁：双闪两下
            if unlocked {
                doors.setLights(on: true)
            } else {
                doors.flashLights()
            }
        }
        .onChange(of: doors.isLoaded) { loaded in
            if loaded {
                doors.setAll(open: isUnlocked, animated: false)
                doors.setLights(on: isUnlocked, animated: false)
            }
        }
    }
}

private struct ThreePointStarShape: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        let innerRadius = radius * 0.17
        let angles: [CGFloat] = [-90, -30, 30, 90, 150, 210]

        var path = Path()
        for (index, angle) in angles.enumerated() {
            let radians = angle * .pi / 180
            let length = index.isMultiple(of: 2) ? radius : innerRadius
            let point = CGPoint(
                x: center.x + cos(radians) * length,
                y: center.y + sin(radians) * length
            )
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        return path
    }
}

private struct ShowroomStarField: View {
    private struct Placement: Identifiable {
        let id: Int
        let x: CGFloat
        let y: CGFloat
        let size: CGFloat
        let opacity: Double
    }

    private let placements = [
        Placement(id: 0, x: 0.08, y: 0.22, size: 16, opacity: 0.46),
        Placement(id: 1, x: 0.26, y: 0.08, size: 17, opacity: 0.50),
        Placement(id: 2, x: 0.50, y: 0.07, size: 18, opacity: 0.48),
        Placement(id: 3, x: 0.72, y: 0.13, size: 16, opacity: 0.44),
        Placement(id: 4, x: 0.91, y: 0.23, size: 15, opacity: 0.42),
        Placement(id: 5, x: 0.15, y: 0.48, size: 14, opacity: 0.30),
        Placement(id: 6, x: 0.84, y: 0.45, size: 14, opacity: 0.28)
    ]

    var body: some View {
        GeometryReader { proxy in
            ForEach(placements) { placement in
                ThreePointStarShape()
                    .fill(Color.white.opacity(placement.opacity))
                    .overlay(
                        ThreePointStarShape()
                            .stroke(Color.white.opacity(0.24), lineWidth: 0.6)
                    )
                    .frame(width: placement.size, height: placement.size)
                    .shadow(color: .white.opacity(0.75), radius: 4)
                    .position(
                        x: proxy.size.width * placement.x,
                        y: proxy.size.height * placement.y
                    )
            }
        }
        .allowsHitTesting(false)
    }
}

private struct VehicleControlButtonStyle: ButtonStyle {
    let tint: Color
    let isActive: Bool
    let isEnabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(isEnabled ? tint : Color(.systemGray3))
            .frame(maxWidth: .infinity, minHeight: 88)
            .background(isEnabled && isActive ? tint.opacity(0.08) : Color.white)
            .overlay(
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .stroke(isEnabled && isActive ? tint.opacity(0.28) : Color(.systemGray5), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
            .shadow(color: .black.opacity(0.035), radius: 10, y: 4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.7)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

private struct UtilityButtonStyle: ButtonStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.semibold))
            .foregroundColor(tint)
            .frame(maxWidth: .infinity, minHeight: 45)
            .background(tint.opacity(configuration.isPressed ? 0.13 : 0.07))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

private struct TimingDiagnosticsView: View {
    @ObservedObject var bluetooth: BluetoothManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if bluetooth.timingLogs.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "timer")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text("暂无计时日志")
                            .foregroundColor(.secondary)
                        Text("开始连接后，这里会显示各阶段累计耗时")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(bluetooth.timingLogs.indices, id: \.self) { index in
                        Text(bluetooth.timingLogs[index])
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("连接诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("清空") {
                        bluetooth.clearTimingLogs()
                    }
                    .disabled(bluetooth.timingLogs.isEmpty)
                }
            }
        }
    }
}
