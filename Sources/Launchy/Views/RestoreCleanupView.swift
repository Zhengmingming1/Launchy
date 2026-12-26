import SwiftUI

/// 从备份还原误清理的残留配置：列出清理时留下的备份，确认后再放回原处。
struct RestoreCleanupSheet: View {
    @Environment(\.dismiss) private var dismiss
    let backups: [ServiceEditor.RestorableCleanup]
    let isWorking: Bool
    var message: String? = nil
    /// true 表示是还原或移除备份失败：用橙色显示、过长原始报错先收起，并给「拷贝详情」
    var messageIsError: Bool = false
    let onRestore: (ServiceEditor.RestorableCleanup) -> Void
    /// 「不用了」：把这份备份移到废纸篓，列表里不再显示
    var onDiscard: ((ServiceEditor.RestorableCleanup) -> Void)? = nil
    @State private var pending: ServiceEditor.RestorableCleanup?
    @State private var pendingDiscard: ServiceEditor.RestorableCleanup?
    /// 每点一次「拷贝详情」加 1，让底部的「已拷贝」小条出现
    @State private var copiedDetailsCount = 0
    /// VoiceOver 焦点：打开时先到标题；还原 / 拿掉之后有结果说明时，直接移到那句说明上
    private enum Focus: Hashable { case title, message }
    @AccessibilityFocusState private var focus: Focus?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("还原已清理的配置")
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($focus, equals: .title)
            Text("这些是清理残留项时留下的备份。还原只会把配置文件放回原处，不会自动开启。确定用不上的，可以点「不用了」把备份移到废纸篓。更早清理、又没有留下备份记录的，可以到废纸篓里找。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let message, !message.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Text(messageIsError ? FriendlyError.alertSummary(message) : message)
                        .font(.callout)
                        .foregroundStyle(messageIsError ? Color.orange : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        .accessibilityFocused($focus, equals: .message)
                    if messageIsError, !FriendlyError.isUserCancel(message) {
                        Button("拷贝详情") {
                            ErrorReport.copy(message)
                            copiedDetailsCount += 1
                        }
                        .controlSize(.small)
                        .help("把完整出错信息和系统版本拷贝下来，方便发给别人帮忙看")
                        .accessibilityHint("把完整出错信息和系统版本拷贝到剪贴板")
                    }
                }
            }

            if backups.isEmpty {
                Text("没有可以还原的备份。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(backups) { item in
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                            Text("备份于 \(item.friendlyDate) · \(item.scopeTitle)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // 名称和备份时间一次读完，不用分两下
                        .accessibilityElement(children: .combine)
                        if onDiscard != nil {
                            Button("不用了…") { pendingDiscard = item }
                                .disabled(isWorking)
                                .help("把这份备份移到废纸篓，列表里不再显示")
                                .accessibilityHint("把「\(item.name)」的备份移到废纸篓，不会动任何正在使用的自启动项")
                        }
                        Button("还原…") { pending = item }
                            .disabled(isWorking)
                            .accessibilityHint("把「\(item.name)」的配置放回原处，不会自动开启")
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                }
                .listStyle(.inset)
            }

            HStack {
                if isWorking {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("正在处理")
                }
                Spacer()
                Button("关闭") { dismiss() }
            }
        }
        .padding(20)
        .frame(width: 520, height: 420)
        .copiedToast(copiedDetailsCount)
        .confirmationDialog(
            pending.map { ServiceEditor.restoreConfirmTitle(for: $0) } ?? "还原",
            isPresented: Binding(
                get: { pending != nil },
                set: { if !$0 { pending = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("还原") {
                if let item = pending {
                    onRestore(item)
                }
            }
            .disabled(isWorking)
            Button("取消", role: .cancel) {}
        } message: {
            Text(pending.map { ServiceEditor.restoreConfirmMessage(for: $0) } ?? "")
        }
        // 第二个确认框挂在单独一层上，免得和「还原」的确认框抢同一个位置
        .background(
            Color.clear.confirmationDialog(
                pendingDiscard.map { ServiceEditor.discardConfirmTitle(for: $0) } ?? "不用了",
                isPresented: Binding(
                    get: { pendingDiscard != nil },
                    set: { if !$0 { pendingDiscard = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("移到废纸篓", role: .destructive) {
                    if let item = pendingDiscard {
                        onDiscard?(item)
                    }
                }
                .disabled(isWorking)
                Button("取消", role: .cancel) {}
            } message: {
                Text(pendingDiscard.map { ServiceEditor.discardConfirmMessage(for: $0) } ?? "")
            }
        )
        .onChange(of: backups.count) { count in
            if count == 0 { dismiss() }
        }
        .onAppear {
            let target: Focus = (message?.isEmpty == false) ? .message : .title
            // 稍等窗口出现、VoiceOver 读完窗口标题后再移动焦点，太早设置会被忽略
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { focus = target }
        }
        .onChange(of: message) { newValue in
            // 还原 / 拿掉的结果（尤其是「没能还原」）出现在顶部，读屏用户不会注意到，直接把焦点移过去读出来
            guard let newValue, !newValue.isEmpty else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { focus = .message }
        }
    }
}
