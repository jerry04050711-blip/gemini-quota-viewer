import SwiftUI
import AppKit
import QuartzCore

@main
@MainActor
final class Monitor: NSObject, NSApplicationDelegate, ObservableObject {
    @Published private(set) var now = Date()
    @Published private(set) var report = ReportState()
    @Published private(set) var isReading = false
    @Published private(set) var isCompact = false
    var snapshot: Snapshot? { report.snapshot }
    var reloadTitle: String { isReading ? "讀取中…" : "重新讀取檔案" }

    private var lastRead: TimeInterval = -.infinity
    private lazy var status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var compactItem: NSMenuItem?
    private var reloadItem: NSMenuItem?
    private var panel: NSPanel!
    private var hasPositionedPanel = false

    static func main() {
        let app = NSApplication.shared
        let monitor = Monitor()
        app.setActivationPolicy(.accessory)
        app.delegate = monitor
        withExtendedLifetime(monitor) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let initialWidth = isCompact ? Dashboard.compactWidth : Dashboard.expandedWidth
        let initialHeight: CGFloat = isCompact ? 56 : 390
        panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: initialWidth, height: initialHeight),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let hostingView = NSHostingView(rootView: Dashboard(model: self))
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: screen.maxX - panel.frame.width - 22, y: screen.maxY - 22))
            hasPositionedPanel = true
        }

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(withTitle: "顯示視窗", action: #selector(show), keyEquivalent: "")
        compactItem = menu.addItem(withTitle: isCompact ? "展開完整視窗" : "縮小為迷你框",
                                   action: #selector(toggleCompactFromMenu), keyEquivalent: "m")
        reloadItem = menu.addItem(withTitle: reloadTitle, action: #selector(reload), keyEquivalent: "r")
        menu.addItem(.separator())
        menu.addItem(withTitle: "完全退出", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { if $0.action != nil { $0.target = self } }
        status.menu = menu

        configureStatusBarIcon()

        tick()
        show()
        RunLoop.main.add(Timer(timeInterval: 1, target: self, selector: #selector(tick), userInfo: nil, repeats: true),
                         forMode: .common)
    }

    private func configureStatusBarIcon() {
        if let symbol = NSImage(systemSymbolName: "sparkle", accessibilityDescription: "Gemini Quota Monitor") {
            symbol.isTemplate = true
            status.button?.image = symbol
            status.button?.imagePosition = .imageLeading
        }
    }

    // 鎖定面板右上角錨點調整尺寸，展開與縮小維持空間一致性。
    fileprivate func resizePanel(to size: NSSize, animated: Bool) {
        guard let panel, size.width > 0, size.height > 0 else { return }
        let frame = panel.frame
        if abs(frame.width - size.width) < 0.5 && abs(frame.height - size.height) < 0.5 { return }
        let target = NSRect(
            x: frame.maxX - size.width,
            y: frame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        let shouldAnimate = animated && hasPositionedPanel && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if shouldAnimate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.26
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                context.allowsImplicitAnimation = true
                panel.animator().setFrame(target, display: true)
            }
        } else {
            panel.setFrame(target, display: true)
        }
    }

    func toggleCompact() {
        isCompact.toggle()
        compactItem?.title = isCompact ? "展開完整視窗" : "縮小為迷你框"
    }

    @objc private func toggleCompactFromMenu() {
        toggleCompact()
        show()
    }

    @objc func show() { panel.orderFrontRegardless() }
    func hide() { panel.orderOut(nil) }
    @objc private func quit() { NSApp.terminate(nil) }

    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    @objc private func tick() {
        now = Date()
        if !isReading && uptime - lastRead >= 30 {
            reload()
        } else if isReading && uptime - lastRead >= 5 {
            report.accept(.failure(.unavailable), at: now)
        }
        refreshLabels()
    }

    @objc func reload() {
        guard !isReading else { return }
        isReading = true
        lastRead = uptime
        refreshLabels()
        DispatchQueue.global(qos: .utility).async {
            let result = loadReport(home: NSHomeDirectory())
            DispatchQueue.main.async {
                self.now = Date()
                self.report.accept(result, at: self.now)
                self.isReading = false
                self.refreshLabels()
            }
        }
    }

    private func refreshLabels() {
        reloadItem?.title = reloadTitle
        reloadItem?.isEnabled = !isReading

        guard let button = status.button else { return }
        let labels = menuBarLabels(
            snapshot: snapshot,
            at: now,
            hasIcon: button.image != nil,
            issue: report.issue
        )
        button.attributedTitle = NSAttributedString(string: labels.title, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        ])
        button.toolTip = labels.toolTip
        button.setAccessibilityLabel(labels.toolTip)
    }

}

private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// 按下瞬間提供細微縮放回饋，並尊重系統「減少動態效果」設定。
private struct TactileButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.96
    var reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: configuration.isPressed)
    }
}

