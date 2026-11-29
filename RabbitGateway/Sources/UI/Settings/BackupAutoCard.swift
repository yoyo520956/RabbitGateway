import SwiftUI

// ============================================================================
// 兔子网关 · WebDAV 自动备份卡片
//
// 对标系统设置里「备份」一组的交互：一行开关、一行状态、一行时间、一行保留份数、
// 一个主按钮、一份远端列表，最后一句安全提示。全部苹果 HIG：
//   · 玻璃卡片 + 现有 Theme / GlassCard 视觉语言，深浅色自动适配；
//   · 主操作一个（立即备份），次级操作（测试连接 / 刷新 / 恢复 / 删除）用玻璃胶囊；
//   · 破坏性操作前一律确认（恢复 = 覆盖当前数据，删除 = 不可找回）；
//   · 简体中文，文案说清「会发生什么」，不用模糊词。
//
// 数据来源：账号 / 渠道条数只读 DataStore（不改配置）；WebDAV 凭据与备份动逻辑
// 全部走 AutoBackupService（单例），卡片本身不碰 UserDefaults，只通过
// @AppStorage 同步「自动备份开关」与「保留份数」两个用户偏好。
// ============================================================================

/// 自动备份卡片：开关 / 服务器状态 / 上次备份时间 / 保留份数 / 立即备份 /
/// 远端备份列表（恢复 · 删除） / 安全提示。
struct BackupAutoCard: View {

    @Environment(DataStore.self) private var store

    // 与设置页 WebDAV 卡片同一份 UserDefaults（键名见 AutoBackupService 常量）
    @AppStorage("webdav.autoBackup") private var autoBackup = false
    @AppStorage("webdav.keepCount") private var keepCount = 7

    @State private var items: [WebDAVBackupItem] = []
    @State private var loaded = false
    @State private var isReloading = false
    @State private var testing = false
    @State private var testMessage = ""
    @State private var activeItemID: String?
    @State private var confirmRestore: WebDAVBackupItem?
    @State private var alert: CardAlert?

    /// 全局备份单例（@Observable：备份进度 / 上次时间变了会自动重画）
    private var service: AutoBackupService { AutoBackupService.shared }

