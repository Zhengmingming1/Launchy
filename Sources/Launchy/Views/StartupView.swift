import SwiftUI
import AppKit

/// 「开机自启动」顶部的分段筛选
enum StartupFilter: String, CaseIterable, Identifiable {
    case all, enabled, disabled, orphan, recent
    var id: Self { self }

    var title: String {
        switch self {
        case .all: return "全部"
        case .enabled: return "已开启"
        case .disabled: return "已停用"
        case .orphan: return "残留"
        case .recent: return "最近新增"
        }
    }

    /// 没有符合条件的项目时显示的话
    var emptyText: String {
        switch self {
        case .all: return "没有发现第三方的自启动项，电脑很干净。"
        case .enabled: return "所有自启动项都已经关掉了。"
        case .disabled: return "还没有关掉任何自启动项。"
        case .orphan: return "没有残留项，卸载得很干净。"
        case .recent: return "最近 7 天没有新冒出来的自启动项。"
        }
    }

    func matches(_ item: ServiceItem) -> Bool {
        switch self {
        case .all: return true
        case .enabled: return !item.isDisabled
        case .disabled: return item.isDisabled
        // 残留项关掉后仍然留在这里，方便确认已经处理过
        case .orphan: return item.programMissing
        // 最近 7 天新装的软件加进来的自启动项
        case .recent: return item.newSince != nil
        }
    }
}

/// 「开机自启动」：第三方程序装的后台服务
struct StartupView: View {
    @EnvironmentObject var store: ServicesStore
    @State private var search = ""
    @State private var query = ""
    @State private var selected: ServiceItem?
    @State private var filter: StartupFilter = .all
    /// 用户自己点过分段后，就不要再自动切到「最近新增」（避免正在看残留/全部时被抢走）
    @State private var userChoseFilter = false
    /// 上次亲手选的分段，下次打开这一页时恢复（只存用户点过的，不存自动切换）
    @AppStorage("startupFilter") private var storedFilter = StartupFilter.all.rawValue
    /// 这一页打开后只恢复一次，避免扫描结果变化时又把筛选改回去
    @State private var restoredFilter = false
    /// 自动回到上次的分段（不是「全部」）时，在分段下面用灰字说明，免得以为其他项不见了
    @State private var restoredNotice: StartupFilter?
    /// 等用户确认后再移到废纸篓的残留项
    @State private var pendingTrash: [ServiceItem] = []
    /// 清理时留下的、可以还原的备份
    @State private var restorable: [ServiceEditor.RestorableCleanup] = []
    @State private var showRestore = false
    @State private var restoreMessage: String?
    @State private var restoreMessageIsError = false

    private func matchesQuery(_ item: ServiceItem) -> Bool {
        query.isEmpty
            || item.friendlyName.localizedCaseInsensitiveContains(query)
            || item.label.localizedCaseInsensitiveContains(query)
    }

    private func items(_ scope: ServiceItem.Scope) -> [ServiceItem] {
        store.startupItems.filter { item in
            item.scope == scope && filter.matches(item) && matchesQuery(item)
        }
    }

    /// 每个筛选项后面显示的数量（跟随搜索词）
    private func count(_ f: StartupFilter) -> Int {
        store.startupItems.filter { f.matches($0) && matchesQuery($0) }.count
    }

    /// 还开着、但程序已经不存在的自启动项（横幅说的就是这些，关掉的不算）
    private var enabledOrphanItems: [ServiceItem] {
        store.startupItems.filter { $0.programMissing && !$0.isDisabled }
    }

    private var orphanCount: Int { enabledOrphanItems.count }

    /// 「残留」筛选下当前看得到的项（跟随搜索词，包含已经关掉的）
    private var visibleOrphanItems: [ServiceItem] {
        store.startupItems.filter { $0.programMissing && matchesQuery($0) }
    }

