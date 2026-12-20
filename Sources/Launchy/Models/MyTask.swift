import Foundation

/// 「做什么」
enum TaskAction: Equatable {
    case openApp(String)     // 打开一个程序（.app 路径）
    case runScript(String)   // 运行一个脚本
    case openFile(String)    // 打开一个文件 / 文件夹

    var kind: Kind {
        switch self {
        case .openApp: return .openApp
        case .runScript: return .runScript
        case .openFile: return .openFile
        }
    }

    var path: String {
        switch self {
        case .openApp(let p), .runScript(let p), .openFile(let p): return p
        }
    }

    enum Kind: String, CaseIterable, Identifiable {
        case openApp, runScript, openFile
        var id: String { rawValue }
        var title: String {
            switch self {
            case .openApp: return "打开一个程序"
            case .runScript: return "运行一个脚本"
            case .openFile: return "打开一个文件"
            }
        }
        var icon: String {
            switch self {
            case .openApp: return "app.badge"
            case .runScript: return "terminal"
            case .openFile: return "doc"
            }
        }
    }

    static func make(_ kind: Kind, path: String) -> TaskAction {
        switch kind {
        case .openApp: return .openApp(path)
        case .runScript: return .runScript(path)
        case .openFile: return .openFile(path)
        }
    }

    /// 转成 launchd 的 ProgramArguments
    var programArguments: [String] {
        switch self {
        case .openApp(let p): return ["/usr/bin/open", "-a", p]
        case .runScript(let p): return ["/bin/zsh", p]
        case .openFile(let p): return ["/usr/bin/open", p]
        }
    }

    /// 从 ProgramArguments 反推回来（只认识本软件自己生成的格式）
    init?(arguments: [String]) {
        if arguments.count == 3, arguments[0] == "/usr/bin/open", arguments[1] == "-a" {
            self = .openApp(arguments[2])
        } else if arguments.count == 2, arguments[0] == "/usr/bin/open" {
            self = .openFile(arguments[1])
        } else if arguments.count == 2, arguments[0] == "/bin/zsh" {
            self = .runScript(arguments[1])
        } else {
            return nil
        }
    }
}

/// 给新手的几个「常见用法」：空列表卡片和工具栏「新建任务」菜单共用这一份。
/// 只预先选好「做什么」和「什么时候」，具体用哪个文件仍然由用户自己选，不会替用户做任何决定。
struct TaskStarter: Identifiable, Equatable {
    let id: String
    let title: String
    let example: String
    let icon: String
    let actionKind: TaskAction.Kind
    let schedule: TaskSchedule

    static let all: [TaskStarter] = [
        TaskStarter(id: "login-app", title: "开机自动打开一个程序",
                    example: "比如开机就打开微信或音乐", icon: "bolt",
                    actionKind: .openApp, schedule: .atLogin),
        TaskStarter(id: "daily-file", title: "每天固定时间打开一个文件",
                    example: "比如每天早上 9 点打开待办清单", icon: "calendar",
                    actionKind: .openFile, schedule: .daily(hour: 9, minute: 0)),
        TaskStarter(id: "every-script", title: "每隔一段时间运行一个脚本",
                    example: "比如每隔 1 小时备份一次文件夹", icon: "arrow.clockwise",
                    actionKind: .runScript, schedule: .every(minutes: 60)),
    ]
}

/// 「什么时候」
enum TaskSchedule: Equatable {
    case every(minutes: Int)
    case daily(hour: Int, minute: Int)
    case atLogin

    enum Kind: String, CaseIterable, Identifiable {
        case every, daily, atLogin
        var id: String { rawValue }
        var title: String {
            switch self {
            case .every: return "每隔一段时间"
            case .daily: return "每天固定时间"
            case .atLogin: return "开机时"
            }
        }
        var icon: String {
            switch self {
            case .every: return "arrow.clockwise"
            case .daily: return "calendar"
            case .atLogin: return "bolt"
            }
        }
    }

