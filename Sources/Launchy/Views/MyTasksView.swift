import SwiftUI
import AppKit

struct MyTasksView: View {
    @EnvironmentObject var store: MyTasksStore
    @State private var search = ""
    @State private var editing: MyTask?
    @State private var creating = false
    /// 从「常见用法」点进来（空列表卡片或工具栏「新建任务」菜单）：打开预先选好做法的新建窗口
    @State private var starter: TaskStarter?
    @State private var showingLog: MyTask?
    @State private var confirmDelete: MyTask?
    /// 列表里选中的任务（方便用键盘操作：回车修改、删除键删除、空格暂停/恢复）
    @State private var selection: MyTask.ID?

    private var filtered: [MyTask] {
        // 不只看任务名称：要打开的程序 / 脚本 / 文件名、做什么、什么时候、状态也算进去
        search.isEmpty ? store.tasks : store.tasks.filter { $0.matches(search: search) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.tasks.isEmpty {
                emptyState
            } else {
                List(selection: $selection) {
                    ForEach(filtered) { task in
                        row(task)
                            .tag(task.id)
                            .accessibilityAction(named: "修改") { editing = task }
                            .accessibilityAction(named: "立即运行一次") { store.runNow(task) }
                            .accessibilityAction(named: "查看运行记录") { showingLog = task }
                            .accessibilityAction(named: "删除") { confirmDelete = task }
                            .optionalAccessibilityAction(if: task.fixIt == .rechoose, named: "重新选择") { editing = task }
                    }
                }
                // 右键菜单 + 主操作：双击或按回车 = 修改（和访达里「回车打开」的习惯一致）
                .contextMenu(forSelectionType: MyTask.ID.self) { ids in
                    if let task = taskIn(ids) {
                        Button("修改…") { editing = task }
                        Button("立即运行一次") { store.runNow(task) }
                        Button("查看运行记录") { showingLog = task }
                        Button(task.isPaused ? "恢复" : "暂停") { store.setPaused(task, !task.isPaused) }
                        Divider()
                        Button("删除…", role: .destructive) { confirmDelete = task }
                    }
                } primaryAction: { ids in
                    if let task = taskIn(ids) { editing = task }
                }
                // 删除键（以及菜单栏「编辑 › 删除」）：先弹确认，不会直接删
                .onDeleteCommand {
                    if let task = selectedTask { confirmDelete = task }
                }
                .spaceToToggle {
                    guard let task = selectedTask else { return false }
                    store.setPaused(task, !task.isPaused)
                    return true
                }
                // 搜索框里的字找不到任务时，说一句并给「清除搜索」，而不是只剩一片空白
                .overlay {
                    EmptyListOverlay(isLoading: false,
                                     isEmpty: !search.isEmpty && filtered.isEmpty,
                                     query: search,
                                     emptyText: "",
                                     searchSubject: "任务",
                                     searchHint: "会按任务名称、要打开的程序或文件名、运行时间和状态查找，共有 \(store.tasks.count) 个任务。",
                                     onClearSearch: { search = "" })
                }
            }
            Text("提示：关掉开关只是暂停任务，不会删除。选中任务后，按回车修改、按空格暂停或恢复、按删除键删除；右键还能立即运行或查看运行记录。")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .navigationTitle("我的任务")
        .navigationSubtitle("你自己创建的定时任务和自启动程序")
        .searchable(text: $search, prompt: "搜索任务、程序或文件名…")
        .toolbar {
            ToolbarItem {
                Button { store.reload() } label: { Label("刷新", systemImage: "arrow.clockwise") }
            }
            ToolbarItem(placement: .primaryAction) {
                // 点「+」照旧直接从头新建；点旁边的小箭头可以从常见用法开始（已有任务时也能用）
                Menu {
                    Button { creating = true } label: {
                        Label("从头新建…", systemImage: "plus")
                    }
                    Divider()
                    Section("从常见用法开始") {
                        ForEach(TaskStarter.all) { item in
                            Button { starter = item } label: {
                                Label(item.title, systemImage: item.icon)
                            }
                        }
                    }
                } label: {
                    Label("新建任务", systemImage: "plus")
                } primaryAction: {
                    creating = true
                }
                .help("点一下直接新建任务；点旁边的小箭头可从常见用法开始")
                .accessibilityHint("点一下从头新建任务，或打开菜单选择常见用法")
            }
        }
        .sheet(isPresented: $creating) {
            TaskEditorView(task: nil) { store.save($0) }
        }
        .sheet(item: $starter) { starter in
            TaskEditorView(task: nil, starter: starter) { store.save($0) }
        }
        .sheet(item: $editing) { task in
            TaskEditorView(task: task) { store.save($0) }
        }
        .sheet(item: $showingLog) { task in
            let text = store.log(for: task)
            // 只有上次运行失败时才去认错误行，成功的任务不标橙
            LogView(title: task.name, text: text,
                    problem: task.lastRunFailed ? LogDiagnosis.problem(in: text, action: task.action) : nil,
                    onRechoose: {
                        // 先关掉运行记录，再打开修改窗口，避免两个弹层叠在一起
                        showingLog = nil
                        DispatchQueue.main.async { editing = task }
                    },
                    logSize: MyTasksStore.logSize(of: task.logURL),
                    onClear: { store.clearLog(task) },
                    onTrim: { store.trimLog(task) })
        }
        .confirmationDialog("确定删除「\(confirmDelete?.name ?? "")」吗？",
                            isPresented: Binding(get: { confirmDelete != nil },
                                                 set: { if !$0 { confirmDelete = nil } })) {
            Button("删除", role: .destructive) {
                if let t = confirmDelete {
                    store.delete(t)
                    if selection == t.id { selection = nil }
                }
            }
        }
        .errorAlert($store.lastError)
    }

    /// 当前选中且还在列表里的任务（任务被删掉或被搜索过滤掉时为 nil，避免误操作看不见的任务）
    private var selectedTask: MyTask? {
        guard let selection else { return nil }
        return filtered.first { $0.id == selection }
    }

    private func taskIn(_ ids: Set<MyTask.ID>) -> MyTask? {
        guard let id = ids.first else { return nil }
        return filtered.first { $0.id == id }
    }

    /// 每分钟刷新一次，「下次：今天 14:00」过了点会自动变成明天
    private func row(_ task: MyTask) -> some View {
        TimelineView(.everyMinute) { context in
            rowContent(task, now: context.date)
        }
    }

    private func rowContent(_ task: MyTask, now: Date) -> some View {
        let (status, color): (String, Color) = {
            if task.isPaused { return ("已暂停", .gray) }
            if task.targetMissing { return ("找不到文件", .orange) }
            if task.lastRunFailed { return ("出错了", .orange) }
            return ("已启用", .green)
        }()
        return ItemRow(
            icon: task.action.kind.icon,
            tint: .accentColor,
            title: task.name,
            subtitle: task.nextRunText(now: now).map { task.summary + $0 } ?? task.summary,
            status: status,
            statusColor: color,
            isOn: Binding(get: { !task.isPaused },
                          set: { store.setPaused(task, !$0) }),
            footnote: task.lastRunText,
            footnoteColor: task.needsAttention ? .orange : .secondary,
            footnoteButton: task.fixIt.map { fix in (fix.title, { perform(fix, on: task) }) },
            subtitleNote: subtitleNote(for: task),
            subtitleNoteClickHint: task.scheduleCaution == nil ? "点一下查看运行记录。" : "点一下打开修改窗口。"
        )
    }

    /// 副标题后面的灰色小提醒：间隔设得不稳妥优先（点了打开修改）；
    /// 否则运行记录很大时提醒一句（点了打开运行记录，在那里可以清空）
    private func subtitleNote(for task: MyTask) -> (text: String, detail: String, action: () -> Void)? {
        if let c = task.scheduleCaution { return (c.short, c.detail, { editing = task }) }
        if let note = task.largeLogNote { return (note.short, note.detail, { showingLog = task }) }
        return nil
    }

    /// 「怎么修」按钮：文件丢了就打开修改窗口重新选，运行失败就打开运行记录
    private func perform(_ fix: MyTask.FixIt, on task: MyTask) {
        switch fix {
        case .rechoose: editing = task
        case .viewLog: showingLog = task
        }
    }

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "alarm").font(.system(size: 48)).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("还没有任务").font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("不知道从哪开始？挑一个常见用法，帮你把「做什么」和「什么时候」先选好：")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 8) {
                    ForEach(TaskStarter.all) { item in
                        starterCard(item)
                    }
                }
                .frame(maxWidth: 420)
                Button("自己从头新建") { creating = true }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 一张「常见用法」卡片：整张都能点，点了打开预先选好的新建窗口
    private func starterCard(_ item: TaskStarter) -> some View {
        Button { starter = item } label: {
            HStack(spacing: 12) {
                Image(systemName: item.icon)
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                    Text(item.example).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityHint("\(item.example)。打开新建窗口，已经帮你选好做法，只差选一个文件")
        .accessibilityAddTraits(.isButton)
    }
}

/// 列表有焦点时按空格执行 action（macOS 14 起可用；更早的系统上什么也不做，用开关或右键即可）。
/// 只在列表本身获得焦点时生效，在搜索框里打空格不受影响。
private struct SpaceToToggle: ViewModifier {
    /// 返回 true 表示处理了这次按键；没选中任务时返回 false，空格照常交给系统
    let action: () -> Bool
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.onKeyPress(.space) {
                action() ? .handled : .ignored
            }
        } else {
            content
        }
    }
}

