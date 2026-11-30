import SwiftUI
import UserNotifications

struct StatsView: View {
    @EnvironmentObject private var library: PhotoLibrary
    @Binding var showSettings: Bool
    @Binding var showPending: Bool
    @State private var reset = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("整理统计").font(.largeTitle.bold())
                    Spacer()
                    GlassButton(icon: "gearshape.fill", label: "设置") { showSettings = true }
                }.padding(.bottom, 12)
                VStack(alignment: .leading, spacing: 8) {
                    Text("每一次整理，都是一次重逢。").font(.headline)
                    Text("从一小组照片开始，慢慢给回忆留白。")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
                    .background(LinearGradient(colors: [.indigo, Color(red: 0.31, green: 0.24, blue: 0.7)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 25))
                ForEach(MediaKind.allCases, id: \.self) { kind in
                    VStack(alignment: .leading, spacing: 16) {
                        Label(kind.title, systemImage: kind == .video ? "play.rectangle" : "photo")
                            .font(.headline).foregroundStyle(.secondary)
                        HStack(alignment: .top, spacing: 12) {
                            metric("已整理", value: library.ledger.viewed[kind, default: 0], color: .indigo)
                            metric("已删除", value: library.ledger.deleted[kind, default: 0], color: .red)
                            metric("待确认", value: library.ledger.pending.values.filter { $0 == kind }.count, color: .orange)
                        }
                    }.padding(22).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 25))
                }
                Button { showPending = true } label: {
                    HStack { Label("待删除列表", systemImage: "trash"); Spacer(); Text("\(library.ledger.pending.count)"); Image(systemName: "chevron.right") }
                        .padding(22).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 25))
                }.foregroundStyle(.white)
                Button("重置浏览记录") { reset = true }.padding(16).foregroundStyle(.secondary)
                Text("“已删除”仅统计本 App 成功完成的系统删除。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(22)
        }.confirmationDialog("重新开始回顾？", isPresented: $reset, titleVisibility: .visible) {
            Button("重置浏览记录") { library.resetBrowsing() }
        } message: { Text("保留待删除列表和已删除统计，不会修改系统照片。") }
    }
    private func metric(_ title: String, value: Int, color: Color) -> some View {
        VStack(alignment: .center, spacing: 7) {
            Text(title).font(.caption).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text("\(value)").font(.title2.bold()).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
        }.frame(minWidth: 0, maxWidth: .infinity, alignment: .center)
    }
}

struct SettingsView: View {
    @EnvironmentObject private var library: PhotoLibrary
    @Environment(\.dismiss) private var dismiss
    @AppStorage("photoGroupSize") private var photoGroupSize = 15
    @AppStorage("videoGroupSize") private var videoGroupSize = 15
    @AppStorage("haptic") private var haptic = true
    @AppStorage("liveAutoplay") private var liveAutoplay = true
    @AppStorage("cloudPreload") private var cloudPreload = true
    @AppStorage("dailyReminder") private var dailyReminder = false
    @State private var reminderBusy = false
    @State private var demo: ReviewSession?

    private var versionDescription: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("每组数量") {
                    Picker("照片", selection: $photoGroupSize) { ForEach([5, 10, 15, 20, 30, 50], id: \.self) { Text("\($0) 张").tag($0) } }
                    Picker("视频", selection: $videoGroupSize) { ForEach([5, 10, 15, 20, 30], id: \.self) { Text("\($0) 个").tag($0) } }
                }
                Section("浏览体验") {
                    Toggle("触感反馈", isOn: $haptic)
                    LabeledContent("双击照片", value: "放大／还原")
                    Toggle("实况自动播放", isOn: $liveAutoplay)
                }
                Section {
                    Toggle("提前加载 iCloud 照片", isOn: $cloudPreload)
                } footer: {
                    Text("使用 Wi-Fi 和移动网络提前加载接下来几张照片的预览，实际下载流量由系统照片库决定。视频和实况动态内容在打开后加载。")
                }
                Section {
                    Toggle("每天 20:00 提醒", isOn: Binding(get: { dailyReminder }, set: { enabled in
                        Task { await setReminder(enabled) }
                    })).disabled(reminderBusy)
                } footer: { Text("提醒在设备本地安排，可随时关闭。") }
                Section {
                    Button("体验一组演示") {
                        demo = ReviewSession(ids: Array(library.assets.prefix(5).map(\.localIdentifier)), demo: true)
                    }.disabled(library.assets.isEmpty)
                } footer: { Text("使用已授权照片演示操作，不写入整理记录、不收藏、不删除。") }
                Section("照片权限") {
                    Button("前往系统设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
                Section {
                    LabeledContent("版本", value: versionDescription)
                        .accessibilityIdentifier("settings.version")
                    Text("照片通过系统照片库读取，浏览记录仅保存在本机。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { dismiss() } }
        }.fullScreenCover(item: $demo) { session in ReviewView(session: session).environmentObject(library) }
    }

    private func setReminder(_ enabled: Bool) async {
        reminderBusy = true
        defer { reminderBusy = false }
        let center = UNUserNotificationCenter.current()
        if !enabled {
            center.removePendingNotificationRequests(withIdentifiers: ["daily-review"])
            dailyReminder = false
            return
        }
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                dailyReminder = false
                library.error = "通知权限未开启，可以在系统设置中修改。"
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "拾光相册整理 · 回顾片刻"
            content.body = "给自己一分钟，重新遇见几张旧照片。"
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 20, minute: 0), repeats: true)
            try await center.add(UNNotificationRequest(identifier: "daily-review", content: content, trigger: trigger))
            dailyReminder = true
        } catch {
            dailyReminder = false
            library.error = "提醒设置失败。\(error.localizedDescription)"
        }
    }
}
