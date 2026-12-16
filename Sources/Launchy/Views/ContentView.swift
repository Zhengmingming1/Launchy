import SwiftUI
import AppKit

/// 左侧栏的三个页面
enum Page: String, CaseIterable, Identifiable {
    case myTasks, startup, system
    var id: String { rawValue }
    var title: String {
        switch self {
        case .myTasks: return "我的任务"
        case .startup: return "开机自启动"
        case .system: return "系统服务"
        }
    }
    var icon: String {
        switch self {
        case .myTasks: return "alarm"
        case .startup: return "bolt.circle"
        case .system: return "gearshape.2"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var tasks: MyTasksStore
    @EnvironmentObject var services: ServicesStore
    /// 记住上次打开的侧栏页面；第一次打开或存了无效值时，回到「我的任务」
    @AppStorage("selectedPage") private var storedPage = Page.myTasks.rawValue

    /// List 的选中项是可选的：点空处会变成 nil。这时不要清掉已记住的页面，也继续显示上一页。
    private var page: Binding<Page?> {
        Binding(
            get: { Page(rawValue: storedPage) ?? .myTasks },
            set: { newValue in
                if let newValue {
                    storedPage = newValue.rawValue
                }
            }
        )
    }

    var body: some View {
        NavigationSplitView {
            List(selection: page) {
                Section("管理") {
                    ForEach(Page.allCases) { p in
                        SidebarRow(page: p, attention: attentionText(for: p), notice: noticeText(for: p))
                            .badge(count(for: p))
                            .tag(p)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            switch page.wrappedValue ?? .myTasks {
            case .myTasks: MyTasksView()
            case .startup: StartupView()
            case .system: SystemServicesView()
            }
        }
    }

    private func count(for page: Page) -> Int {
        switch page {
        case .myTasks: return tasks.tasks.count
        case .startup: return services.startupItems.count
        case .system: return services.systemItems.count
        }
    }

    /// 侧栏上的「需要处理」提醒：不用点进页面也知道哪里出了问题；没有问题时为 nil
    private func attentionText(for page: Page) -> String? {
        switch page {
        case .myTasks:
            let n = tasks.tasks.filter(\.needsAttention).count
            return n > 0 ? "有 \(n) 个任务需要处理（文件找不到或上次运行失败）" : nil
        case .startup:
            // 已经关掉的残留项不算，免得用户处理完了提醒还一直在
            let n = services.startupItems.filter { $0.programMissing && !$0.isDisabled }.count
            return n > 0 ? "发现 \(n) 个残留自启动项，可以放心关掉" : nil
        case .system:
            return nil
        }
    }

    /// 侧栏上的「有新东西」提醒：最近新增的自启动项（蓝色小圆点，和橙色感叹号分开，一个是新来的、一个是有问题）
    private func noticeText(for page: Page) -> String? {
        switch page {
        case .startup:
            let n = services.startupItems.filter { $0.newSince != nil }.count
            return n > 0 ? "有 \(n) 个最近新增的自启动项，点进去看看是谁加的" : nil
        case .myTasks, .system:
            return nil
        }
    }
}

/// 侧栏的一行：图标 + 名字；有问题时加橙色感叹号，有最近新增项时加蓝色小圆点（鼠标停上去会说明原因）
struct SidebarRow: View {
    let page: Page
    let attention: String?
    var notice: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            Label(page.title, systemImage: page.icon)
            Spacer(minLength: 4)
            if let notice {
                Circle()
                    .fill(Color.blue)
                    .frame(width: 8, height: 8)
                    .help(notice)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
            if let attention {
                Image(systemName: "exclamationmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .orange)
                    .help(attention)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: attention != nil)
        .animation(.easeInOut(duration: 0.2), value: notice != nil)
        // VoiceOver：读页面名字，再读出提醒（橙色问题和蓝色新增分开说）
        .accessibilityElement(children: .combine)
        .accessibilityLabel(page.title)
        .accessibilityValue(spokenValue)
    }

    private var spokenValue: String {
        [attention, notice].compactMap { $0 }.joined(separator: "。")
    }
}

/// 列表里通用的一行：图标 + 名字 + 说明 + 状态标签 + 开关
struct ItemRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let status: String
    let statusColor: Color
    @Binding var isOn: Bool
    var toggleDisabled = false
    /// 有值时用它代替 SF Symbol 图标（服务列表用真实的 app 图标）
    var iconView: AnyView? = nil
    /// 副标题下面再加一行小字（例如「上次运行成功」），为 nil 时不显示
    var footnote: String? = nil
    var footnoteColor: Color = .secondary
    /// 小字后面跟一个「怎么修」的小按钮（例如「重新选择…」），为 nil 时不显示
    var footnoteButton: (title: String, action: () -> Void)? = nil
    /// 副标题后面的灰色小提醒（例如「运行很频繁」），点一下执行 action；为 nil 时不显示。
    /// detail 是鼠标停留时显示、VoiceOver 读出的完整说明。
    var subtitleNote: (text: String, detail: String, action: () -> Void)? = nil
    /// 鼠标停留在灰色小提醒上时，说明点一下会做什么
    var subtitleNoteClickHint = "点一下打开修改窗口。"

    var body: some View {
        HStack(spacing: 14) {
            if let iconView {
                iconView
            } else {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(tint)
                    .frame(width: 38, height: 38)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold))
                HStack(spacing: 6) {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let subtitleNote {
                        // 副标题太长时先截副标题，提醒本身保持完整
                        Button(action: subtitleNote.action) {
                            Label(subtitleNote.text, systemImage: "info.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .layoutPriority(1)
                        .help(subtitleNote.detail + "\n\n" + subtitleNoteClickHint)
                    }
                }
                if let footnote {
                    HStack(spacing: 6) {
                        Text(footnote).font(.caption2).foregroundStyle(footnoteColor).lineLimit(1)
                        if let footnoteButton {
                            Button(footnoteButton.title, action: footnoteButton.action)
                                .buttonStyle(.link)
                                .font(.caption2.weight(.semibold))
                                .fixedSize()
                        }
                    }
                }
            }
            Spacer()
            Text(status)
                .font(.caption)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .foregroundStyle(statusColor)
                .background(statusColor.opacity(0.12), in: Capsule())
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(toggleDisabled)
        }
        .padding(.vertical, 6)
        // VoiceOver：整行读成一句「名字，状态」，开关状态作为值，用「操作」菜单切换
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)，\(spokenStatus)")
        .accessibilityValue(isOn ? "开启" : "关闭")
        .accessibilityHint(toggleDisabled ? "\(hintText)。开关当前不可用" : "\(hintText)。可在操作菜单中切换开关")
        .accessibilityAction(named: isOn ? "关闭" : "开启") {
            if !toggleDisabled { isOn.toggle() }
        }
    }

    /// 副标题 + 灰色小提醒的完整说明，给读屏用
    private var subtitleWithNote: String {
        guard let subtitleNote else { return subtitle }
        return "\(subtitle)。\(subtitleNote.detail)"
    }

    private var hintText: String {
        guard let footnote else { return subtitleWithNote }
        // 有「怎么修」按钮时顺便告诉读屏用户：操作菜单里有同名的一项
        let fix = footnoteButton.map { "。可在操作菜单中选择「\($0.title.trimmingCharacters(in: CharacterSet(charactersIn: "…")))」" } ?? ""
        return "\(subtitleWithNote)。\(footnote)\(fix)"
    }

    /// 去掉状态里的表情符号（⚠️、🔒），避免 VoiceOver 念出「警告符号」之类的噪音
    private var spokenStatus: String {
        let scalars = status.unicodeScalars.filter { s in
            s.isASCII || !(s.properties.isEmojiPresentation || s.properties.isEmoji || s.properties.isVariationSelector)
        }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
    }
}

/// 把 store 里的错误信息弹成提示框。原始报错太长时先收起来，另给「拷贝详情」
struct ErrorAlert: ViewModifier {
    @Binding var message: String?
    /// 每点一次「拷贝详情」加 1，让底部的「已拷贝」小条出现
    @State private var copiedCount = 0
    func body(content: Content) -> some View {
        // 关掉提示框时 message 会被清空，先记下这一份，按钮里拷贝的就是它
        let current = message ?? ""
        return content.alert("出了点小问题", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } })) {
            Button("知道了", role: .cancel) {}
            if !current.isEmpty && !FriendlyError.isUserCancel(current) {
                Button("拷贝详情") {
                    ErrorReport.copy(current)
                    copiedCount += 1
                }
            }
        } message: {
            Text(FriendlyError.alertSummary(current))
        }
        .copiedToast(copiedCount)
    }
}

/// 点「拷贝详情」后提示框会直接关掉，用户不知道拷贝成功没有。
/// 这里在窗口底部浮出一行「已拷贝，可以直接粘贴给别人」，约 2.5 秒后自己消失；
/// 不再弹第二个提示框，也不挡住任何按钮（点击会穿过它）。开着 VoiceOver 时同时读出这句话。
struct CopiedToast: ViewModifier {
    /// 拷贝次数，每变一次就显示一次
    let count: Int
    @State private var visible = false
    @State private var hideTask: DispatchWorkItem?
    /// 系统设置里开了「减少动态效果」：小条不再从底部滑上来，只原地淡入淡出
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let text = "已拷贝，可以直接粘贴给别人"

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if visible {
                    Label(Self.text, systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .symbolRenderingMode(.multicolor)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.25)))
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                        .padding(.bottom, 76) // 留出底部按钮栏，不盖住「关闭」「保存」之类的按钮
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true) // 读屏用户听播报即可，不在界面里多一个元素
                }
            }
            .onChange(of: count) { _ in show() }
    }

    private func show() {
        hideTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { visible = true }
        // 等提示框关掉、焦点回到窗口后再播报，太早会被打断
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { ErrorReport.announce(Self.text) }
        let task = DispatchWorkItem { withAnimation(.easeIn(duration: 0.3)) { visible = false } }
        hideTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: task)
    }
}

