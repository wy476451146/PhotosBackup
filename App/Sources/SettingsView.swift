import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var account: PhotosAccount
    @EnvironmentObject private var queue: UploadQueue
    @EnvironmentObject private var preferences: BackupPreferences
    @EnvironmentObject private var albums: PhotoAlbumStore
    @EnvironmentObject private var dailyBudget: DailyUploadTracker
    @EnvironmentObject private var automaticBackup: AutomaticBackupCoordinator

    let showTutorial: () -> Void
    @State private var confirmDisconnect = false
    @State private var connectionCheckResult: PhotosAccount.VerificationOutcome?
    @State private var verifyMessage: String?
    @State private var isVerifying = false
    @State private var confirmReupload = false
    private let gpmcURL = URL(string: "https://github.com/xob0t/gpmc")!

    var body: some View {
        NavigationView {
            Form {
                accountSection
                backupSection
                keepAliveSection
                automationSection
                verifySection
                supportSection
                aboutSection
            }
            .navigationTitle("设置")
            .confirmationDialog("要断开与 Google Photos 的连接吗？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("断开连接", role: .destructive) { Task { await account.disconnect() } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("在你重新连接之前，新的备份将停止。已备份的照片不受影响。")
            }
        }
        .navigationViewStyle(.stack)
    }

    private var accountSection: some View {
        Section("Google Photos 账户") {
            HStack(alignment: .top, spacing: 12) {
                FeatureIcon(symbol: "person.crop.circle.fill", size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(accountTitle)
                        .font(.headline)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(accountSubtitle)
                        .font(.caption)
                        .foregroundStyle(account.status.isUsable ? Color.green : Color.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .layoutPriority(1)
                Spacer()
                Image(systemName: account.status.isUsable ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(account.status.isUsable ? Color.green : Color.orange)
                    .accessibilityLabel(account.status.isUsable ? "已连接" : "需要处理")
            }
            .padding(.vertical, 4)

            if account.status.isUsable {
                Button {
                    connectionCheckResult = nil
                    Task {
                        let result = await account.verify()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            connectionCheckResult = result
                        }
                    }
                } label: {
                    HStack {
                        Text(account.verifying ? "正在检查连接…" : "检查连接")
                        Spacer()
                        if account.verifying {
                            ProgressView()
                        } else if connectionCheckResult == .succeeded {
                            Label("已验证", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.green)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                }
                    .disabled(account.verifying)
                Button("断开账户连接", role: .destructive) { confirmDisconnect = true }
            } else {
                Button("连接账户") { showTutorial() }
            }

            if case .failed(let reason) = connectionCheckResult, account.status.isUsable {
                Label(reason, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if account.status.isUsable, let warning = account.persistenceWarning {
                VStack(alignment: .leading, spacing: 8) {
                    Label("未保存到钥匙串", systemImage: "key.slash")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text(warning + " 该账户在本次使用期间可用，但重新启动应用后可能需要再次连接。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            }
        }
        .onChange(of: account.status) { status in
            if !status.isUsable { connectionCheckResult = nil }
        }
    }

    private var backupSection: some View {
        Section {
            Toggle("自动备份", isOn: $preferences.automaticBackup)
            Picker("媒体类型", selection: $preferences.mediaFilter) {
                ForEach(BackupMediaFilter.allCases) { option in Text(option.title).tag(option) }
            }
            Toggle("仅备份此日期之后的内容", isOn: $preferences.backupFromDateEnabled)
            if preferences.backupFromDateEnabled {
                DatePicker("开始日期", selection: $preferences.backupFromDate, displayedComponents: [.date, .hourAndMinute])
                Button("设为现在") {
                    preferences.backupFromDate = Date()
                }
            }
            Picker("使用的连接", selection: $preferences.connection) {
                ForEach(BackupConnection.allCases) { option in Text(option.title).tag(option) }
            }
            if let reason = queue.networkPauseReason {
                Label(reason, systemImage: "wifi.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            Toggle("仅在充电时", isOn: $preferences.onlyWhileCharging)
            if !preferences.onlyWhileCharging {
                Picker("最低电量", selection: $preferences.minimumBatteryPercent) {
                    ForEach(PowerPolicy.minimumBatteryChoices, id: \.self) { level in
                        Text(level == 0 ? "关闭" : "\(level)%").tag(level)
                    }
                }
            }
            if let reason = queue.powerPauseReason {
                Label(reason, systemImage: "battery.25")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            Picker("每日上传上限", selection: $preferences.dailyUploadLimitBytes) {
                ForEach(DailyUploadBudget.limitChoices, id: \.self) { limit in
                    Text(DailyUploadBudget.label(for: limit)).tag(limit)
                }
            }
            if preferences.dailyUploadLimitBytes > 0 {
                Text("今日已上传：\(DailyUploadBudget.formatBytes(dailyBudget.usedTodayBytes)) / \(DailyUploadBudget.formatBytes(preferences.dailyUploadLimitBytes))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let reason = queue.dailyLimitPauseReason {
                Label(reason, systemImage: "speedometer")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            Picker("同时上传数量", selection: $preferences.concurrentUploads) {
                ForEach(Array(UploadQueue.concurrencyRange), id: \.self) { count in
                    Text(count.formatted()).tag(count)
                }
            }
            Toggle("存储空间节省程序", isOn: $preferences.storageSaver)
            Toggle("计入存储配额", isOn: $preferences.useQuota)
            Toggle("备份实况照片的动态部分", isOn: $preferences.backUpLivePhotoMotion)
            Toggle("备份已编辑照片的原图", isOn: $preferences.backUpEditedPhotoOriginals)
            Toggle("添加到对应相册", isOn: $preferences.albumsFromLibrary)
        } header: {
            Text("备份")
        } footer: {
            Text("媒体类型和“仅备份此日期之后的内容”会筛选所选相册和所选文件夹，但不会改变已备份的内容。每日上传上限按每天实际上传的字节数计算（已存在于 Google Photos 中的项目不计入），并会在明天自动恢复。\n\n同时上传的数量越多，大型备份完成得越快。每个上传在运行期间都会在设备上暂存一份完整大小的副本，因此数值越高，同时占用的存储空间、电量和流量就越多 — 2 适合大多数手机。调低该数值时，已在运行的上传会先完成。\n\n存储空间节省程序会要求 Google Photos 减小文件大小。关闭“计入存储配额”后，上传时会标识为较旧的 Pixel 手机，因此不会占用你的 Google 存储空间；Google Photos 应用随后可能会将其标记为“存储空间节省程序”，即使保留的是原始文件。文件大小，或网页版 Google Photos，会显示真实画质。\n\n备份实况照片的动态部分会将每张实况照片的动态部分附加到其照片上，使其在 Google Photos 中以实况照片形式播放，并且 Google Photos 应用的“释放空间”功能可以将其从这台 iPhone 上移除。它也会上传这段短视频，每张实况照片几 MB，占用存储空间的方式与照片相同。之前已备份的实况照片会在后台补上其动态部分。\n\n备份已编辑照片的原图还会将你在“照片”中编辑过的照片的未编辑原图上传到编辑版本旁。开启此选项后，已备份的已编辑照片的未编辑原图会加入队列。\n\n添加到对应相册会将每个新上传的项目放入一个 Google Photos 相册，该相册与包含它的你的每个相册同名；对于来自所选文件夹的文件，则与包含它的文件夹同名，并在首次需要时创建该相册。在开启此选项之前已备份的照片不会被移动。")
        }
    }

    private var verifySection: some View {
        Section {
            Button {
                runVerification()
            } label: {
                HStack {
                    Text(isVerifying ? "Re-checking…" : "重新检查备份")
                    Spacer()
                    if isVerifying { ProgressView() }
                }
            }
            .disabled(!canVerify)
            Button("重新上传所选相册") { confirmReupload = true }
                .disabled(!canVerify)
                .confirmationDialog("要重新上传所选相册吗？", isPresented: $confirmReupload,
                                    titleVisibility: .visible) {
                    Button("Re-upload") { runReupload() }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("所选相册中的每张照片和每个视频都会重新上传，包括已存在于 Google Photos 中的。这所需的时间和流量与首次备份相同。")
                }
            if let verifyMessage {
                Text(verifyMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Re-check")
        } footer: {
            Text("重新检查会将所选相册与 Google Photos 再次对照。仍在云端中的项目会很快完成；已在云端删除的任何内容都会重新加入上传队列。\n\n重新上传会使用你当前的存储空间节省程序和存储配额设置，再次发送每个项目。Google Photos 可能会保留它已有的副本。")
        }
    }

    private var keepAliveSection: some View {
        Section {
            Toggle("在后台保持运行", isOn: $preferences.keepAliveEnabled)
            if preferences.keepAliveEnabled {
                Picker("方法", selection: $preferences.keepAliveMode) {
                    ForEach(KeepAliveMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                Text(preferences.keepAliveMode.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("位置变化时唤醒", isOn: $preferences.significantLocationWake)
        } header: {
            Text("后台")
        } footer: {
            Text("iOS 通常会在你离开应用几秒后将其暂停，仅在它授予后台窗口时才进行备份。开启“在后台保持运行”后，即使切换应用或锁定手机，备份也会继续进行，每次同时上传两个，直到全部备份完成 — 然后应用会再次休眠。它会消耗更多电量；让手机保持充电状态效果最佳。在应用打开时开始备份；从应用切换器中上滑关闭应用会停止备份。每次运行会在 12 小时后自行停止。\n\n位置变化时唤醒（需要“始终”位置权限）可让 iOS 在你出行或到家时唤醒应用，以便无需打开应用即可发现新照片并将其移交处理。坐标会被忽略。\n\n关闭“在后台保持运行”时，当备份在应用打开状态下运行时，屏幕会保持常亮，因为锁定手机会暂停备份。")
        }
    }

    private var automationSection: some View {
        Section {
            ShortcutsSettingsRows()
        } header: {
            Text("快捷指令")
        } footer: {
            Text("在“快捷指令”应用中创建一个个人自动化 — 当 iPhone 连接电源时、在一天中的某个时间，或当它加入家中的 Wi-Fi 时 — 将其设置为立即运行，并添加“备份照片”。每次运行约有 30 秒：它会在所选相册中查找新照片，并将其交给 iOS 在后台上传。即使自动备份已关闭，它也会运行，并且仍遵循“使用的连接”和“暂停”设置。仅存储在 iCloud 中的照片要等到应用打开后才会处理。")
        }
    }

    private var canVerify: Bool {
        account.status.isUsable && !isVerifying && !preferences.selectedAlbumIDs.isEmpty
    }

    private func runVerification() {
        guard canVerify else { return }
        isVerifying = true
        verifyMessage = nil
        Task {
            let outcome = await automaticBackup.reverifySelectedAlbums()
            isVerifying = false
            verifyMessage = DashboardView.message(for: outcome)
        }
    }

    private func runReupload() {
        guard canVerify else { return }
        isVerifying = true
        verifyMessage = nil
        Task {
            let outcome = await automaticBackup.reuploadSelectedAlbums()
            isVerifying = false
            verifyMessage = DashboardView.message(for: outcome)
        }
    }

    private var supportSection: some View {
        Section("支持") {
            NavigationLink("创建诊断报告") { DiagnosticReportView() }
            NavigationLink("存储空间") { StorageUsageView() }
            NavigationLink("诊断") { DiagnosticsView() }
            Button("再次运行新手引导") {
                preferences.resetOnboarding()
            }
        }
    }

    private var aboutSection: some View {
        Section("关于") {
            LabeledRow("应用", value: "Photos Backup")
            LabeledRow("版本", value: appVersion)
            LabeledRow("iOS", value: UIDevice.current.systemVersion)
            LabeledRow("核心技术") {
                Link("GPMC，作者：xob0t", destination: gpmcURL)
            }
        }
    }

    private var accountTitle: String {
        switch account.status {
        case .loading: return "正在检查账户…"
        case .disconnected: return "未连接"
        case .connected(let email, _): return email
        case .rejected(let email, _): return email.isEmpty ? "重新登录" : email
        }
    }

    private var accountSubtitle: String {
        switch account.status {
        case .loading: return "正在查找已保存的凭据"
        case .disconnected: return "连接后开始备份"
        case .connected(_, let since): return "已连接 · \(since.formatted(date: .abbreviated, time: .omitted))"
        case .rejected(_, let reason): return reason
        }
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }
}

/// The Shortcuts rows: a way into the Shortcuts app, and the last run, so an
/// automation can be checked without waiting for a problem.
private struct ShortcutsSettingsRows: View {
    @State private var lastRun: AutomaticBackupRunRecord?

    var body: some View {
        Group {
            if #available(iOS 16.0, *) {
                Label("“备份照片”操作", systemImage: "square.stack.3d.up.fill")
                Link("打开“快捷指令”", destination: URL(string: "shortcuts://")!)
                if let lastRun {
                    AutomaticRunRow(run: lastRun)
                } else {
                    Text("该操作尚未运行。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Label("需要 iOS 16 或更高版本", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { lastRun = AutomaticBackupRunHistory.latest(.shortcut) }
    }
}

/// Presents the in-app Google account connection flow (see AccountConnectView)
/// and runs the token exchange on capture. Shown as a sheet from the dashboard
/// and Settings.
struct ConnectionTutorialView: View {
    @EnvironmentObject private var probe: AccountConnector
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AccountConnectView(
            onCaptured: { token in
                dismiss()
                Task { await probe.ingestWebToken(token) }
            },
            onCancel: { dismiss() }
        )
    }
}