    /// 「每隔」的单位在分钟和小时之间切换时，尽量让实际间隔保持不变。
    /// - 小时 → 分钟：总是换算（2 小时 → 120 分钟），间隔完全一样。
    /// - 分钟 → 小时：60 分钟以上才换算（60 → 1、90 → 2，四舍五入，至少 1 小时）；
    ///   不到 60 分钟的数字多半是用户正准备填小时数，原样保留。
    /// 返回换算后的数字，以及是否因为不是整小时而做了四舍五入。
    static func convertInterval(_ amount: Int, toHours: Bool) -> (amount: Int, rounded: Bool) {
        guard amount > 0 else { return (amount, false) }
        if !toHours {
            let (m, overflow) = amount.multipliedReportingOverflow(by: 60)
            return overflow ? (amount, false) : (m, false)
        }
        guard amount >= 60 else { return (amount, false) }
        let hours = max(1, amount / 60 + (amount % 60 >= 30 ? 1 : 0))
        return (hours, amount % 60 != 0)
    }

    /// 「每隔」最长一年。再长没有实际意义，而且数字特别大时换算成秒会溢出、让软件直接闪退。
    static let maxIntervalMinutes = 365 * 24 * 60

    /// 把编辑窗口里填的数字安全地换算成分钟。不是正数、超过一年或换算溢出时返回 nil。
    static func intervalMinutes(_ amount: Int, hours: Bool) -> Int? {
        guard amount > 0 else { return nil }
        let (minutes, overflow) = amount.multipliedReportingOverflow(by: hours ? 60 : 1)
        guard !overflow, minutes <= maxIntervalMinutes else { return nil }
        return minutes
    }

    /// 间隔超过一天时的提醒（不阻止保存）：换成「大约几天一次」，并说明重启后会重新计时。
    /// launchd 的 StartInterval 从任务载入（登录）那一刻开始计时，电脑每天关机或重启的话，
    /// 间隔比一天长的任务可能永远等不到运行。
    static func longIntervalNote(minutes: Int) -> String? {
        guard minutes > 24 * 60, minutes <= maxIntervalMinutes else { return nil }
        let days: String
        if minutes % (24 * 60) == 0 {
            days = "\(minutes / (24 * 60))"
        } else {
            let tenths = (minutes * 10 + 720) / (24 * 60) // 四舍五入到 0.1 天
            days = tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
        }
        let gap = minutes % 60 == 0 ? "\(minutes / 60) 小时" : "\(minutes) 分钟"
        return "每隔 \(gap)，也就是大约 \(days) 天才运行一次。注意：每次重启或重新登录后会重新计时，电脑如果不是一直开着，可能一直等不到它运行。想每天跑一次，选「每天固定时间」更稳。"
    }

    /// 间隔太短时的提醒（不阻止保存）。少于 5 分钟很容易刷屏或费电；按「做什么」给不同说法。
    /// 编辑窗口和「我的任务」列表共用，保证两处说法一致。
    static func shortIntervalNote(minutes: Int, action: TaskAction.Kind) -> String? {
        guard minutes > 0, minutes < 5 else { return nil }
        let every = minutes == 1 ? "每分钟" : "每隔 \(minutes) 分钟"
        switch action {
        case .openApp:
            return "\(every)打开一次有点频繁：程序会一次次跳到最前面，关掉后也很快又会自己弹出来。如果只是想让它一直开着，选「开机时」就够了。"
        case .openFile:
            return "\(every)打开一次有点频繁：文件会一次次弹到最前面，可能打断你手上的事。没有特别需要的话，建议 5 分钟以上。"
        case .runScript:
            return "\(every)运行一次有点频繁，会让电脑更费电；脚本还没跑完时，下一次会被跳过。没有特别需要的话，建议 5 分钟以上。"
        }
    }

    var kind: Kind {
        switch self {
        case .every: return .every
        case .daily: return .daily
        case .atLogin: return .atLogin
        }
    }

    /// 给人看的说法
    var humanText: String {
        switch self {
        case .every(let m):
            if m % 60 == 0 { return "每隔 \(m / 60) 小时" }
            return "每隔 \(m) 分钟"
        case .daily(let h, let m):
            return String(format: "每天 %02d:%02d", h, m)
        case .atLogin:
            return "开机登录时"
        }
    }

    /// 下一次按计划运行的时间。只有「每天固定时间」能算准：
    /// 「每隔一段时间」从启用那一刻开始算，launchd 不告诉我们；「开机时」没有固定时间。
    func nextDailyRun(after now: Date, calendar: Calendar = .current) -> Date? {
        guard case .daily(let h, let m) = self else { return nil }
        return calendar.nextDate(after: now, matching: DateComponents(hour: h, minute: m, second: 0),
                                 matchingPolicy: .nextTime)
    }