private extension View {
    func spaceToToggle(_ action: @escaping () -> Bool) -> some View {
        modifier(SpaceToToggle(action: action))
    }
}

/// 显示日志的小窗口。
/// 认出了出错的那一行时：顶部用大白话说明原因，那一行标橙并自动滚过去；
/// 没认出来时自动滚到最底下（最新的输出在最后）。
struct LogView: View {
    let title: String
    let text: String
    var problem: LogDiagnosis.Problem? = nil
    /// 任务自己的文件找不到时，「重新选择…」会关掉本窗口并打开修改任务
    var onRechoose: (() -> Void)? = nil
    /// 运行记录文件有多大（字节），用来在底部说明占了多少空间；不知道时为 nil
    var logSize: Int64? = nil
    /// 「清空运行记录…」确认后调用；成功返回 nil，失败返回原因。为 nil 时不显示清空按钮
    var onClear: (() -> String?)? = nil
    /// 「只留最后 1 MB」确认后调用。为 nil 时只给「清空」
    var onTrim: (() -> LogTrimOutcome)? = nil
    @Environment(\.dismiss) private var dismiss
    /// 每点一次「拷贝全部」加 1，让窗口底部的「已拷贝」小条出现（和出错提示框的「拷贝详情」同一种反馈）
    @State private var copiedCount = 0
    /// 已经清空过：正文换成一句说明，不再显示旧的出错原因
    @State private var cleared = false
    @State private var confirmingClear = false
    @State private var clearError: String?
    /// 已经「只留最后 1 MB」：腾出了多少、留下了多少
    @State private var trimmed: (freed: Int64, kept: Int64)?
    /// VoiceOver：窗口打开时直接把焦点放到橙色的出错原因上，不用先听完标题和一长串日志
    @AccessibilityFocusState private var problemFocused: Bool

