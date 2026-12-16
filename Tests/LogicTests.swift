import Foundation

struct LogicTests {
    static func main() {
        // 固定在合成樣本的時間點，無需讀取實際使用資料。
        guard let sample = try? String(contentsOfFile: "valid/.config/gemini-quota-monitor/latest.txt", encoding: .utf8),
              let report = parseReport(sample) else { print("合成範例無法解析"); exit(1) }
        let gemini = report.quota(.gemini, .fiveHours)
        let passive = report.quota(.claudeGPT, .fiveHours)
        let now = report.checkedAt
        let menu = menuBarLabels(snapshot: report, at: now, hasIcon: true)
        let textMenu = menuBarLabels(snapshot: report, at: now, hasIcon: false)
        let staleMenu = menuBarLabels(snapshot: report, at: now.addingTimeInterval(1500), hasIcon: true)
        let onlyFiveHours = Snapshot(checkedAt: now, quotas: report.quotas.filter { $0.period == .fiveHours })
        let onlyWeekly = Snapshot(checkedAt: now, quotas: report.quotas.filter { $0.period == .weekly })
        let otherPool = Snapshot(checkedAt: now, quotas: report.quotas.filter { $0.pool == .claudeGPT })
        let unusedFiveHours = Quota(pool: .gemini, period: .fiveHours, used: 0, remaining: 100, reset: nil)
        let unused = Snapshot(checkedAt: now, quotas: [unusedFiveHours])
        let fiveHoursMenu = menuBarLabels(snapshot: onlyFiveHours, at: now, hasIcon: true)
        let weeklyMenu = menuBarLabels(snapshot: onlyWeekly, at: now, hasIcon: true)
        let emptyMenu = menuBarLabels(snapshot: otherPool, at: now, hasIcon: true)
        let unusedMenu = menuBarLabels(snapshot: unused, at: now, hasIcon: true)

        let minimalSample = """
        查詢時間：2000-01-01 08:00:00
        額度池       週期      已用%  剩餘%  重置時間
        Gemini 模型  每週額度  0%     100%   2000-01-08 08:00:00 CST
        """
        let minimalReport = parseReport(minimalSample)
        let headerOnlySample = """
        查詢時間：2000-01-01 08:00:00
        額度池       週期      已用%  剩餘%  重置時間
        """

        var state = ReportState()
        let syntheticHome = FileManager.default.currentDirectoryPath + "/valid"
        guard NSHomeDirectory() == syntheticHome else { print("測試目錄未隔離"); exit(1) }
        let valid = loadReport(home: syntheticHome)
        state.accept(valid, at: now)
        let loaded = state.snapshot?.quotas == report.quotas && state.issue == nil
        state.accept(loadReport(home: "old"), at: now)
        let older = state.issue == .older && state.snapshot == nil
        state.accept(loadReport(home: "bad"), at: now)
        let warning = menuBarLabels(snapshot: state.snapshot, at: now, hasIcon: true, issue: state.issue)
        let invalid = state.issue == .invalid && state.snapshot == nil
        state.accept(loadReport(home: "old"), at: now)
        let stillOlder = state.issue == .older && state.snapshot == nil
        state.accept(.success(onlyWeekly), at: now)
        let conflict = state.issue == .conflict && state.snapshot == nil
        state.accept(valid, at: now)
        let recovered = state.issue == nil && state.snapshot?.checkedAt == now
        let newer = loadReport(home: "newer")
        state.accept(newer, at: now)
        let future = state.issue == .future && state.snapshot == nil
        state.accept(newer, at: now.addingTimeInterval(60))
        let advanced = state.snapshot?.checkedAt == now.addingTimeInterval(60)
        state.accept(loadReport(home: "missing"), at: now.addingTimeInterval(61))
        let missing = state.issue == .unavailable && state.snapshot == nil

        func rejected(_ directory: String, _ issue: LoadIssue = .unavailable) -> Bool {
            if case .failure(let error) = loadReport(home: directory) { return error == issue }
            return false
        }

        let tests: [(String, Bool)] = [
            ("四個週期與單一空白的欄位", report.quotas.count == 4 && gemini?.used == 25 && gemini?.remaining == 75),
            ("支援精簡 3 行報表", minimalReport?.quotas.count == 1 && minimalReport?.quota(.gemini, .weekly)?.remaining == 100),
            ("拒絕僅含表頭的 2 行空白報表", parseReport(headerOnlySample) == nil),
            ("UTC與即時倒數", gemini?.countdown(at: report.checkedAt) == "05:00:00"),
            ("尚未觸發倒數", passive?.remaining == 100 && passive?.countdown(at: report.checkedAt) == Quota.notStarted),
            ("支援無秒重置時間", parseReport(sample.replacingOccurrences(of: "05:00:00 UTC", with: "05:00 UTC")) != nil),
            ("拒絕單一空白分欄", parseReport(sample.replacingOccurrences(of: "25%    75%", with: "25% 75%")) == nil),
            ("拒絕多餘診斷", parseReport(sample + "\n其他輸出") == nil),
            ("拒絕不一致百分比", parseReport(sample.replacingOccurrences(of: "75%", with: "93%")) == nil),
            ("拒絕重複額度週期",
             parseReport(sample.replacingOccurrences(of: "每週額度", with: "5 小時額度")) == nil),
            ("未滿 25 分鐘仍新鮮", !report.isStale(at: report.checkedAt.addingTimeInterval(1499))),
            ("滿 25 分鐘過期", report.isStale(at: report.checkedAt.addingTimeInterval(1500))),
            ("系統時區與測試條件一致", TimeZone.current.secondsFromGMT(for: now) ==
                (ProcessInfo.processInfo.environment["TZ"] == "UTC" ? 0 : -18000)),
            ("固定 UTC 秒數", now.timeIntervalSince1970 == 946684800),
            ("無時區查詢及 CST 固定東八區", minimalReport?.checkedAt == now && minimalReport?.quotas.first?.countdown(at: now) == "168:00:00"),
            ("拒絕未知時區", parseReport(sample.replacingOccurrences(of: "UTC", with: "XYZ")) == nil),
            ("拒絕錯誤日期", parseReport(sample.replacingOccurrences(of: "01-01", with: "02-31")) == nil),
            ("拒絕早於查詢的重置", parseReport(sample.replacingOccurrences(of: "05:00:00 UTC", with: "05:00:00 CST")) == nil),
            ("固定報表不受舊設定影響", loaded),
            ("拒絕舊檔且隱藏數值", older),
            ("壞檔不顯示舊值", invalid),
            ("警示與提示不含輸入內容", warning.title == " — ⚠︎" && warning.toolTip == "額度格式錯誤"),
            ("失敗後仍拒絕較舊報表", stillOlder),
            ("同秒衝突", conflict),
            ("相同資料可恢復", recovered),
            ("拒絕未來報表", future),
            ("接受更新時間", advanced),
            ("缺檔清除顯示", missing),
            ("拒絕過大檔案", rejected("huge")),
            ("拒絕無效 UTF-8", rejected("binary", .invalid)),
            ("拒絕符號連結", rejected("link")),
            ("拒絕具名管道", rejected("pipe")),
            ("拒絕目錄", rejected("folder")),
            ("選單列顯示兩種額度與 5 小時倒數", menu.title == " 5h 75% · 週 50%  05:00:00"),
            ("選單列提示顯示兩種額度與倒數",
             menu.toolTip == "Gemini 模型 · 5 小時剩餘 75%（倒數 05:00:00） · 每週剩餘 50%（倒數 168:00:00）"),
            ("選單列無圖示時顯示 Gemini", textMenu.title == "Gemini 5h 75% · 週 50%  05:00:00" && textMenu.toolTip == menu.toolTip),
            ("選單列資料滿 25 分鐘時標示過期",
             staleMenu.title == " 5h 75% · 週 50%  04:35:00 ⚠︎" && staleMenu.toolTip.hasSuffix(" · 資料過期")),
            ("選單列缺少每週額度時以破折號代替",
             fiveHoursMenu.title == " 5h 75% · 週 —  05:00:00" && fiveHoursMenu.toolTip.hasSuffix("每週剩餘 —")),
            ("選單列缺少 5 小時額度與倒數時以破折號代替",
             weeklyMenu.title == " 5h — · 週 50%  —" && weeklyMenu.toolTip.contains("5 小時剩餘 —")),
            ("選單列兩項皆無或無快照時顯示單一破折號",
             emptyMenu.title == " —" && emptyMenu.toolTip == "Gemini 模型 · 5 小時剩餘 — · 每週剩餘 —"
                 && menuBarLabels(snapshot: nil, at: now, hasIcon: true).title == " —"
                 && menuBarLabels(snapshot: nil, at: now, hasIcon: false).title == "Gemini —"),
            ("選單列保留尚未觸發倒數的狀態",
             unusedMenu.title == " 5h 100% · 週 —  尚未觸發倒數" && unusedMenu.toolTip.contains("100%（尚未觸發倒數）")),
        ]

        for (name, passed) in tests {
            print("\(passed ? "通過" : "失敗")　\(name)")
        }
        let passed = tests.filter { $0.1 }.count
        print("\(passed)/\(tests.count) 項測試通過")
        if passed != tests.count { exit(1) }
    }
}

LogicTests.main()