private struct SystemPalette {
    let dark: Bool
    let highContrast: Bool

    var canvas: Color { Color(nsColor: .windowBackgroundColor) }
    var surface: Color { Color(nsColor: .controlBackgroundColor) }
    var track: Color { .primary.opacity(0.12) }
    var border: Color { highContrast ? .primary : Color(nsColor: .separatorColor) }
    var subtleBorder: Color { border }
    var text: Color { .primary }
    var textMuted: Color { highContrast ? .primary : .secondary }
    var textSubtle: Color { .secondary }
    var controlFill: Color { track }
    var controlHover: Color { .primary.opacity(0.2) }
    var primary: Color { .blue }
    var primaryTint: Color { primary.opacity(0.12) }
    var onPrimary: Color { .white }
    var secondaryAccent: Color { .teal }
    var success: Color { .green }
    var warning: Color { .orange }
    var warningText: Color { dark ? .yellow : .primary }
    var warningBg: Color { warning.opacity(0.16) }
    var danger: Color { .red }
}

private struct Dashboard: View {
    @ObservedObject var model: Monitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveringToggle = false
    @State private var hoveringClose = false
    @State private var lastModeChange: Bool = false

    static let expandedWidth: CGFloat = 340
    static let compactWidth: CGFloat = 268
    private static let updateTime = reportFormatter("HH:mm")
    private static let resetTime = reportFormatter("M/d HH:mm")

    private var palette: SystemPalette {
        SystemPalette(dark: colorScheme == .dark, highContrast: contrast == .increased)
    }

