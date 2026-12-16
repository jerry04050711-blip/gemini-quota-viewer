import Darwin
import Foundation

enum Pool: String, CaseIterable {
    case gemini = "Gemini 模型"
    case claudeGPT = "Claude 與 GPT 模型"
}

enum Period: String, CaseIterable {
    case fiveHours = "5 小時額度"
    case weekly = "每週額度"
}

struct Quota: Equatable {
    static let notStarted = "尚未觸發倒數"
    let pool: Pool
    let period: Period
    let used: Int
    let remaining: Int
    let reset: Date?

    func countdown(at now: Date) -> String {
        reset.map { clock($0.timeIntervalSince(now)) } ?? Self.notStarted
    }
}

struct Snapshot {
    let checkedAt: Date
    let quotas: [Quota]

    func quota(_ pool: Pool, _ period: Period) -> Quota? {
        quotas.first { $0.pool == pool && $0.period == period }
    }

    func isStale(at now: Date) -> Bool {
        now.timeIntervalSince(checkedAt) >= 25 * 60
    }
}

enum LoadIssue: String, Error {
    case pending = "正在讀取額度"
    case unavailable = "無法讀取額度檔"
    case invalid = "額度格式錯誤"
    case older = "已拒絕較舊報表"
    case conflict = "同時間資料衝突"
    case future = "報表時間超前"
}

// 只保留最後接受的數值，讀取出錯時不提供給任何顯示介面。
struct ReportState {
    private var latest: Snapshot?
    private(set) var issue: LoadIssue? = .pending
    var snapshot: Snapshot? { issue == nil ? latest : nil }

    mutating func accept(_ result: Result<Snapshot, LoadIssue>, at now: Date) {
        switch result {
        case .failure(let error):
            issue = error
        case .success(let candidate):
            if candidate.checkedAt > now {
                issue = .future
            } else if let latest, candidate.checkedAt < latest.checkedAt {
                issue = .older
            } else if let latest, candidate.checkedAt == latest.checkedAt, candidate.quotas != latest.quotas {
                issue = .conflict
            } else {
                latest = candidate
                issue = nil
            }
        }
    }
}

// 以已開啟的目錄為基準逐層讀取，拒絕連結、特殊檔及讀取中改變的檔案。
func loadReport(home: String) -> Result<Snapshot, LoadIssue> {
    let flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK
    let root = open(home, flags | O_DIRECTORY)
    guard root >= 0 else { return .failure(.unavailable) }
    defer { close(root) }
    let config = openat(root, ".config", flags | O_DIRECTORY)
    guard config >= 0 else { return .failure(.unavailable) }
    defer { close(config) }
    let folder = openat(config, "gemini-quota-monitor", flags | O_DIRECTORY)
    guard folder >= 0 else { return .failure(.unavailable) }
    defer { close(folder) }
    var info = stat()
    guard fstatat(folder, "latest.txt", &info, AT_SYMLINK_NOFOLLOW) == 0,
          (info.st_mode & S_IFMT) == S_IFREG else { return .failure(.unavailable) }
    let fd = openat(folder, "latest.txt", flags)
    guard fd >= 0 else { return .failure(.unavailable) }
    defer { close(fd) }
    var opened = stat()
    guard fstat(fd, &opened) == 0, opened.st_ino == info.st_ino, opened.st_dev == info.st_dev,
          (opened.st_mode & S_IFMT) == S_IFREG, opened.st_nlink == 1,
          opened.st_uid == geteuid(), (opened.st_mode & 0o022) == 0,
          (1...65536).contains(opened.st_size) else { return .failure(.unavailable) }
    let size = Int(opened.st_size)
    var bytes = [UInt8](repeating: 0, count: size + 1)
    guard read(fd, &bytes, size + 1) == size, fstat(fd, &info) == 0,
          info.st_size == opened.st_size, info.st_mtimespec.tv_sec == opened.st_mtimespec.tv_sec,
          info.st_mtimespec.tv_nsec == opened.st_mtimespec.tv_nsec else { return .failure(.unavailable) }
    guard let text = String(bytes: bytes.prefix(size), encoding: .utf8),
          let snapshot = parseReport(text) else { return .failure(.invalid) }
    return .success(snapshot)
}