    private struct Line: Identifiable {
        let id: Int
        let text: String
    }

    /// 当前要显示的文字：清空之后不再显示旧内容
    private var shownText: String {
        cleared ? "运行记录已清空。任务下次运行后，这里会显示新的输出。" : text
    }

    /// 清空之后旧的出错原因已经对不上了，不再显示
    private var shownProblem: LogDiagnosis.Problem? {
        cleared ? nil : problem
    }

    /// 现在文件有多大：整理过就用整理后的大小
    private var currentSize: Int64? {
        trimmed?.kept ?? logSize
    }

    /// 清空按钮：有回调、文件里确实有内容、还没清空过时才显示
    private var canClear: Bool {
        onClear != nil && !cleared && (currentSize ?? 0) > 0
    }

    /// 运行记录超过 2 MB、还没整理过时，按钮换成「腾出空间…」，确认框里先给「只留最后 1 MB」
    private var canTrim: Bool {
        onTrim != nil && !cleared && trimmed == nil && (logSize ?? 0) > MyTask.trimOfferBytes
    }

    private var lines: [Line] {
        shownText.components(separatedBy: .newlines).enumerated().map { Line(id: $0.offset, text: $0.element) }
    }

    /// 出错的那一行在第几行（同样的错误出现多次时取最后一次，也就是这次运行的）
    private func problemIndex(in lines: [Line]) -> Int? {
        guard let problem = shownProblem else { return nil }
        return lines.last { $0.text.trimmingCharacters(in: .whitespaces) == problem.line }?.id
    }