    /// 编辑窗口里的预览：保存后什么时候第一次运行（新手最常见的疑问是「建好了怎么没动静」）
    func firstRunPreview(now: Date = Date()) -> String {
        switch self {
        case .every(let m):
            let gap = m % 60 == 0 ? "\(m / 60) 小时" : "\(m) 分钟"
            return "保存后不会马上运行，大约 \(gap)后第一次运行，之后每隔 \(gap)一次。想先试试，可以在列表里右键「立即运行一次」。"
        case .daily:
            guard let next = nextDailyRun(after: now) else { return "到点时电脑在睡眠的话，醒来后会补上一次。" }
            return "第一次会在\(RunTimeText.text(next, now: now))运行。到点时电脑在睡眠的话，醒来后会补上一次。"
        case .atLogin:
            return "保存后会马上运行一次，之后每次开机、登录到桌面时运行。"
        }
    }
}

/// 一个「我的任务」，对应 ~/Library/LaunchAgents/com.launchy.xxx.plist
struct MyTask: Identifiable, Equatable {
    static let labelPrefix = "com.launchy."

    var label: String
    var name: String
    var action: TaskAction
    var schedule: TaskSchedule

    // 以下是运行时状态，不写进 plist
    var isPaused = false
    var isLoaded = false
    var lastExitStatus: Int?
    /// 本次加载以来运行过几次（重启电脑、暂停后恢复、保存修改后会从 0 重新数）
    var runCount: Int?
    /// 要打开 / 运行的程序、脚本或文件已经确定不存在了（被移走或删除）
    var targetMissing = false
    /// 上次运行失败时，从运行记录里认出的具体原因（认不出来为 nil）
    var logHint: String?
    /// 运行记录超过 `largeLogThreshold` 时的大小（按 MB 取整，免得每次多写几个字就让列表重画）；
    /// 没超过时为 nil
    var largeLogBytes: Int64?

    /// 运行记录多大算「很大了」：10 MB 的纯文字大约是十几万行，正常任务很难写到这么多
    static let largeLogThreshold: Int64 = 10 * 1024 * 1024

    /// 「只留最后一部分」时留下多少：1 MB 大约一两万行，足够看清最近几次运行的情况
    static let keptLogBytes: Int64 = 1024 * 1024

    /// 运行记录超过这么大，才值得给「只留最后 1 MB」：再小的话留下的和原来差不多
    static let trimOfferBytes: Int64 = 2 * keptLogBytes

    /// 把运行记录的实际大小换算成 `largeLogBytes`（没超过阈值时为 nil）
    static func largeLogBytes(fromSize size: Int64?) -> Int64? {
        guard let size, size >= largeLogThreshold else { return nil }
        let mb: Int64 = 1024 * 1024
        return size / mb * mb
    }

    /// 给人看的文件大小，例如「120 MB」「1.2 GB」
    static func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// 运行记录很大时，副标题后面的灰色小字和完整说明
    var largeLogNote: (short: String, detail: String)? {
        guard let bytes = largeLogBytes else { return nil }
        let size = Self.sizeText(bytes)
        return ("运行记录很大（\(size)）",
                "这个任务的运行记录已经有 \(size) 了，会一直占着磁盘空间。"
                + "通常是任务一直在打印很多内容，或者反复出错。"
                + "可以先打开运行记录看一眼，点「腾出空间…」只留最后 1 MB（最近的输出还在，出了问题照样能查），或者全部清空，任务本身不受影响。")
    }

    /// 目标文件给人看的名字，例如「微信」「备份」
    var targetName: String {
        URL(fileURLWithPath: action.path).deletingPathExtension().lastPathComponent
    }

    /// 搜索时一起比对的文字：任务名称、要打开 / 运行的文件名（含扩展名）、
    /// 程序在访达里显示的名字（例如「微信」）、做什么、什么时候、当前状态。
    /// 任务名起得随意也能搜到，例如搜「微信」「.sh」「脚本」「每天」「暂停」。
    var searchableTexts: [String] {
        var texts = [name, action.kind.title, schedule.humanText]
        if !action.path.isEmpty {
            let url = URL(fileURLWithPath: action.path)
            texts.append(url.lastPathComponent)
            if action.kind == .openApp {
                // 本地化的程序名（WeChat.app → 微信）；文件不存在时返回原文件名，不会出错
                texts.append(FileManager.default.displayName(atPath: action.path))
            }
        }
        if isPaused { texts.append("已暂停") }
        if targetMissing { texts.append("找不到文件") }
        if lastRunFailed { texts.append("出错了 失败") }
        if let caution = scheduleCaution { texts.append(caution.short) }
        if largeLogBytes != nil { texts.append("运行记录很大") }
        return texts
    }