func menuBarLabels(
    snapshot: Snapshot?,
    at now: Date,
    hasIcon: Bool,
    issue: LoadIssue? = nil
) -> (title: String, toolTip: String) {
    let fiveHours = snapshot?.quota(.gemini, .fiveHours)
    let weekly = snapshot?.quota(.gemini, .weekly)
    let stale = snapshot?.isStale(at: now) ?? false
    let prefix = hasIcon ? " " : "Gemini "
    if let issue {
        return (prefix + (issue == .pending ? "—" : "— ⚠︎"), issue.rawValue)
    }

    func details(_ quota: Quota?, period: String) -> String {
        guard let quota else { return "\(period)剩餘 —" }
        let countdown = quota.reset == nil ? Quota.notStarted : "倒數 \(quota.countdown(at: now))"
        return "\(period)剩餘 \(quota.remaining)%（\(countdown)）"
    }

    let toolTip = "Gemini 模型 · \(details(fiveHours, period: "5 小時")) · \(details(weekly, period: "每週"))"
        + (stale ? " · 資料過期" : "")
    guard fiveHours != nil || weekly != nil else { return (prefix + "—", toolTip) }

    let fiveHoursRemaining = fiveHours.map { "\($0.remaining)%" } ?? "—"
    let weeklyRemaining = weekly.map { "\($0.remaining)%" } ?? "—"
    let countdown = fiveHours?.countdown(at: now) ?? "—"
    let warning = stale ? " ⚠︎" : ""
    return ("\(prefix)5h \(fiveHoursRemaining) · 週 \(weeklyRemaining)  \(countdown)\(warning)", toolTip)
}

func reportFormatter(_ format: String = "yyyy-MM-dd HH:mm:ss", zone: TimeZone = .current) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = zone
    formatter.dateFormat = format
    return formatter
}

func parseReport(_ text: String) -> Snapshot? {
    let lines = text.split(whereSeparator: \.isNewline)
    let prefix = "查詢時間："
    guard (3...6).contains(lines.count), lines[0].hasPrefix(prefix),
          let checkedAt = parseTime(String(lines[0].dropFirst(prefix.count)), isCheck: true),
          columns(lines[1]) == ["額度池", "週期", "已用%", "剩餘%", "重置時間"] else { return nil }

    var quotas: [Quota] = []
    for line in lines.dropFirst(2) {
        let cells = columns(line)
        guard cells.count == 5, let pool = Pool(rawValue: cells[0]), let period = Period(rawValue: cells[1]),
              let used = percentage(cells[2]), let remaining = percentage(cells[3]), used + remaining == 100,
              !quotas.contains(where: { $0.pool == pool && $0.period == period }) else { return nil }
        let reset = parseTime(cells[4], isCheck: false)
        guard reset.map({ $0 >= checkedAt }) ?? (cells[4] == Quota.notStarted && used == 0) else { return nil }
        quotas.append(Quota(pool: pool, period: period, used: used, remaining: remaining, reset: reset))
    }
    return Snapshot(checkedAt: checkedAt, quotas: quotas)
}

private func columns(_ line: Substring) -> [String] {
    line.trimmingCharacters(in: .whitespaces)
        .replacingOccurrences(of: #"[ \t]{2,}"#, with: "\t", options: .regularExpression)
        .components(separatedBy: "\t")
}

private func percentage(_ text: String) -> Int? {
    guard let value = Int(text.dropLast()), (0...100).contains(value), text == "\(value)%" else { return nil }
    return value
}

private func parseTime(_ text: String, isCheck: Bool) -> Date? {
    let fields = text.split(separator: " ")
    guard fields.count == 3 || (isCheck && fields.count == 2) else { return nil }
    let suffix = fields.count == 3 ? String(fields[2]) : "CST"
    guard suffix == "UTC" || suffix == "CST" else { return nil }
    let zone = TimeZone(secondsFromGMT: suffix == "UTC" ? 0 : 8 * 3600)!
    let local = fields.prefix(2).joined(separator: " ")
    let format = !isCheck && fields[1].count == 5 ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd HH:mm:ss"
    let formatter = reportFormatter(format, zone: zone)
    guard let date = formatter.date(from: local), formatter.string(from: date) == local,
          text == local + (fields.count == 3 ? " " + suffix : "") else { return nil }
    return date
}

func clock(_ seconds: TimeInterval) -> String {
    let total = Int(max(0, seconds).rounded(.up))
    return String(format: "%02d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
}
