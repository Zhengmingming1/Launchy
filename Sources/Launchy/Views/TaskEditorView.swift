import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 「新建任务 / 修改任务」弹窗。尽量只问两个问题：做什么？什么时候做？
struct TaskEditorView: View {
    let original: MyTask?
    /// 从「常见用法」进来时，预先选好的做法（空列表卡片或工具栏「新建任务」菜单，只影响新建）
    let starter: TaskStarter?
    let onSave: (MyTask) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var name: String
    @State private var actionKind: TaskAction.Kind
    @State private var path: String
    @State private var scheduleKind: TaskSchedule.Kind
    @State private var amount: Int
    @State private var unitIsHour: Bool
    @State private var time: Date
    /// 点了还不能保存的按钮时，让缺的那一项描边闪几下，把视线带过去。
    @State private var blockedHighlightOn = false
    @State private var blockedHighlightTask: Task<Void, Never>?
    /// 间隔数字还没填对时，闪动的同时把光标放进输入框，方便直接改。
    @FocusState private var amountFieldFocused: Bool
    /// 切换单位时不是整小时、做了四舍五入：记下「原来几分钟 → 现在几小时」，用来说一句。
    @State private var roundedUnitNote: (minutes: Int, hours: Int)?

    init(task: MyTask?, starter: TaskStarter? = nil, onSave: @escaping (MyTask) -> Void) {
        self.original = task
        // 修改已有任务时一律以任务本身为准，不套用模板
        let usedStarter = task == nil ? starter : nil
        self.starter = usedStarter
        self.onSave = onSave
        let initialSchedule = task?.schedule ?? usedStarter?.schedule
        _name = State(initialValue: task?.name ?? "")
        _actionKind = State(initialValue: task?.action.kind ?? usedStarter?.actionKind ?? .openApp)
        _path = State(initialValue: task?.action.path ?? "")
        _scheduleKind = State(initialValue: initialSchedule?.kind ?? .every)

        var amount = 60, hour = false
        var time = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
        switch initialSchedule {
        case .every(let m)?:
            if m % 60 == 0 { amount = m / 60; hour = true } else { amount = m }
        case .daily(let h, let m)?:
            time = Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? time
        default: break
        }
        _amount = State(initialValue: amount)
        _unitIsHour = State(initialValue: hour)
        _time = State(initialValue: time)
    }

    /// 根据当前选择拼出来的计划
    private var schedule: TaskSchedule {
        switch scheduleKind {
        case .every:
            // 数字填得特别大时不能直接相乘（会溢出闪退），先按最长一年算，保存时会拦住
            return .every(minutes: TaskSchedule.intervalMinutes(max(1, amount), hours: unitIsHour)
                          ?? TaskSchedule.maxIntervalMinutes)
        case .daily:
            let c = Calendar.current.dateComponents([.hour, .minute], from: time)
            return .daily(hour: c.hour ?? 0, minute: c.minute ?? 0)
        case .atLogin:
            return .atLogin
        }
    }