    /// 「最近新增」筛选下当前看得到的新增项（跟随搜索词）
    private var visibleNewItems: [ServiceItem] {
        store.startupItems.filter { $0.newSince != nil && matchesQuery($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 正在看「残留」时改用下面那条操作条，避免两个按钮各清一批、数量对不上
            if orphanCount > 0, filter != .orphan {
                HStack(alignment: .center, spacing: 10) {
                    Label("发现 \(orphanCount) 个残留项：它们指向的程序已经被删除（多半是软件卸载后没清理干净），开机时只会白白报错。可以关掉，也可以把这些配置移到废纸篓（会先备份，需要时能从废纸篓或备份里找回来）。",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    Button("只看残留项") { chooseFilter(.orphan) }
                        .controlSize(.small)
                    Button("移到废纸篓…") { pendingTrash = enabledOrphanItems }
                        .controlSize(.small)
                        .disabled(store.isWorking)
                        .accessibilityHint("会先备份，再把这 \(orphanCount) 个残留配置移到废纸篓，不会永久删除，也不会动其他自启动项")
                }
                .padding(10)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                .padding([.horizontal, .top], 12)
            }
            // 「残留」筛选：清理当前看得到的项（含已关掉的，并跟着搜索框走）
            if filter == .orphan, !visibleOrphanItems.isEmpty {
                let n = visibleOrphanItems.count
                HStack(alignment: .center, spacing: 10) {
                    Label("当前列表里有 \(n) 个残留配置（程序已经不在了，开着也只会报错）。可以把它们移到废纸篓（会先备份，需要时能从废纸篓或备份里找回来）。",
                          systemImage: "trash")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    Button("移到废纸篓…") { pendingTrash = visibleOrphanItems }
                        .controlSize(.small)
                        .disabled(store.isWorking)
                        .accessibilityHint("会先备份，再把当前看得到的 \(n) 个残留配置移到废纸篓，不会永久删除，也不会动其他自启动项")
                }
                .padding(10)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                .padding([.horizontal, .top], 12)
            }
            // 装一套软件常常同时加好几个自启动项：在「最近新增」里提供「全部知道了」，不用逐个点
            if filter == .recent, visibleNewItems.count >= 2 {
                let n = visibleNewItems.count
                HStack(alignment: .center, spacing: 10) {
                    Label("这 \(n) 个是最近 7 天新出现的自启动项。逐个看过、都认识的话，可以一次全部确认，蓝色提醒就会消失（不会关掉它们）。",
                          systemImage: "sparkles")
                        .font(.callout)
                        .foregroundStyle(.blue)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    Button("全部知道了") { acknowledgeAllVisible() }
                        .controlSize(.small)
                        .help("把这 \(n) 个都标为看过，不再显示蓝色提醒")
                        .accessibilityHint("把这 \(n) 个自启动项都标为看过，不会关掉它们")
                }
                .padding(10)
                .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .padding([.horizontal, .top], 12)
            }
            // 误清理后，列表里已经没有这一项，详情页进不去；在这里给出从备份还原的入口
            if !restorable.isEmpty {
                let n = restorable.count
                HStack(alignment: .center, spacing: 10) {
                    Label(n == 1
                          ? "有 1 份已清理的配置备份。如果是误操作，可以还原回去（不会自动开启）。"
                          : "有 \(n) 份已清理的配置备份。如果是误操作，可以还原回去（不会自动开启）。",
                          systemImage: "arrow.uturn.backward")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    Button("从备份还原…") { showRestore = true; restoreMessage = nil; restoreMessageIsError = false }
                        .controlSize(.small)
                        .disabled(store.isWorking)
                        .accessibilityHint(n == 1 ? "打开备份列表，还原这份配置" : "打开备份列表，还原这 \(n) 份配置中的某一份")
                }
                .padding(10)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .padding([.horizontal, .top], 12)
            }
            Picker("显示", selection: filterBinding) {
                // 「最近新增」只在有新项（或正选着它）时出现，平时不占位置
                ForEach(StartupFilter.allCases.filter { $0 != .recent || filter == .recent || count(.recent) > 0 }) { f in
                    Text("\(f.title) \(count(f))").tag(f)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.top, 10)
            .padding(.bottom, 2)
            .accessibilityLabel("按状态筛选")
            // 自动恢复了上次的「已停用 / 残留」等分段：说一句为什么只看到一部分，并给一个回到「全部」的按钮
            if let notice = restoredNotice, filter == notice {
                // 数量不跟着搜索词走，说的是这个分段本身有多少项
                let total = store.startupItems.count
                let here = store.startupItems.filter(notice.matches).count
                HStack(spacing: 8) {
                    Label("上次看的是「\(notice.title)」，所以这里只显示这 \(here) 项；「全部」里一共有 \(total) 个自启动项。",
                          systemImage: "clock.arrow.circlepath")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityElement(children: .combine)
                    Button("看「全部」") { chooseFilter(.all) }
                        .controlSize(.mini)
                        .accessibilityHint("显示全部自启动项")
                    Button {
                        Motion.animate { restoredNotice = nil }
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("不再显示这句说明")
                    .accessibilityLabel("关闭这句说明")
                }
                .padding(.top, 4)
                .padding(.bottom, 2)
                .transition(.opacity)
            }
            List {
                ForEach([ServiceItem.Scope.user, .allUsers, .daemon], id: \.self) { scope in
                    let list = items(scope)
                    if !list.isEmpty {
                        Section(scope.title) {
                            ForEach(list) { item in
                                ItemRow(icon: scope.needsAdmin ? "key" : "app.connected.to.app.below.fill",
                                        tint: .blue,
                                        title: item.friendlyName,
                                        subtitle: item.label,
                                        status: item.programMissing && !item.isDisabled && !item.pendingReboot
                                            ? "⚠️ 程序已删除" : item.statusText,
                                        statusColor: item.pendingReboot || (item.programMissing && !item.isDisabled)
                                            ? .orange : (item.isDisabled ? .gray : (item.isRunning ? .green : .secondary)),
                                        isOn: Binding(get: { !item.isDisabled },
                                                      set: { store.setEnabled(item, $0) }),
                                        toggleDisabled: store.isWorking,
                                        iconView: AnyView(ServiceIconView(item: item)),
                                        footnote: item.newSince.map {
                                            "新出现的自启动项（\(NewItemTracker.describe($0)) 发现），不认识可以点开看看是谁做的"
                                        },
                                        footnoteColor: .blue,
                                        footnoteButton: item.newSince == nil ? nil
                                            : (title: "知道了", action: { store.acknowledgeNew(item) }))
                                .contentShape(Rectangle())
                                .onTapGesture { selected = item }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { selected = item }
                                .accessibilityAction(named: "查看详情") { selected = item }
                                .optionalAccessibilityAction(if: item.newSince != nil, named: "知道了") {
                                    store.acknowledgeNew(item)
                                }
                                .optionalAccessibilityAction(if: item.programMissing && !store.isWorking, named: "移到废纸篓") {
                                    pendingTrash = [item]
                                }
                                .optionalAccessibilityHint(if: item.programMissing,
                                                           "可以把这份残留配置移到废纸篓，会先备份，不会永久删除，也不会动其他自启动项")
                                .accessibilityAction(named: "在访达中显示") {
                                    NSWorkspace.shared.activateFileViewerSelecting([item.plistURL])
                                }
                                .contextMenu {
                                    Button("查看详情") { selected = item }
                                    if item.newSince != nil {
                                        Button("不再标为新增") { store.acknowledgeNew(item) }
                                    }
                                    if item.programMissing {
                                        Button("移到废纸篓…", role: .destructive) { pendingTrash = [item] }
                                            .disabled(store.isWorking)
                                    }
                                    Button("在访达中显示") {
                                        NSWorkspace.shared.activateFileViewerSelecting([item.plistURL])
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .overlay {
                EmptyListOverlay(isLoading: store.isLoading,
                                 isEmpty: [ServiceItem.Scope.user, .allUsers, .daemon].allSatisfy { items($0).isEmpty },
                                 query: query,
                                 emptyText: (filter == .orphan && query.isEmpty && !restorable.isEmpty)
                                 ? "没有残留项了。如果是刚清理错了，可以用上面的「从备份还原…」。"
                                 : filter.emptyText,
                                 searchSubject: "自启动项",
                                 searchHint: searchElsewhereCount > 0
                                 ? "「\(filter.title)」里没有，但「全部」里有 \(searchElsewhereCount) 个。"
                                 : nil,
                                 alternativeTitle: searchElsewhereCount > 0 ? "在「全部」里查看" : nil,
                                 onAlternative: { chooseFilter(.all) },
                                 onClearSearch: clearSearch)
            }
            Text("提示：关掉不常用的自启动项可以让开机更快，随时都能再打开。")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        }
        .navigationTitle("开机自启动")
        .navigationSubtitle("登录后会自动在后台运行的第三方程序")
        .searchable(text: $search, prompt: "搜索程序…")
        .debounced(search, into: $query)
        .toolbar {
            if store.isWorking || store.isManualRefreshing { ProgressView().controlSize(.small) }
            Button { store.reload(); store.refreshStates(force: true) } label: { Label("刷新", systemImage: "arrow.clockwise") }
        }
        .sheet(item: $selected) { ServiceDetailView(item: $0) }
        .errorAlert($store.lastError)
        // 成功提示单独挂在一层上，免得和上面的报错框抢同一个 .alert
        .background(Color.clear.noticeAlert($store.lastNotice))
        .confirmTrashOrphans($pendingTrash, isWorking: store.isWorking) { store.cleanOrphans($0) }
        .sheet(isPresented: $showRestore) {
            RestoreCleanupSheet(backups: restorable, isWorking: store.isWorking,
                                message: restoreMessage, messageIsError: restoreMessageIsError,
                                onRestore: { item in
                store.restoreCleanupBackup(item) { result in
                    refreshRestorable()
                    switch result {
                    case .success(let text):
                        if restorable.isEmpty {
                            showRestore = false
                            store.lastNotice = text
                        } else {
                            restoreMessage = text
                            restoreMessageIsError = false
                        }
                    case .failure(let text):
                        restoreMessage = text
                        restoreMessageIsError = true
                    case .cancelled:
                        restoreMessage = "你取消了输入密码，没有还原。"
                        restoreMessageIsError = false
                    }
                }
            }, onDiscard: { item in
                discardBackup(item)
            })
        }
        .onAppear {
            restoreFilterIfNeeded()
            suggestRecentFilterIfNeeded()
            refreshRestorable()
        }
        // 第一次扫描还没完成就点进来时，等结果出来再决定要不要切到「最近新增」
        .onChange(of: store.isLoading) { loading in
            if !loading {
                restoreFilterIfNeeded()
                suggestRecentFilterIfNeeded()
                refreshRestorable()
            }
        }
        .onChange(of: store.isWorking) { working in
            if !working { refreshRestorable() }
        }
    }

    /// 分段控件：用户亲手切换时记一笔，之后不再自动改筛选
    private var filterBinding: Binding<StartupFilter> {
        Binding(get: { filter }, set: { chooseFilter($0) })
    }

    /// 当前筛选下搜不到、但「全部」里能搜到的数量（筛选是「全部」时为 0）
    private var searchElsewhereCount: Int {
        guard filter != .all, !query.isEmpty else { return 0 }
        return count(.all)
    }

    /// 清除搜索：输入框和防抖后的搜索词一起清空，列表马上恢复
    private func clearSearch() {
        search = ""
        query = ""
    }

    private func chooseFilter(_ newValue: StartupFilter) {
        filter = newValue
        restoredNotice = nil
        userChoseFilter = true
        restoredFilter = true
        storedFilter = newValue.rawValue
    }

    /// 回到上次亲手选的分段。扫描还没完成时先不动，等结果出来再决定；
    /// 那个分段现在一项都没有（例如残留都清理完了）就留在「全部」，不让人对着空列表。
    /// 有未确认的新增项时，随后的 suggestRecentFilterIfNeeded 仍会切到「最近新增」，安全提醒优先。
    private func restoreFilterIfNeeded() {
        guard !restoredFilter, !userChoseFilter, !store.isLoading else { return }
        restoredFilter = true
        guard let saved = StartupFilter(rawValue: storedFilter), saved != .all else { return }
        if store.startupItems.contains(where: saved.matches) {
            filter = saved
            restoredNotice = saved
        } else {
            storedFilter = StartupFilter.all.rawValue
        }
    }

    /// 「全部知道了」：确认当前看得到的新增项；都确认完了就回到「全部」，不留一个空列表
    private func acknowledgeAllVisible() {
        // 一下子有好几行变样、列表跟着挪位置；开了「减少动态效果」时直接换成结果
        Motion.animate {
            store.acknowledgeNew(visibleNewItems)
            if !store.startupItems.contains(where: { $0.newSince != nil }) {
                filter = .all
                if storedFilter == StartupFilter.recent.rawValue {
                    storedFilter = StartupFilter.all.rawValue
                }
            }
        }
    }

    /// 「不用了」：把一份用不上的清理备份移到废纸篓。都拿掉之后备份窗口和这一页的提示条会一起消失。
    private func discardBackup(_ item: ServiceEditor.RestorableCleanup) {
        guard !store.isWorking else { return }
        let failure = ServiceEditor.discardCleanupBackup(item)
        refreshRestorable()
        if let failure {
            restoreMessage = failure
            restoreMessageIsError = true
        } else if !restorable.isEmpty {
            restoreMessage = "已把「\(item.name)」的备份移到废纸篓。"
            restoreMessageIsError = false
        }
    }

    private func refreshRestorable() {
        restorable = ServiceEditor.restorableCleanupBackups(excluding: store.startupItems)
    }

    /// 有未确认的新增项时，点进这一页就直接看到它们（侧栏蓝点的配套动作）
    private func suggestRecentFilterIfNeeded() {
        guard !userChoseFilter, filter != .recent else { return }
        if store.startupItems.contains(where: { $0.newSince != nil }) {
            filter = .recent
            // 安全提醒把页面切到了「最近新增」，不再说「上次看的是……」
            restoredNotice = nil
        }
    }
}