    private var motionSpring: Animation? {
        reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 1.0)
    }

    var body: some View {
        let p = palette
        let corner: CGFloat = model.isCompact ? 17 : 20
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        Group {
            if model.isCompact {
                compactBody(p)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .topTrailing)))
            } else {
                expandedBody(p)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .topTrailing)))
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.14) : .spring(response: 0.34, dampingFraction: 1.0), value: model.isCompact)
        .frame(width: model.isCompact ? Self.compactWidth : Self.expandedWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            if reduceTransparency {
                shape.fill(p.canvas)
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(p.canvas.opacity(p.dark ? 0.92 : 0.94)) }
            }
        }
        .overlay {
            shape.strokeBorder(p.border, lineWidth: contrast == .increased ? 2 : 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onGeometryChange(for: CGSize.self) { CGSize(width: ceil($0.size.width), height: ceil($0.size.height)) } action: { size in
            let modeAnimated = lastModeChange
            lastModeChange = false
            DispatchQueue.main.async {
                model.resizePanel(to: size, animated: modeAnimated)
            }
        }
        .onChange(of: model.isCompact) { _, _ in
            lastModeChange = true
        }
    }

    private func expandedBody(_ p: SystemPalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            header(p)
            HStack(spacing: 0) {
                gauge(.fiveHours, size: 108, palette: p, isHero: true)
                gauge(.weekly, size: 82, palette: p, isHero: false)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Claude 與 GPT 模型池")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.text)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Period.allCases, id: \.self) { period in
                    compactQuota(period, palette: p)
                }
            }
            .padding(12)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(p.subtleBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            if let issue = model.report.issue {
                message(issue.rawValue, palette: p)
            }
            reloadButton(p)
        }
        .padding(16)
    }

    private func compactBody(_ p: SystemPalette) -> some View {
        let fiveHours = model.snapshot?.quota(.gemini, .fiveHours)
        let weekly = model.snapshot?.quota(.gemini, .weekly)
        let stale = model.snapshot?.isStale(at: model.now) ?? false
        let fiveRemaining = fiveHours?.remaining
        let fiveColor: Color = {
            guard let r = fiveRemaining else { return p.text }
            if r < 10 { return p.danger }
            if r < 20 { return p.warningText }
            return p.text
        }()
        let countdownText = fiveHours?.countdown(at: model.now) ?? "—"
        let speech = model.report.issue?.rawValue ?? ("Gemini 精簡額度，5 小時剩餘 \(fiveRemaining.map { "\($0)%" } ?? "未知")，每週剩餘 \(weekly.map { "\($0.remaining)%" } ?? "未知")，倒數 \(countdownText)"
            + (stale ? "，資料過期" : ""))

        return HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "sparkle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(p.primary)
                    .frame(width: 32, height: 32)
                    .background(p.primaryTint, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Circle()
                    .fill(model.snapshot == nil ? p.textSubtle : stale ? p.warning : p.success)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().stroke(p.canvas, lineWidth: 1.5))
                    .offset(x: 1, y: 1)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text("5h \(fiveRemaining.map { "\($0)%" } ?? "—")")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(fiveColor)
                    Text("·").foregroundStyle(p.textSubtle)
                    Text("週 \(weekly.map { "\($0.remaining)%" } ?? "—")")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(p.textMuted)
                    if stale {
                        Text("⚠︎").font(.system(size: 11)).foregroundStyle(p.warningText)
                    }
                }
                HStack(spacing: 4) {
                    Text(model.report.issue?.rawValue ?? countdownText)
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(p.textMuted)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(speech)

            Spacer(minLength: 4)
            windowControls(p)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func windowControls(_ p: SystemPalette) -> some View {
        HStack(spacing: 6) {
            Button(action: {
                lastModeChange = true
                model.toggleCompact()
            }) {
                Image(systemName: model.isCompact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hoveringToggle ? p.text : p.textMuted)
                    .frame(width: 26, height: 26)
                    .background(hoveringToggle ? p.controlHover : p.controlFill, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(TactileButtonStyle(pressedScale: 0.92, reduceMotion: reduceMotion))
            .onHover { hoveringToggle = $0 }
            .help(model.isCompact ? "展開完整視窗" : "縮小為迷你框")
            .accessibilityLabel(model.isCompact ? "展開完整視窗" : "縮小為迷你框")

            Button(action: model.hide) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hoveringClose ? p.text : p.textMuted)
                    .frame(width: 26, height: 26)
                    .background(hoveringClose ? p.controlHover : p.controlFill, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(TactileButtonStyle(pressedScale: 0.92, reduceMotion: reduceMotion))
            .onHover { hoveringClose = $0 }
            .help("隱藏到選單列")
            .accessibilityLabel("隱藏視窗到選單列")
        }
    }

    private func header(_ p: SystemPalette) -> some View {
        let snapshot = model.snapshot
        let minutes = snapshot.map { Int(max(0, model.now.timeIntervalSince($0.checkedAt)) / 60) } ?? 0
        let stale = snapshot?.isStale(at: model.now) ?? false
        let updated = snapshot.map { "更新於 \(Self.updateTime.string(from: $0.checkedAt)) · \(minutes) 分鐘前" } ?? "等待額度資料"
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkle")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(p.primary)
                .frame(width: 40, height: 40)
                .background(p.primaryTint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(p.primary.opacity(p.dark ? 0.30 : 0.22), lineWidth: 1)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Gemini 額度")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(p.text)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Circle().fill(snapshot == nil ? p.textSubtle : stale ? p.warning : p.success)
                        .frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0.height + 1 }
                    Text(updated).foregroundStyle(p.textMuted).monospacedDigit()
                    if stale { Text("資料過期").foregroundStyle(p.warningText) }
                }
                .font(.system(size: 10, weight: .medium))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(stale ? "\(updated)，資料過期" : updated)
            }
            Spacer(minLength: 4)
            windowControls(p)
        }
    }

    private func gauge(_ period: Period, size: CGFloat, palette p: SystemPalette, isHero: Bool) -> some View {
        let quota = model.snapshot?.quota(.gemini, period)
        let remaining = quota?.remaining ?? 0
        let reset = quota?.reset
        let lineWidth: CGFloat = period == .fiveHours ? 9 : 7
        return VStack(spacing: 4) {
            Text(period.rawValue)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isHero ? p.text : p.textMuted)
            ZStack {
                Circle().strokeBorder(p.track, lineWidth: lineWidth)
                Circle().trim(from: 0, to: Double(remaining) / 100)
                    .rotation(.degrees(-90))
                    .stroke(quotaColor(remaining, palette: p, isHero: isHero),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .padding(lineWidth / 2).opacity(remaining == 0 ? 0 : 1)
                    .animation(motionSpring, value: remaining)
                Text(quota.map { "\($0.remaining)%" } ?? "—")
                    .font(.system(size: period == .fiveHours ? 30 : 23, weight: .semibold).monospacedDigit())
                    .foregroundStyle(p.text)
            }
            .frame(width: size, height: size)
            .frame(height: 114)
            Text(quota?.countdown(at: model.now) ?? "—")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(p.text)
            Text(reset.map { "重置 \(Self.resetTime.string(from: $0))" } ?? "重置 —")
                .font(.caption2).monospacedDigit().foregroundStyle(p.textMuted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Gemini \(period.rawValue)，\(quota.map { "剩餘 \($0.remaining)%" } ?? "等待額度資料")\(quota.map { resetSpeech($0) } ?? "")")
    }

    private func resetSpeech(_ quota: Quota) -> String {
        guard let reset = quota.reset else { return "，尚未觸發倒數" }
        let seconds = reset.timeIntervalSince(model.now)
        guard seconds > 0 else { return "，已到重置時間" }
        let minutes = Int(ceil(seconds / 60))
        return minutes >= 60 ? "，\(minutes / 60) 小時 \(minutes % 60) 分後重置" : "，\(minutes) 分鐘內重置"
    }

    private func compactQuota(_ period: Period, palette p: SystemPalette) -> some View {
        let quota = model.snapshot?.quota(.claudeGPT, period)
        let remaining = quota?.remaining ?? 0
        let unused = remaining == 100 && quota?.reset == nil
        return HStack(spacing: 9) {
            Text(period == .fiveHours ? "5 小時" : "每週")
                .foregroundStyle(p.textMuted)
                .frame(width: 36, alignment: .leading)
            GeometryReader { geometry in
                Capsule().fill(p.track)
                    .overlay(alignment: .leading) {
                        Capsule().fill(unused ? p.border : quotaColor(remaining, palette: p, isHero: false))
                            .frame(width: geometry.size.width * Double(remaining) / 100)
                            .animation(motionSpring, value: remaining)
                    }
            }
            .frame(height: 4)
            Group {
                if unused {
                    Text("尚未使用").font(.caption2)
                        .foregroundStyle(p.textMuted)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(p.track, in: Capsule())
                } else {
                    Text(quota.map { "\($0.remaining)%" } ?? "—")
                        .monospacedDigit()
                        .foregroundStyle(p.text)
                }
            }
            .frame(width: 57, alignment: .trailing)
        }
        .font(.caption).frame(minHeight: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Claude 與 GPT \(period.rawValue)，\(unused ? "尚未使用，剩餘 100%" : quota.map { "剩餘 \($0.remaining)%" } ?? "等待額度資料")")
    }

    private func quotaColor(_ remaining: Int, palette p: SystemPalette, isHero: Bool) -> Color {
        if remaining < 10 { return p.danger }
        if remaining < 20 { return p.warning }
        return isHero ? p.primary : p.secondaryAccent
    }

    private func message(_ text: String, palette p: SystemPalette) -> some View {
        Label(text, systemImage: "info.circle")
            .font(.caption.weight(.medium)).lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .foregroundStyle(p.warningText)
            .background(p.warningBg, in: Capsule())
            .accessibilityLabel(text)
    }

    private func reloadButton(_ p: SystemPalette) -> some View {
        let title = model.reloadTitle
        return Button(action: model.reload) {
            HStack(spacing: 6) {
                if model.isReading && !reduceMotion {
                    ProgressView().controlSize(.small).tint(p.onPrimary).accessibilityHidden(true)
                }
                Text(title).font(.system(size: 13, weight: .semibold).monospacedDigit())
            }
            .frame(maxWidth: .infinity).frame(height: 36)
            .foregroundStyle(p.onPrimary)
            .background(p.primary, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.97, reduceMotion: reduceMotion))
        .disabled(model.isReading)
        .accessibilityLabel(title)
    }
}