    private var action: TaskAction { .make(actionKind, path: path) }
    private var canSave: Bool { saveBlockedStep == nil }
    /// 还差哪一步才能保存（nil 表示可以保存）。按钮旁的小字和读屏提示共用这一句。
    private var saveBlockedStep: String? {
        if path.isEmpty { return "先在「做什么」下面点「选择…」选一个文件" }
        if scheduleKind == .every && amount <= 0 { return "间隔要大于 0，比如每隔 30 分钟" }
        if intervalTooLong { return "间隔太长了，最长一年（8760 小时）" }
        return nil
    }
    /// 「每隔」填的数字超过一年（或大到没法换算）
    private var intervalTooLong: Bool {
        scheduleKind == .every && amount > 0 && TaskSchedule.intervalMinutes(amount, hours: unitIsHour) == nil
    }
    /// 间隔这一行需要用户改：不是正数，或者太长
    private var intervalInvalid: Bool { scheduleKind == .every && (amount <= 0 || intervalTooLong) }
    /// 间隔超过一天时的温和提醒（不阻止保存）
    private var longIntervalNote: String? {
        guard scheduleKind == .every, let m = TaskSchedule.intervalMinutes(amount, hours: unitIsHour) else { return nil }
        return TaskSchedule.longIntervalNote(minutes: m)
    }
    /// 为什么现在还不能保存（读屏用户看不到按钮变灰，要说出来）
    private var saveBlockedReason: String? { saveBlockedStep.map { "还不能保存：\($0)" } }
    /// 间隔太短时的温和提醒（不阻止保存）。少于 5 分钟很容易刷屏或费电。
    private var shortIntervalNote: String? {
        guard scheduleKind == .every, !unitIsHour else { return nil }
        return TaskSchedule.shortIntervalNote(minutes: amount, action: actionKind)
    }
    /// 切换到「小时」时四舍五入过，提醒一句；用户再改数字或单位后就不再显示。
    private var unitRoundingNote: String? {
        guard scheduleKind == .every, unitIsHour, let n = roundedUnitNote, amount == n.hours else { return nil }
        return "\(n.minutes) 分钟不是整小时，已按 \(n.hours) 小时算。想要更准的话，可以切回「分钟」。"
    }
    /// 选中的文件已经找不到了（例如修改一个旧任务，而程序已被移走）
    private var pathMissing: Bool { !path.isEmpty && ServiceItem.isProgramMissing(path) }
    /// 当前闪动要标出「选择…」那一行（还没选文件）
    private var shouldHighlightPath: Bool { blockedHighlightOn && path.isEmpty }
    /// 当前闪动要标出间隔那一行（已选文件，但间隔不是正数）
    private var shouldHighlightInterval: Bool {
        blockedHighlightOn && !path.isEmpty && intervalInvalid
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(original == nil ? "新建任务" : "修改任务").font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            if let starter {
                Label("已按「\(starter.title)」帮你选好了，只差在「做什么」下面选一个文件。其他都可以随时改。",
                      systemImage: "sparkles")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("给任务起个名字").font(.headline)
                .accessibilityAddTraits(.isHeader)
            TextField("比如：清理下载文件夹", text: $name)
                .textFieldStyle(.roundedBorder)
                // 占位文字会随输入消失，VoiceOver 需要一个固定的名字
                .accessibilityLabel("任务名字")
                .accessibilityHint("可以不填，不填就用所选文件的名字")

            Text("① 做什么？").font(.headline)
                .accessibilityAddTraits(.isHeader)
            ChoiceRow(options: TaskAction.Kind.allCases, selection: $actionKind,
                      title: { $0.title }, icon: { $0.icon }, groupName: "做什么")
            HStack {
                Image(systemName: "folder")
                    .accessibilityHidden(true)
                Text(path.isEmpty ? "还没有选择" : (path as NSString).lastPathComponent)
                    .foregroundStyle(path.isEmpty ? .secondary : .primary)
                    .lineLimit(1).truncationMode(.middle)
                    .accessibilityLabel(path.isEmpty
                        ? "还没有选择\(actionKind.title)要用的文件"
                        : "已选择：\((path as NSString).lastPathComponent)\(pathMissing ? "，但现在找不到它了" : "")")
                Spacer()
                Button("选择…", action: choosePath)
                    .accessibilityLabel(path.isEmpty ? "选择文件" : "重新选择文件")
                    .accessibilityHint("打开选择窗口，挑一个\(actionKind.title)要用的文件")
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6)
                .stroke(pathMissing ? AnyShapeStyle(Color.orange) : AnyShapeStyle(HierarchicalShapeStyle.quaternary)))
            // 点灰按钮时叠一层更粗的橙色描边并闪动；已有「找不到文件」橙框时不会走到这里（那不阻止保存）
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.orange, lineWidth: shouldHighlightPath ? 2.5 : 1)
                    .opacity(shouldHighlightPath ? 1 : 0)
            )
            if pathMissing {
                Label("找不到「\((path as NSString).lastPathComponent)」了，它可能被移走或删除。请点「选择…」重新选一个，不然任务到时候会运行失败。",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("② 什么时候做？").font(.headline)
                .accessibilityAddTraits(.isHeader)
            ChoiceRow(options: TaskSchedule.Kind.allCases, selection: $scheduleKind,
                      title: { $0.title }, icon: { $0.icon }, groupName: "什么时候做")
            scheduleDetail
            // 换单位时四舍五入过，说一句，免得以为间隔被悄悄改了
            if let note = unitRoundingNote {
                Label(note, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            // 间隔太短时温和提醒一句，仍然可以保存
            if let note = shortIntervalNote {
                Label(note, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
                    .accessibilityLabel("提醒：\(note)")
            }
            // 间隔超过一天：换成「大约几天一次」，并提醒重启后会重新计时，仍然可以保存
            if let note = longIntervalNote {
                Label(note, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
                    .accessibilityLabel("提醒：\(note)")
            }

            // 一句话总结，让人一眼看懂
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(TaskSummary.make(action: action, schedule: schedule))
                    // 告诉用户保存后什么时候第一次运行，免得以为「建好了没反应」
                    Text(original?.isPaused == true
                         ? "这个任务现在是暂停的，打开开关恢复后才会按计划运行。"
                         : schedule.firstRunPreview())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: "checkmark.circle.fill")
            }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                // 总结和第一次运行的说明合成一句读出
                .accessibilityElement(children: .combine)

            HStack {
                // 按钮变灰时，在旁边直接写出还差哪一步，不让人对着灰按钮猜
                if let step = saveBlockedStep {
                    Label("还差一步：\(step)", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(blockedHighlightOn ? Color.orange : Color.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                        // 读屏会在「创建任务」按钮的提示里说出同一句，这里不重复念
                        .accessibilityHidden(true)
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "创建任务" : "保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    // 看起来是灰的，但仍然能点；真正 disabled 会把点击吞掉，新手会以为卡住了
                    .opacity(canSave ? 1 : 0.5)
                    .saturation(canSave ? 1 : 0)
                    .accessibilityHint(saveBlockedReason ?? "")
            }
            .animation(.easeInOut(duration: 0.15), value: saveBlockedStep)
        }
        .animation(.easeInOut(duration: 0.15), value: shortIntervalNote)
        .animation(.easeInOut(duration: 0.15), value: unitRoundingNote)
        .animation(.easeInOut(duration: 0.15), value: longIntervalNote)
        .padding(24)
        .frame(width: 600)
        .onChange(of: actionKind) { _ in path = "" } // 换了类型，之前选的路径多半不适用
        .onChange(of: canSave) { ok in
            // 补全之后立刻停掉闪动，避免描边留在已经填好的地方
            if ok {
                blockedHighlightTask?.cancel()
                blockedHighlightOn = false
            }
        }
        .onDisappear { blockedHighlightTask?.cancel() }
    }

    /// 「每隔」下面一点就填好的常用间隔（都在 5 分钟 ~ 1 天的稳妥区间内，不会触发过短或过长提醒）
    private struct IntervalPreset: Identifiable {
        let amount: Int
        let unitIsHour: Bool
        var id: Int { minutes }
        var minutes: Int { amount * (unitIsHour ? 60 : 1) }
        var title: String { "\(amount) \(unitIsHour ? "小时" : "分钟")" }
    }

    private static let intervalPresets: [IntervalPreset] = [
        IntervalPreset(amount: 15, unitIsHour: false),
        IntervalPreset(amount: 30, unitIsHour: false),
        IntervalPreset(amount: 1, unitIsHour: true),
        IntervalPreset(amount: 6, unitIsHour: true),
        IntervalPreset(amount: 12, unitIsHour: true),
    ]

    /// 切换单位的绑定：只有用户手动切「分钟 / 小时」时才换算数字（避免「60 分钟」一切就变成「60 小时」）；
    /// 点常用选项直接填好数字和单位，不触发换算。
    private var unitPickerBinding: Binding<Bool> {
        Binding(
            get: { unitIsHour },
            set: { toHours in
                guard toHours != unitIsHour else { return }
                let result = TaskSchedule.convertInterval(amount, toHours: toHours)
                roundedUnitNote = (toHours && result.rounded) ? (amount, result.amount) : nil
                amount = result.amount
                unitIsHour = toHours
            }
        )
    }

    private func applyIntervalPreset(_ preset: IntervalPreset) {
        let wasFocused = amountFieldFocused
        amountFieldFocused = false
        roundedUnitNote = nil
        amount = preset.amount
        unitIsHour = preset.unitIsHour
        if wasFocused {
            // 失焦时 TextField 可能把还没提交的旧输入写回 amount，下一拍再落一次预设值
            DispatchQueue.main.async {
                roundedUnitNote = nil
                amount = preset.amount
                unitIsHour = preset.unitIsHour
            }
        }
    }

    @ViewBuilder private var scheduleDetail: some View {
        switch scheduleKind {
        case .every:
            let currentMinutes = TaskSchedule.intervalMinutes(amount, hours: unitIsHour)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("每隔")
                        .accessibilityHidden(true)
                    TextField("", value: $amount, format: .number)
                        .frame(width: 60).textFieldStyle(.roundedBorder)
                        .focused($amountFieldFocused)
                        .accessibilityLabel("每隔多少\(unitIsHour ? "小时" : "分钟")运行一次")
                    Picker("", selection: unitPickerBinding) {
                        Text("分钟").tag(false)
                        Text("小时").tag(true)
                    }
                    .labelsHidden().frame(width: 80)
                    .accessibilityLabel("间隔单位")
                    Text("运行一次")
                        .accessibilityHidden(true)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.orange, lineWidth: shouldHighlightInterval ? 2.5 : 1)
                        .padding(-6)
                        .opacity(shouldHighlightInterval ? 1 : 0)
                )
                HStack(spacing: 6) {
                    Text("常用：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    ForEach(Self.intervalPresets) { preset in
                        let on = currentMinutes == preset.minutes
                        Button { applyIntervalPreset(preset) } label: {
                            Text(preset.title)
                                .font(.caption)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .foregroundStyle(on ? Color.accentColor : .primary)
                                .background(on ? Color.accentColor.opacity(0.12) : .clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6)
                                    .stroke(on ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: 1))
                                .contentShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("每隔\(preset.title)")
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityHint(on ? "" : "点一下填入每隔\(preset.title)")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("常用间隔")
            }
        case .daily:
            DatePicker("每天的", selection: $time, displayedComponents: .hourAndMinute)
                .frame(width: 200)
                .accessibilityLabel("每天运行的时间")
        case .atLogin:
            Text("每次开机、登录到桌面后运行一次。").foregroundStyle(.secondary)
        }
    }

    private func choosePath() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = actionKind == .openFile
        panel.allowsMultipleSelection = false
        switch actionKind {
        case .openApp:
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.allowedContentTypes = [.application]
        case .runScript:
            panel.message = "选择一个脚本文件（如 .sh）"
        case .openFile:
            break
        }
        if panel.runModal() == .OK, let url = panel.url {
            path = url.path
            if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
        }
    }

    private func save() {
        // 按钮在未填完时仍可点，这里必须拦住，绝不能写出一份不完整的 plist
        guard canSave else {
            showBlockedField()
            return
        }
        var task = original ?? MyTask(name: "", action: action, schedule: schedule)
        task.name = name.trimmingCharacters(in: .whitespaces).isEmpty
            ? (path as NSString).lastPathComponent : name
        task.action = action
        task.schedule = schedule
        onSave(task)
        dismiss()
    }

    /// 表单还没填完：不保存、不关窗口，只是把缺的那一项闪几下描边，并让读屏读出原因。
    private func showBlockedField() {
        if let reason = saveBlockedReason {
            NSAccessibility.post(
                element: (NSApp.keyWindow ?? NSApp) as Any,
                notification: .announcementRequested,
                userInfo: [
                    .announcement: reason,
                    .priority: NSNumber(value: NSAccessibilityPriorityLevel.medium.rawValue)
                ]
            )
        }
        if !path.isEmpty, intervalInvalid {
            amountFieldFocused = true
        }
        pulseBlockedField()
    }

    /// 描边闪 3 下；系统开了「减少动态效果」时改为亮一下再慢慢褪去，避免连闪。
    private func pulseBlockedField() {
        blockedHighlightTask?.cancel()
        blockedHighlightOn = false
        let reduced = reduceMotion
        blockedHighlightTask = Task { @MainActor in
            if reduced {
                withAnimation(.easeInOut(duration: 0.15)) {
                    blockedHighlightOn = true
                }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    blockedHighlightOn = false
                }
                return
            }
            let half: UInt64 = 160_000_000
            for i in 0..<3 {
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.16)) {
                    blockedHighlightOn = true
                }
                try? await Task.sleep(nanoseconds: half)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.16)) {
                    blockedHighlightOn = false
                }
                if i < 2 {
                    try? await Task.sleep(nanoseconds: half)
                }
            }
        }
    }
}

/// 三选一的大按钮
struct ChoiceRow<T: Hashable & Identifiable>: View {
    let options: [T]
    @Binding var selection: T
    let title: (T) -> String
    let icon: (T) -> String
    /// 给读屏用的分组名，例如「做什么」
    var groupName: String = ""

    var body: some View {
        HStack(spacing: 10) {
            ForEach(options) { option in
                let on = option == selection
                Button { selection = option } label: {
                    Label(title(option), systemImage: icon(option))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(on ? Color.accentColor : .primary)
                        .background(on ? Color.accentColor.opacity(0.1) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .stroke(on ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: 1.5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // 选中状态只靠颜色区分，读屏要单独说出「已选择」
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityHint(on ? "" : "选择「\(title(option))」")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(groupName)
    }
}