    var body: some View {
        GlassCard(tint: Theme.brandCyan) {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                header
                intro
                counts
                autoBackupToggle
                serverRow
                lastBackupRow
                keepCountRow
                backupButton
                listSection
                safetyNote
            }
        }
        .task { await reload() }
        .confirmationDialog(
            "恢复这个备份？",
            isPresented: Binding(
                get: { confirmRestore != nil },
                set: { if !$0 { confirmRestore = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("恢复，覆盖当前数据", role: .destructive) {
                if let item = confirmRestore {
                    confirmRestore = nil
                    Task { await restore(item) }
                }
            }
            Button("取消", role: .cancel) { confirmRestore = nil }
        } message: {
            Text("会用这份备份覆盖当前全部渠道、令牌、倍率、分组与设置，当前数据会被清空。建议先点「立即备份」存一份。")
        }
        .alert(item: $alert) { item in
            Alert(
                title: Text(item.title),
                message: Text(item.message),
                dismissButton: .default(Text("好"))
            )
        }
    }

    // MARK: - 标题与说明

    private var header: some View {
        SectionHeader(title: "自动备份", systemImage: "arrow.clockwise.icloud.fill", color: Theme.brandCyan) {
            Text("WebDAV")
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
        }
    }

    private var intro: some View {
        Text("每天自动备份一份到自己的 WebDAV，换手机或卸载前先恢复回去。凭据只保存在本机。")
            .font(Theme.display(.caption2))
            .foregroundStyle(.secondary)
    }

    // MARK: - 本机数据概览（只读）

    private var counts: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: Theme.Space.sm),
                GridItem(.flexible(), spacing: Theme.Space.sm)
            ], spacing: Theme.Space.sm) {
                StatTile(title: "渠道", value: "\(store.data.channels.count)", systemImage: "server.rack", tint: Theme.brandBlue)
                StatTile(title: "令牌", value: "\(store.data.tokens.count)", systemImage: "key.fill", tint: Theme.brandPurple)
            }
            Text("账号剩余额度 \(Theme.formatQuota(store.data.account.remainQuota, inUSD: store.data.settings.quotaInUSD)) · 备份将包含这些内容")
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 自动备份开关

    private var autoBackupToggle: some View {
        Toggle(isOn: $autoBackup) {
            VStack(alignment: .leading, spacing: 2) {
                Text("自动备份")
                    .font(Theme.display(.subheadline, weight: .semibold))
                Text("开启后每次打开 App 检查一次，一天最多备份一次；失败不打扰你")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
        }
        .tint(Theme.brandCyan)
    }

    // MARK: - 服务器状态

    private var serverRow: some View {
        HStack(spacing: Theme.Space.sm) {
            Circle()
                .fill(status.color)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text("服务器状态")
                    .font(Theme.display(.subheadline, weight: .semibold))
                Text(status.text)
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: Theme.Space.xs)
            Button {
                Task { await test() }
            } label: {
                HStack(spacing: Theme.Space.xs) {
                    if testing { ProgressView().scaleEffect(0.6) }
                    Text("测试连接")
                        .font(Theme.display(.caption, weight: .semibold))
                }
                .padding(.horizontal, Theme.Space.sm)
                .padding(.vertical, 6)
            }
            .buttonStyle(GlassButtonStyle(compact: true))
            .disabled(testing || service.isBusy)
        }
        .padding(Theme.Space.md)
        .glassRow(cornerRadius: Theme.Radius.control)
    }

    /// 状态文案与圆点颜色（合并「测试结果」与「列表是否拿得到」两个信号）。
    private var status: (text: String, color: Color) {
        if testing { return ("正在测试连接…", Theme.info) }
        if !testMessage.isEmpty {
            return (testMessage, testMessage.hasPrefix("连接成功") ? Theme.success : Theme.warning)
        }
        if loaded {
            return items.isEmpty
                ? ("连接正常，但还没有备份", Theme.warning)
                : ("连接正常 · 已有 \(items.count) 份备份", Theme.success)
        }
        return ("尚未测试", .secondary)
    }

    // MARK: - 上次备份

    private var lastBackupRow: some View {
        HStack(alignment: .center, spacing: Theme.Space.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text("上次备份")
                    .font(Theme.display(.subheadline, weight: .semibold))
                Text(service.lastBackupAt.map { dateText($0) } ?? "还没有备份过")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Theme.Space.xs)
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.brandCyan)
        }
        .padding(Theme.Space.md)
        .glassRow(cornerRadius: Theme.Radius.control)
    }

    // MARK: - 保留份数

    private var keepCountRow: some View {
        HStack(spacing: Theme.Space.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text("保留份数")
                    .font(Theme.display(.subheadline, weight: .semibold))
                Text("超过这个份数会自动删掉最旧的备份")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Theme.Space.xs)
            Picker("保留份数", selection: $keepCount) {
                Text("3 份").tag(3)
                Text("7 份").tag(7)
                Text("14 份").tag(14)
                Text("30 份").tag(30)
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
        .padding(Theme.Space.md)
        .glassRow(cornerRadius: Theme.Radius.control)
    }

    // MARK: - 立即备份

    private var backupButton: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Button {
                Task { await backup() }
            } label: {
                HStack(spacing: Theme.Space.sm) {
                    if service.isBusy { ProgressView().scaleEffect(0.7) }
                    Image(systemName: "icloud.and.arrow.up")
                    Text(service.isBusy ? "备份中…" : "立即备份")
                        .font(Theme.display(.caption, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))
            .disabled(service.isBusy)

            Text(service.lastBackupMessage)
                .font(Theme.display(.caption2))
                .foregroundStyle(service.lastBackupMessage.hasPrefix("备份失败") ? Theme.warning : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 远端备份列表

    private var listSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(spacing: Theme.Space.sm) {
                Text("云端备份")
                    .font(Theme.display(.subheadline, weight: .semibold))
                Spacer(minLength: Theme.Space.xs)
                Button {
                    Task { await reload() }
                } label: {
                    HStack(spacing: 4) {
                        if isReloading { ProgressView().scaleEffect(0.6) }
                        Text("刷新")
                            .font(Theme.display(.caption2, weight: .medium))
                    }
                    .padding(.horizontal, Theme.Space.sm)
                    .padding(.vertical, 4)
                }
                .buttonStyle(GlassButtonStyle(compact: true))
                .disabled(isReloading || service.isBusy)
            }

            if items.isEmpty {
                Text(loaded
                     ? "还没有备份。点「立即备份」上传第一份。"
                     : "正在读取云端备份…")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Space.md)
                    .glassRow(cornerRadius: Theme.Radius.control)
            } else {
                ForEach(items) { item in
                    backupRow(item)
                }
            }
        }
    }

    /// 列表行：文件名 + 大小 / 时间，右侧「恢复」「删除」。
    private func backupRow(_ item: WebDAVBackupItem) -> some View {
        let busy = activeItemID == item.id
        return VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.brandCyan)
                Text(item.name)
                    .font(Theme.mono(.caption2))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: Theme.Space.xs)
                if busy { ProgressView().scaleEffect(0.6) }
            }
            Text("\(sizeText(item.size)) · \(dateText(item.modified))")
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)

            HStack(spacing: Theme.Space.sm) {
                Button {
                    confirmRestore = item
                } label: {
                    Text("恢复此备份")
                        .font(Theme.display(.caption2, weight: .medium))
                        .padding(.horizontal, Theme.Space.sm)
                        .padding(.vertical, 6)
                }
                .buttonStyle(GlassButtonStyle(compact: true))
                .disabled(service.isBusy)

                Button(role: .destructive) {
                    Task { await remove(item) }
                } label: {
                    Text("删除")
                        .font(Theme.display(.caption2, weight: .medium))
                        .foregroundStyle(Theme.danger)
                        .padding(.horizontal, Theme.Space.sm)
                        .padding(.vertical, 6)
                }
                .buttonStyle(GlassButtonStyle(compact: true))
                .disabled(service.isBusy)

                Spacer(minLength: 0)
            }
        }
        .padding(Theme.Space.md)
        .glassRow(cornerRadius: Theme.Radius.control)
    }

    // MARK: - 安全提示

    private var safetyNote: some View {
        HStack(alignment: .top, spacing: Theme.Space.sm) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.warning)
            Text("备份文件包含全部渠道密钥（API Key）与令牌，请只上传到自己的 WebDAV 私有目录，不要把备份链接发给别人。恢复备份会先清空当前数据。")
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
        }
        .padding(Theme.Space.md)
        .glassRow(cornerRadius: Theme.Radius.control)
    }

    // MARK: - 动作

    private func test() async {
        testing = true
        defer { testing = false }
        testMessage = await service.testConnection()
    }

    private func backup() async {
        let message = await service.backupNow()
        await reload()
        if message.hasPrefix("已备份") {
            Haptics.notify(.success)
            alert = CardAlert(title: "备份成功", message: message)
        } else {
            Haptics.notify(.error)
            alert = CardAlert(title: "备份未完成", message: message)
        }
    }

    private func restore(_ item: WebDAVBackupItem) async {
        activeItemID = item.id
        defer { activeItemID = nil }
        let message = await service.restore(from: item)
        await reload()
        Haptics.notify(message.hasPrefix("已从") ? .success : .error)
        alert = CardAlert(
            title: message.hasPrefix("已从") ? "恢复成功" : "恢复失败",
            message: message
        )
    }

    private func remove(_ item: WebDAVBackupItem) async {
        activeItemID = item.id
        defer { activeItemID = nil }
        let message = await service.delete(item)
        if message.hasPrefix("已删除") {
            items.removeAll { $0.id == item.id }
            Haptics.notify(.success)
        } else {
            Haptics.notify(.error)
            alert = CardAlert(title: "删除失败", message: message)
        }
    }

    private func reload() async {
        isReloading = true
        defer { isReloading = false }
        items = await service.listBackups()
        loaded = true
    }

    // MARK: - 格式化

    /// 字节数 → 「1.2 KB」这种人类可读写法（小于 1 KB 直接给字节数）。
    private func sizeText(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) 字节" }
        return String(format: "%.1f KB", Double(bytes) / 1024.0)
    }

    /// 备份文件时间 → 中文习惯的「年-月-日 时:分」（日期没解析到时显示「时间未知」）。
    private func dateText(_ date: Date) -> String {
        if date == .distantPast { return "时间未知" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX") // 固定格式，避免 12 小时制等差异
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

// MARK: - 提示框模型

private struct CardAlert: Identifiable {
    var id = UUID()
    var title: String
    var message: String
}

#Preview {
    ScrollView {
        BackupAutoCard()
            .padding()
    }
    .environment(DataStore.shared)
}