    /// 搜索框里的字是否和这个任务有关（不区分大小写；空格隔开的几个词要都对得上）
    func matches(search query: String) -> Bool {
        let words = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return true }
        let texts = searchableTexts
        return words.allSatisfy { word in texts.contains { $0.localizedCaseInsensitiveContains(word) } }
    }

    /// 出问题时建议用户做的下一步（「怎么修」按钮）
    enum FixIt: Equatable {
        case rechoose   // 目标文件找不到了：重新选择
        case viewLog    // 运行失败：看运行记录里的详细原因

        var title: String {
            switch self {
            case .rechoose: return "重新选择…"
            case .viewLog: return "查看运行记录"
            }
        }
    }

    /// 当前最该做的修复动作；没问题时为 nil
    var fixIt: FixIt? {
        if targetMissing { return .rechoose }
        if lastRunFailed { return .viewLog }
        return nil
    }

    /// 是否需要用户注意（文件丢了，或者上次运行失败）
    var needsAttention: Bool { targetMissing || lastRunFailed }

    /// 上次运行的结果，给人看的一句话；暂停或没加载时为 nil
    var lastRunText: String? {
        // 文件丢了最要紧：不管暂停与否都先说清楚，免得恢复后才发现跑不起来
        if targetMissing { return "找不到「\(targetName)」了，可能被移走或删除，重新选一下就好" }
        guard isLoaded, !isPaused else { return nil }
        guard let runs = runCount, runs > 0 else {
            // 拿不到次数时，至少根据退出码说一句
            if let code = lastExitStatus, code != 0 { return "上次运行失败：" + failureReason(code) }
            return runCount == 0 ? "还没运行过，右键「立即运行一次」可以先试试" : nil
        }
        let times = "本次启用以来运行了 \(runs) 次"
        guard let code = lastExitStatus else { return "正在运行 · " + times }
        if code == 0 { return "上次运行成功 · " + times }
        return "上次运行失败：" + failureReason(code) + " · " + times
    }

    /// 失败原因：优先用运行记录里认出的具体问题，认不出来再按退出码解释
    private func failureReason(_ code: Int) -> String {
        logHint ?? TaskExitReason.text(code, action: action)
    }

    /// 列表里显示的「下次：明天 09:00」；只有每天固定时间、并且正在启用的任务才有
    func nextRunText(now: Date = Date()) -> String? {
        guard isLoaded, !isPaused, !targetMissing, let next = schedule.nextDailyRun(after: now) else { return nil }
        return "下次：" + RunTimeText.text(next, now: now)
    }

    /// 「每隔」设得不太稳妥时，列表副标题后面的灰色小字和完整说明。
    /// 以前只有在编辑窗口里改间隔时才看得到提醒，早就建好（或从别处拷来）的任务一直不知道。
    /// 暂停的任务不会运行，不提示；只是提醒，不影响任务本身。
    struct ScheduleCaution: Equatable {
        let short: String   // 列表里的灰色小字，例如「运行很频繁」
        let detail: String  // 鼠标停留 / 读屏时的完整说明，和编辑窗口里的提醒一样
    }

    var scheduleCaution: ScheduleCaution? {
        guard !isPaused, case .every(let minutes) = schedule else { return nil }
        if let detail = TaskSchedule.shortIntervalNote(minutes: minutes, action: action.kind) {
            return ScheduleCaution(short: "运行很频繁", detail: detail)
        }
        if let detail = TaskSchedule.longIntervalNote(minutes: minutes) {
            return ScheduleCaution(short: "重启后会重新计时", detail: detail)
        }
        return nil
    }

    /// 上次运行是否失败
    var lastRunFailed: Bool { !isPaused && (lastExitStatus ?? 0) != 0 }

    var id: String { label }

    /// 一句话总结，例如「每隔 60 分钟，自动打开「清理下载」。」
    var summary: String {
        TaskSummary.make(action: action, schedule: schedule)
    }

    var plistURL: URL { Paths.userAgents.appendingPathComponent("\(label).plist") }
    var logURL: URL { Paths.logs.appendingPathComponent("\(label).log") }

    /// 生成 launchd 能读懂的字典
    func toPlist() -> [String: Any] {
        var dict: [String: Any] = [
            "Label": label,
            "ProgramArguments": action.programArguments,
            "StandardOutPath": logURL.path,
            "StandardErrorPath": logURL.path,
            // 自定义字段：launchd 会忽略它，我们用来保存好听的名字
            "LaunchyName": name
        ]
        switch schedule {
        case .every(let minutes):
            dict["StartInterval"] = max(1, minutes) * 60
        case .daily(let hour, let minute):
            dict["StartCalendarInterval"] = ["Hour": hour, "Minute": minute]
        case .atLogin:
            dict["RunAtLoad"] = true
        }
        return dict
    }

    /// 从 plist 字典读回来；不是本软件格式的返回 nil
    init?(plist: [String: Any]) {
        guard let label = plist["Label"] as? String,
              label.hasPrefix(MyTask.labelPrefix),
              let args = plist["ProgramArguments"] as? [String],
              let action = TaskAction(arguments: args) else { return nil }
        self.label = label
        self.name = (plist["LaunchyName"] as? String) ?? label
        self.action = action
        if let seconds = plist["StartInterval"] as? Int {
            self.schedule = .every(minutes: max(1, seconds / 60))
        } else if let cal = plist["StartCalendarInterval"] as? [String: Any] {
            self.schedule = .daily(hour: cal["Hour"] as? Int ?? 0, minute: cal["Minute"] as? Int ?? 0)
        } else {
            self.schedule = .atLogin
        }
    }

    init(name: String, action: TaskAction, schedule: TaskSchedule) {
        self.label = MyTask.labelPrefix + UUID().uuidString.prefix(8).lowercased()
        self.name = name
        self.action = action
        self.schedule = schedule
    }
}