/// 系统设置 →「辅助功能」→「显示」里的「减少动态效果」。
/// 开着时，会让列表整行滑动、挪位置的动画直接跳到结果；不开时和原来一样。
/// 参考 sindresorhus/Gifski 的 withAnimationWhenNotReduced 思路（MIT，没有使用其代码）。
enum Motion {
    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// 和 withAnimation 一样，只是开了「减少动态效果」时不加动画，直接变成结果
    @discardableResult
    static func animate<Result>(_ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
        if isReduced { return try body() }
        return try withAnimation(animation, body)
    }
}

/// 把完整报错（加上软件和系统版本）放进剪贴板，方便发给别人帮忙看
enum ErrorReport {
    static func copy(_ message: String) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(FriendlyError.report(message, appVersion: version), forType: .string)
    }

    /// 让 VoiceOver 说一句话，不弹任何窗口；没开 VoiceOver 时什么也不会发生
    static func announce(_ text: String) {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: text,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

/// 只在条件成立时才加的 VoiceOver 操作（避免菜单里出现用不上的项）
struct ConditionalAccessibilityAction: ViewModifier {
    let enabled: Bool
    let name: String
    let handler: () -> Void
    func body(content: Content) -> some View {
        if enabled {
            content.accessibilityAction(named: name, handler)
        } else {
            content
        }
    }
}

/// 只在条件成立时才加的 VoiceOver 提示
struct ConditionalAccessibilityHint: ViewModifier {
    let enabled: Bool
    let hint: String
    func body(content: Content) -> some View {
        if enabled {
            content.accessibilityHint(hint)
        } else {
            content
        }
    }
}

/// 普通提示（成功、取消等），标题就是正文，不说「出了点小问题」
struct NoticeAlert: ViewModifier {
    @Binding var message: String?
    func body(content: Content) -> some View {
        content.alert(message ?? "", isPresented: Binding(
            get: { message != nil && !(message ?? "").isEmpty },
            set: { if !$0 { message = nil } })) {
            Button("知道了", role: .cancel) {}
        }
    }
}

/// 把残留配置移到废纸篓前的确认框
struct TrashOrphansConfirm: ViewModifier {
    @Binding var items: [ServiceItem]
    var isWorking: Bool = false
    let onConfirm: ([ServiceItem]) -> Void

    func body(content: Content) -> some View {
        // 用 confirmationDialog，避免和页面上已有的 .alert（报错、运行结果）互相抢
        content.confirmationDialog(ServiceEditor.cleanConfirmTitle(for: items),
                                   isPresented: Binding(
                                    get: { !items.isEmpty },
                                    set: { if !$0 { items = [] } }),
                                   titleVisibility: .visible) {
            Button("移到废纸篓", role: .destructive) {
                let batch = items
                onConfirm(batch)
            }
            .disabled(isWorking)
            Button("取消", role: .cancel) {}
        } message: {
            Text(ServiceEditor.cleanConfirmMessage(for: items))
        }
    }
}

extension View {
    func optionalAccessibilityAction(if enabled: Bool, named name: String, _ handler: @escaping () -> Void) -> some View {
        modifier(ConditionalAccessibilityAction(enabled: enabled, name: name, handler: handler))
    }

    func optionalAccessibilityHint(if enabled: Bool, _ hint: String) -> some View {
        modifier(ConditionalAccessibilityHint(enabled: enabled, hint: hint))
    }

    func errorAlert(_ message: Binding<String?>) -> some View { modifier(ErrorAlert(message: message)) }

    /// 拷贝后在窗口底部短暂显示「已拷贝」；count 每变一次显示一次
    func copiedToast(_ count: Int) -> some View { modifier(CopiedToast(count: count)) }

    func noticeAlert(_ message: Binding<String?>) -> some View { modifier(NoticeAlert(message: message)) }

    func confirmTrashOrphans(_ items: Binding<[ServiceItem]>, isWorking: Bool = false,
                             onConfirm: @escaping ([ServiceItem]) -> Void) -> some View {
        modifier(TrashOrphansConfirm(items: items, isWorking: isWorking, onConfirm: onConfirm))
    }
}

/// 列表为空时的提示：读取中 / 没有内容 / 搜索没结果
/// 搜索没结果时，除了说一句「没有找到」，还给一个「清除搜索」按钮（和可选的第二个出路），不让人对着空白发呆
struct EmptyListOverlay: View {
    let isLoading: Bool
    let isEmpty: Bool
    let query: String
    let emptyText: String
    /// 「没有找到和「xx」相关的___」里的那个词，例如「项目」「任务」「服务」
    var searchSubject: String = "项目"
    /// 搜索没结果时的补充说明，例如「当前筛选里没有，但『全部』里有 3 个」
    var searchHint: String? = nil
    /// 搜索没结果时的第二个按钮，例如「在『全部』里查看」
    var alternativeTitle: String? = nil
    var onAlternative: (() -> Void)? = nil
    /// 清除搜索词；不传就不显示按钮
    var onClearSearch: (() -> Void)? = nil

    var body: some View {
        if isLoading {
            ProgressView("正在读取…")
        } else if isEmpty {
            VStack(spacing: 10) {
                Image(systemName: query.isEmpty ? "tray" : "magnifyingglass")
                    .font(.system(size: 36)).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(query.isEmpty ? emptyText : "没有找到和「\(query)」相关的\(searchSubject)")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if !query.isEmpty {
                    if let searchHint {
                        Text(searchHint)
                            .font(.callout).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    HStack(spacing: 10) {
                        if let alternativeTitle, let onAlternative {
                            Button(alternativeTitle, action: onAlternative)
                        }
                        if let onClearSearch {
                            Button("清除搜索", action: onClearSearch)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(24)
            .frame(maxWidth: 420)
        }
    }
}

extension View {
    /// 搜索防抖：停止输入 0.25 秒后才把 text 同步到 query，避免每敲一个字就重新过滤几百项
    func debounced(_ text: String, into query: Binding<String>) -> some View {
        task(id: text) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            query.wrappedValue = text
        }
    }
}