    var body: some View {
        let lines = self.lines
        let highlighted = problemIndex(in: lines)
        VStack(alignment: .leading, spacing: 12) {
            Text("「\(title)」的运行记录").font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let problem = shownProblem {
                HStack(alignment: .center, spacing: 10) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(problem.hint)
                            if highlighted != nil {
                                Text("出错的那一行已在下面用橙色标出。").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // VoiceOver：读成「出错原因：……」，并说明出错的那一行在哪里
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("出错原因：\(problem.hint)")
                    .accessibilityValue(highlighted != nil ? "出错的那一行已在下面的运行记录内容里标出" : "")
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($problemFocused)
                    if let fix = visibleFix(for: problem) {
                        Button(fix.title) { perform(fix) }
                            .controlSize(.small)
                            .help(fixHelp(fix))
                            .accessibilityHint(fixHint(fix))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { line in
                            logLine(line, isProblem: line.id == highlighted)
                        }
                    }
                    .padding(8)
                }
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                // VoiceOver：日志正文作为一组，先说明这是什么、有几行，再逐行读（空行跳过）
                .accessibilityElement(children: .contain)
                .accessibilityLabel(logSummary(lines, highlighted: highlighted))
                .onAppear {
                    let target = highlighted ?? lines.last?.id
                    guard let target else { return }
                    // 等列表先排好版再滚动
                    DispatchQueue.main.async {
                        proxy.scrollTo(target, anchor: highlighted == nil ? .bottom : .center)
                    }
                }
            }
            HStack {
                // 按钮文字不再一直停在「已拷贝」：反馈交给底部小条，按钮随时可以再点一次
                Button("拷贝全部") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copiedCount += 1 // 小条出现，开着 VoiceOver 时同时读出「已拷贝」
                }
                .disabled(cleared)
                .help("把运行记录拷贝下来，方便发给别人帮忙看")
                .accessibilityHint("把整段运行记录拷贝下来，方便发给别人帮忙看")
                if canTrim {
                    Button("腾出空间…") { confirmingClear = true }
                        .help("可以只留最后 1 MB（最近的输出还在），也可以全部清空；任务本身不受影响")
                        .accessibilityHint("先确认，可以只留最后 1 MB，也可以全部清空，任务本身不受影响")
                } else if canClear {
                    Button("清空运行记录…") { confirmingClear = true }
                        .help("把这份运行记录的内容全部删掉，腾出磁盘空间；任务本身不受影响")
                        .accessibilityHint("先确认，再把运行记录的内容全部删掉，任务本身不受影响")
                }
                sizeNote
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 600, height: problem == nil ? 400 : 460)
        .copiedToast(copiedCount)
        .confirmationDialog(dialogTitle, isPresented: $confirmingClear) {
            if canTrim {
                // 不是「破坏性」按钮：留下了最近的输出，出了问题照样能查，是更稳妥的那个选择
                Button("只留最后 1 MB") { trim() }
                Button("全部清空", role: .destructive) { clear() }
            } else {
                Button("清空", role: .destructive) { clear() }
            }
        } message: {
            Text(canTrim ? trimMessage : clearMessage)
        }
        .onAppear {
            guard problem != nil else { return }
            // 稍等窗口出现、VoiceOver 读完窗口标题后再移动焦点，太早设置会被忽略
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { problemFocused = true }
        }
    }