/// 把时间说成「今天 14:00」「明天 09:00」「11月12日 09:00」
enum RunTimeText {
    static func text(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let hm = calendar.dateComponents([.hour, .minute], from: date)
        let clock = String(format: "%02d:%02d", hm.hour ?? 0, hm.minute ?? 0)
        if calendar.isDate(date, inSameDayAs: now) { return "今天 " + clock }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) { return "明天 " + clock }
        let md = calendar.dateComponents([.month, .day], from: date)
        return "\(md.month ?? 0)月\(md.day ?? 0)日 " + clock
    }
}

/// 把退出码翻译成人话
enum TaskExitReason {
    static func text(_ code: Int, action: TaskAction) -> String {
        if code < 0 { return "被系统强制结束了（信号 \(-code)）" }
        switch code {
        case 1 where action.kind != .runScript:
            return "没能打开，要打开的程序或文件可能被移走或删除了"
        case 126: return "脚本没有执行权限"
        case 127: return "脚本里有找不到的命令"
        case 78: return "配置有问题，launchd 拒绝运行"
        case 128...: return "被系统强制结束了（信号 \(code - 128)）"
        default: return "退出码 \(code)，运行记录里有详细信息"
        }
    }
}

enum TaskSummary {
    static func make(action: TaskAction, schedule: TaskSchedule) -> String {
        let target = action.path.isEmpty
            ? "（还没选）"
            : "「" + URL(fileURLWithPath: action.path).deletingPathExtension().lastPathComponent + "」"
        let verb: String
        switch action.kind {
        case .openApp: verb = "打开程序"
        case .runScript: verb = "运行脚本"
        case .openFile: verb = "打开文件"
        }
        return "\(schedule.humanText)，自动\(verb)\(target)。"
    }
}

/// 常用路径
enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let userAgents = home.appendingPathComponent("Library/LaunchAgents")
    static let logs = home.appendingPathComponent("Library/Logs/Launchy")
    static let support = home.appendingPathComponent("Library/Application Support/Launchy")

    static let globalAgents = URL(fileURLWithPath: "/Library/LaunchAgents")
    static let globalDaemons = URL(fileURLWithPath: "/Library/LaunchDaemons")
    static let systemAgents = URL(fileURLWithPath: "/System/Library/LaunchAgents")
    static let systemDaemons = URL(fileURLWithPath: "/System/Library/LaunchDaemons")
}
