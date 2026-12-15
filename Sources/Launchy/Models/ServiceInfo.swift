import Foundation
import AppKit

/// 从 plist 里读出来、给详情页用的完整信息
struct ServiceInfo {
    let item: ServiceItem
    let dict: [String: Any]

    init(item: ServiceItem) {
        self.item = item
        self.dict = PlistIO.read(item.plistURL) ?? [:]
    }

    var program: String? {
        (dict["Program"] as? String) ?? arguments.first
    }
    var arguments: [String] { dict["ProgramArguments"] as? [String] ?? [] }
    var runAtLoad: Bool { dict["RunAtLoad"] as? Bool ?? false }
    var startInterval: Int? { dict["StartInterval"] as? Int }
    var watchPaths: [String] { dict["WatchPaths"] as? [String] ?? [] }

    /// 是否可编辑：用户自己目录和 /Library 下的可以，苹果的只读
    var editable: Bool { item.scope == .user || item.scope == .allUsers || item.scope == .daemon }

    // MARK: - 所属程序

    /// 优先从程序路径里找 .app；再试 AssociatedBundleIdentifiers / 标签对应的 bundle id
    var owningAppURL: URL? {
        var ids: [String] = []
        if let s = dict["AssociatedBundleIdentifiers"] as? String { ids.append(s) }
        if let a = dict["AssociatedBundleIdentifiers"] as? [String] { ids += a }
        return AppResolver.resolve(label: item.label, program: program, extraBundleIDs: ids)
    }

    var owningAppName: String? {
        owningAppURL.map { $0.deletingPathExtension().lastPathComponent }
    }

    // MARK: - 什么时候运行

    var whenText: String {
        var parts: [String] = []
        if runAtLoad { parts.append("开机登录时启动") }
        if let keep = dict["KeepAlive"] {
            if (keep as? Bool) == true { parts.append("一直在后台运行，退出后会被自动拉起") }
            else if keep is [String: Any] { parts.append("满足特定条件时保持运行") }
        }
        if let s = startInterval { parts.append("每隔 \(humanSeconds(s)) 运行一次") }
        if let cal = dict["StartCalendarInterval"] {
            let list = (cal as? [[String: Any]]) ?? ((cal as? [String: Any]).map { [$0] } ?? [])
            for c in list { parts.append(calendarText(c)) }
        }
        if !watchPaths.isEmpty { parts.append("这些文件变化时运行：\(watchPaths.joined(separator: "、"))") }
        if dict["MachServices"] != nil && parts.isEmpty { parts.append("被其他程序调用时才启动") }
        if dict["LaunchEvents"] != nil { parts.append("特定系统事件发生时运行") }
        return parts.isEmpty ? "按需启动（没有固定时间）" : parts.joined(separator: "；")
    }

    /// 第三方服务自己的「每隔」设得特别短（少于 5 分钟）或特别长（超过一天）时，详情页里的灰色说明。
    /// 和「我的任务」的「运行很频繁 / 重启后会重新计时」是同一个道理，但这里只是解释，不改别人的配置。
    /// 苹果的系统服务（不可编辑）和已经关掉的项不提示。
    var intervalCaution: String? {
        guard editable, !item.isDisabled, let s = startInterval, s > 0 else { return nil }
        if s < 5 * 60 {
            return "它每隔 \(humanSeconds(s)) 就运行一次，比较频繁。这是它自己的设置，多半是在检查更新或同步，一般不用管；如果觉得电脑变慢或费电，又用不到这个功能，可以把它关掉。"
        }
        if s > 86400 {
            let tenths = (s * 10 + 43200) / 86400 // 四舍五入到 0.1 天
            let days = s % 86400 == 0 ? "\(s / 86400)" : (tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)")
            return "它每隔 \(humanSeconds(s))（大约 \(days) 天）才运行一次。注意：每次重启或重新登录后会重新计时，电脑如果不是一直开着，它可能一直等不到运行。这是它自己的设置，本软件不会去改。"
        }
        return nil
    }

    /// KeepAlive 的种类：`.always` 是退出就被拉起；`.conditional` 是满足条件（网络、某个文件存在等）时保持运行
    enum KeepAliveKind { case always, conditional }

    var keepAlive: KeepAliveKind? {
        guard let keep = dict["KeepAlive"] else { return nil }
        if (keep as? Bool) == true { return .always }
        if let d = keep as? [String: Any], !d.isEmpty { return .conditional }
        return nil
    }

    /// 第三方服务设置了「一直在后台运行」时，详情页里的灰色说明：为什么在活动监视器里结束它没用、想停该怎么做。
    /// 只是解释，不改别人的配置。苹果的系统服务（不可编辑）和已经关掉的项不提示。
    var keepAliveNote: String? {
        guard editable, !item.isDisabled, let kind = keepAlive else { return nil }
        switch kind {
        case .always:
            return "它被设成「一直在后台运行」：退出或被结束后，系统会在几秒内把它重新打开，所以在活动监视器里强制退出它、或点下面的「停止」都只能停一下。不想让它运行，就回到「开机自启动」列表把它关掉（随时能再打开）。"
        case .conditional:
            return "它被设成「满足特定条件时保持运行」（比如联网时、某个文件存在时）：条件满足时，即使退出也会被系统重新打开。不想让它运行，就回到「开机自启动」列表把它关掉（随时能再打开）。"
        }
    }

    /// 点「停止」成功后的提示：按有没有设 KeepAlive 说清楚会不会被重新拉起
    var stopResultText: String {
        switch keepAlive {
        case .always:
            return "已请它退出。不过它被设成「一直在后台运行」，系统通常会在几秒内把它重新打开。想让它彻底不运行，请回到「开机自启动」列表把它关掉。"
        case .conditional:
            return "已请它退出。它被设成「满足特定条件时保持运行」，条件满足时系统可能会把它重新打开。想让它彻底不运行，请回到「开机自启动」列表把它关掉。"
        case nil:
            return "已请它退出。它没有设成常驻，下次到了该运行的时候（比如重新登录后），它还会照常启动。"
        }
    }

    private func humanSeconds(_ s: Int) -> String {
        if s % 86400 == 0 { return "\(s / 86400) 天" }
        if s % 3600 == 0 { return "\(s / 3600) 小时" }
        if s % 60 == 0 { return "\(s / 60) 分钟" }
        return "\(s) 秒"
    }

    private func calendarText(_ c: [String: Any]) -> String {
        let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        var t = ""
        if let d = c["Day"] as? Int { t += "每月 \(d) 号 " }
        if let w = c["Weekday"] as? Int, w >= 0, w < weekdays.count { t += "每\(weekdays[w]) " }
        if t.isEmpty { t = "每天 " }
        let h = c["Hour"] as? Int, m = c["Minute"] as? Int
        if let h { t += String(format: "%02d:%02d", h, m ?? 0) }
        else if let m { t += "每小时第 \(m) 分" }
        return t.trimmingCharacters(in: .whitespaces) + " 运行"
    }

    // MARK: - 它是做什么的

    var description: String {
        if let known = FriendlyNames.describe(item.label) { return known }
        return FriendlyNames.guess(label: item.label, program: program, appName: owningAppName)
    }
}