    /// 底部灰色小字：运行记录占了多少空间（很大时标橙），清空后说一声，失败时说原因
    @ViewBuilder private var sizeNote: some View {
        if let clearError {
            Text(clearError)
                .font(.caption).foregroundStyle(.orange)
                .lineLimit(2)
        } else if cleared {
            Label("已清空", systemImage: "checkmark.circle")
                .font(.caption).foregroundStyle(.secondary)
        } else if let trimmed {
            Label("腾出了 \(MyTask.sizeText(trimmed.freed))，留下最后 \(MyTask.sizeText(trimmed.kept))",
                  systemImage: "checkmark.circle")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1)
        } else if let logSize, logSize > 0 {
            let isLarge = logSize >= MyTask.largeLogThreshold
            Text(isLarge ? "运行记录很大了：\(MyTask.sizeText(logSize))" : "共 \(MyTask.sizeText(logSize))")
                .font(.caption)
                .foregroundStyle(isLarge ? Color.orange : Color.secondary)
                .help(isLarge ? "运行记录会一直占着磁盘空间。看过之后没用了，可以点「腾出空间…」只留最后 1 MB，或者全部清空。" : "这份运行记录占用的磁盘空间")
        }
    }

    private var clearMessage: String {
        var size = ""
        if let currentSize { size = "（\(MyTask.sizeText(currentSize))）" }
        return "会删掉这份运行记录里的全部内容\(size)，删掉后找不回来。如果还想留着，可以先点「拷贝全部」。"
            + "任务本身和它的设置都不受影响，下次运行会接着记录。"
    }

    private var dialogTitle: String {
        if canTrim, let logSize {
            return "「\(title)」的运行记录占了 \(MyTask.sizeText(logSize))，要腾出空间吗？"
        }
        return "清空「\(title)」的运行记录吗？"
    }

    private var trimMessage: String {
        "「只留最后 1 MB」会删掉更早的内容，留下最近的输出，以后出了问题照样能查；"
            + "「全部清空」会删掉全部内容。删掉的内容找不回来。"
            + "任务本身和它的设置都不受影响，下次运行会接着记录。"
    }

    private func trim() {
        guard let onTrim else { return }
        switch onTrim() {
        case .failed(let error):
            clearError = error
            announce(error)
        case .trimmed(let freed, let kept):
            clearError = nil
            trimmed = (freed, kept)
            announce("已腾出 \(MyTask.sizeText(freed))，留下了最后 \(MyTask.sizeText(kept)) 运行记录")
        }
    }

    private func clear() {
        guard let onClear else { return }
        if let error = onClear() {
            clearError = error
            announce(error)
        } else {
            clearError = nil
            cleared = true
            announce("已清空运行记录")
        }
    }

    /// VoiceOver 读日志区域时的名字：「运行记录内容，共 N 行，其中 1 行出错」（空行不算）
    private func logSummary(_ lines: [Line], highlighted: Int?) -> String {
        let count = lines.filter { !isBlank($0.text) }.count
        var summary = "运行记录内容，共 \(count) 行"
        if highlighted != nil { summary += "，其中出错的一行已标出" }
        return summary
    }

    private func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// 让 VoiceOver 说一句话（例如「已拷贝」），不弹任何窗口；没开 VoiceOver 时什么也不会发生
    private func announce(_ message: String) {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: message,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func visibleFix(for problem: LogDiagnosis.Problem) -> LogDiagnosis.Problem.Fix? {
        guard let fix = problem.fix else { return nil }
        // 没有回调时不显示「重新选择」，避免点了没反应
        if fix == .rechoose, onRechoose == nil { return nil }
        return fix
    }

    private func perform(_ fix: LogDiagnosis.Problem.Fix) {
        switch fix {
        case .openFullDiskAccess:
            openFullDiskAccessSettings()
        case .rechoose:
            onRechoose?()
        }
    }

    private func fixHelp(_ fix: LogDiagnosis.Problem.Fix) -> String {
        switch fix {
        case .openFullDiskAccess:
            return "打开系统设置中的「完全磁盘访问权限」"
        case .rechoose:
            return "关掉这个窗口，重新选择要打开或运行的文件"
        }
    }

    private func fixHint(_ fix: LogDiagnosis.Problem.Fix) -> String {
        switch fix {
        case .openFullDiskAccess:
            return "打开系统设置，到「隐私与安全性」里的「完全磁盘访问权限」，允许 /bin/zsh 后再运行这个任务"
        case .rechoose:
            return "关闭运行记录，打开修改任务窗口，重新选择文件"
        }
    }

    private func logLine(_ line: Line, isProblem: Bool) -> some View {
        // 空行用一个空格占位，保持原来的行距
        Text(line.text.isEmpty ? " " : line.text)
            .font(.system(.caption, design: .monospaced))
            .fontWeight(isProblem ? .semibold : .regular)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(isProblem ? Color.orange.opacity(0.25) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 3))
            .overlay(alignment: .leading) {
                if isProblem {
                    Rectangle().fill(Color.orange).frame(width: 3)
                }
            }
            .accessibilityLabel(isProblem ? "出错的一行：\(line.text)" : line.text)
            // 空行只是为了排版，VoiceOver 不必停下来读一个「空格」
            .accessibilityHidden(isBlank(line.text))
            .id(line.id)
    }
}

/// 打开「系统设置 → 隐私与安全性 → 完全磁盘访问权限」。
/// 先试 macOS 13 起的新地址，打不开再试原来的地址。
private func openFullDiskAccessSettings() {
    let candidates = [
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    ]
    for item in candidates {
        if let url = URL(string: item), NSWorkspace.shared.open(url) { return }
    }
}
