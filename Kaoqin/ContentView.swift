import SwiftUI
import UIKit

// MARK: - 数据存储

enum DayMark: String, Codable {
    case rest   // 休假（扣额度）
    case leave  // 请假（不扣额度）
    case holiday // 放假（不扣额度）

    var label: String {
        switch self {
        case .rest: return "休假"
        case .leave: return "请假"
        case .holiday: return "放假"
        }
    }
    var short: String {
        switch self {
        case .rest: return "休"
        case .leave: return "请"
        case .holiday: return "放"
        }
    }
    var color: Color {
        switch self {
        case .rest: return .green
        case .leave: return .red
        case .holiday: return .blue
        }
    }
    var icon: String {
        switch self {
        case .rest: return "leaf.fill"
        case .leave: return "person.crop.circle.badge.exclamationmark"
        case .holiday: return "party.popper.fill"
        }
    }
}

final class AttendanceStore: ObservableObject {
    @Published var marks: [String: DayMark] = [:] {
        didSet { save() }
    }
    @Published var paidLeave: [String: Int] = [:] {
        didSet { savePaid() }
    }
    @AppStorage("leaveQuota") var leaveQuota: Int = 4
    @AppStorage("cycleStartDay") var cycleStartDay: Int = 16

    private let key = "marks.v2"
    private let legacyKey = "restDays.v1"
    private let paidKey = "paidLeave.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let dict = try? JSONDecoder().decode([String: DayMark].self, from: data) {
            marks = dict
        } else if let data = UserDefaults.standard.data(forKey: legacyKey),
                  let arr = try? JSONDecoder().decode([String].self, from: data) {
            // 旧版休息标记迁移为休假
            marks = Dictionary(uniqueKeysWithValues: arr.map { ($0, DayMark.rest) })
        }
        if let data = UserDefaults.standard.data(forKey: paidKey),
           let dict = try? JSONDecoder().decode([String: Int].self, from: data) {
            paidLeave = dict
        }
    }

    private func savePaid() {
        if let data = try? JSONEncoder().encode(paidLeave) {
            UserDefaults.standard.set(data, forKey: paidKey)
        }
    }

    func paidDays(for cycle: Cycle) -> Int {
        paidLeave[Self.key(for: cycle.start)] ?? 0
    }

    func setPaidDays(_ days: Int, for cycle: Cycle) {
        paidLeave[Self.key(for: cycle.start)] = max(days, 0)
    }

    /// 本周期按日期先后，前 N 个休息日算带薪假
    func paidRestKeys(for cycle: Cycle) -> Set<String> {
        let n = paidDays(for: cycle)
        guard n > 0 else { return [] }
        let rests = cycle.days.filter { isRest($0) }
        return Set(rests.prefix(n).map { Self.key(for: $0) })
    }

    private func save() {
        if let data = try? JSONEncoder().encode(marks) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func setMark(_ mark: DayMark?, for date: Date) {
        let k = Self.key(for: date)
        if let mark {
            marks[k] = mark
        } else {
            marks.removeValue(forKey: k)
        }
    }

    func mark(for date: Date) -> DayMark? {
        marks[Self.key(for: date)]
    }

    /// 休假（扣额度）
    func isRest(_ date: Date) -> Bool {
        mark(for: date) == .rest
    }

    func count(_ mark: DayMark, in cycle: Cycle) -> Int {
        cycle.days.filter { self.mark(for: $0) == mark }.count
    }

    static func key(for date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

// MARK: - 周期计算

struct Cycle: Identifiable, Hashable {
    let start: Date
    let end: Date
    var id: Date { start }

    var days: [Date] {
        var result: [Date] = []
        var d = start
        let cal = Calendar.current
        while d <= end {
            result.append(d)
            guard let next = cal.date(byAdding: .day, value: 1, to: d) else { break }
            d = next
        }
        return result
    }

    var title: String {
        let cal = Calendar.current
        let s = cal.dateComponents([.month, .day], from: start)
        let e = cal.dateComponents([.month, .day], from: end)
        return "\(s.month ?? 0)月\(s.day ?? 0)日 — \(e.month ?? 0)月\(e.day ?? 0)日"
    }
}

enum CycleMath {
    static func cycle(containing date: Date, startDay: Int) -> Cycle {
        let cal = Calendar.current
        let day = cal.component(.day, from: date)
        var comps = cal.dateComponents([.year, .month], from: date)
        comps.day = startDay
        var start = cal.date(from: comps) ?? date
        if day < startDay {
            start = cal.date(byAdding: .month, value: -1, to: start) ?? start
        }
        let nextStart = cal.date(byAdding: .month, value: 1, to: start) ?? start
        let end = cal.date(byAdding: .day, value: -1, to: nextStart) ?? start
        return Cycle(start: cal.startOfDay(for: start), end: cal.startOfDay(for: end))
    }

    static func cycles(back count: Int, from date: Date, startDay: Int) -> [Cycle] {
        let cal = Calendar.current
        let current = cycle(containing: date, startDay: startDay)
        return (0..<count).compactMap { i in
            guard let s = cal.date(byAdding: .month, value: -i, to: current.start) else { return nil }
            return cycle(containing: s, startDay: startDay)
        }
    }
}



// MARK: - 通用按压反馈与液态玻璃

/// 全 App 统一按压反馈：按下缩放+变暗，松手弹性恢复
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.90
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.55 : 1)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

/// 自管按压状态：ScrollView 会延迟 Button 的 isPressed，快速点按时动画还没出来就松手了。
/// 用 minimumDistance 0 的 simultaneousGesture 在手指落下瞬间就触发，明显可见。
struct PressFeedback<S: Shape>: ViewModifier {
    let shape: S
    var scale: CGFloat = 0.90
    @State private var pressed = false
    func body(content: Content) -> some View {
        content
            .background(shape.fill(Color.primary.opacity(pressed ? 0.16 : 0)))
            .scaleEffect(pressed ? scale : 1)
            .opacity(pressed ? 0.72 : 1)
            .brightness(pressed ? -0.06 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.55), value: pressed)
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !pressed { pressed = true }
                    }
                    .onEnded { _ in pressed = false }
            )
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
    static func pressable(scale: CGFloat) -> PressableButtonStyle { PressableButtonStyle(scale: scale) }
}

/// 液态玻璃：iOS 26 用系统 glassEffect，低版本毛玻璃+边缘高光兜底
struct LiquidGlass<S: Shape>: ViewModifier {
    let shape: S
    var interactive: Bool = false
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if interactive {
                content.glassEffect(.clear.interactive(), in: shape)
            } else {
                content.glassEffect(.clear, in: shape)
            }
        } else {
            content
                .background(Color.white.opacity(0.12), in: shape)
                .overlay(
                    shape.stroke(
                        LinearGradient(
                            colors: [Color.white.opacity(0.95), Color.white.opacity(0.25), Color.white.opacity(0.6)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                )
                .overlay(
                    shape.fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.16), Color.white.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                    .allowsHitTesting(false)
                )
        }
    }
}

extension View {
    func liquidGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(LiquidGlass(shape: shape, interactive: interactive))
    }

    /// 明显按压反馈（自管 pressed，落指即触发）
    func pressFeedback<S: Shape>(in shape: S, scale: CGFloat = 0.90) -> some View {
        modifier(PressFeedback(shape: shape, scale: scale))
    }

    /// 玻璃边缘高光+顶部反光+底部折射 tint，叠在玻璃体上增强质感
    func glassRim<S: Shape>(in shape: S) -> some View {
        self
            .overlay(
                shape.stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.95), Color.white.opacity(0.18), Color.white.opacity(0.55), Color.white.opacity(0.85)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
                .allowsHitTesting(false)
            )
            .overlay(
                shape.fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.20), Color.white.opacity(0.02), Color.clear, Color.blue.opacity(0.04)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .allowsHitTesting(false)
            )
    }
}

// MARK: - 日期选择弹窗

final class MarkPopup: ObservableObject {
    @Published var date: Date?
    @Published var anchor: CGRect = .zero
    @Published var cycle: Cycle?
    func show(date: Date, anchor: CGRect, cycle: Cycle) {
        self.date = date; self.anchor = anchor; self.cycle = cycle
    }
    func hide() { date = nil; cycle = nil }
}

struct MarkPopupOverlay: View {
    @ObservedObject var store: AttendanceStore
    @ObservedObject var popup: MarkPopup

    /// 弹窗位置：默认右下方，右边不够改左下方，底部不够改上方
    static func popupPosition(anchor: CGRect, width w: CGFloat, height h: CGFloat, in size: CGSize) -> CGPoint {
        var x = anchor.minX
        if x + w > size.width - 12 { x = anchor.maxX - w }
        x = max(12, min(x, size.width - w - 12))
        var y = anchor.maxY + 6
        if y + h > size.height - 12 { y = anchor.minY - h - 6 }
        y = max(12, y)
        return CGPoint(x: x, y: y)
    }

    var body: some View {
        GeometryReader { geo in
            if let date = popup.date, let cycle = popup.cycle {
                let origin = geo.frame(in: .global).origin
                let anchor = popup.anchor.offsetBy(dx: -origin.x, dy: -origin.y)
                let mark = store.mark(for: date)
                let restCount = store.count(.rest, in: cycle)
                let total = store.leaveQuota + store.paidDays(for: cycle)
                // 额度用完且本日不是休假时，休假灰掉点不了
                let restDisabled = mark != .rest && restCount >= total
                let rows = mark == nil ? 3 : 4
                let w: CGFloat = 124
                let h: CGFloat = CGFloat(rows) * 40 + (mark == nil ? 12 : 21)
                // 默认右下方，右边不够改左下方，底部不够改上方
                let pos = Self.popupPosition(anchor: anchor, width: w, height: h, in: geo.size)
                let x = pos.x
                let y = pos.y

                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { popup.hide() } }
                    VStack(spacing: 0) {
                        ForEach([DayMark.rest, .leave, .holiday], id: \.self) { m in
                            let disabled = m == .rest && restDisabled
                            Button {
                                withAnimation(.spring(response: 0.38, dampingFraction: 0.62)) {
                                    store.setMark(m, for: date)
                                    popup.hide()
                                }
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: mark == m ? "checkmark.circle.fill" : m.icon)
                                        .font(.system(size: 16))
                                        .foregroundStyle(disabled ? Color.gray.opacity(0.5) : m.color)
                                        .frame(width: 20)
                                    Text(m.label)
                                        .font(.system(size: 16))
                                        .foregroundStyle(disabled ? Color.gray.opacity(0.5) : Color.primary)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 13)
                                .frame(width: w, height: 40)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                .pressFeedback(in: RoundedRectangle(cornerRadius: 14, style: .continuous), scale: 0.90)
                            .disabled(disabled)
                        }
                        if mark != nil {
                            Divider().padding(.horizontal, 12).padding(.vertical, 4)
                            Button {
                                withAnimation(.spring(response: 0.38, dampingFraction: 0.62)) {
                                    store.setMark(nil, for: date)
                                    popup.hide()
                                }
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: "xmark.circle")
                                        .font(.system(size: 16))
                                        .foregroundStyle(.red)
                                        .frame(width: 20)
                                    Text("取消标记")
                                        .font(.system(size: 16))
                                        .foregroundStyle(.red)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 13)
                                .frame(width: w, height: 40)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                .pressFeedback(in: RoundedRectangle(cornerRadius: 14, style: .continuous), scale: 0.90)
                        }
                    }
                    .padding(.vertical, 6)
                    .frame(width: w)
                    .liquidGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
                    .glassRim(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: Color.black.opacity(0.18), radius: 18, y: 7)
                    .offset(x: x, y: y)
                    .transition(.scale(scale: 0.85, anchor: .topLeading).combined(with: .opacity))
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(popup.date != nil)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: popup.date)
    }
}

// MARK: - 主界面

enum AppTab: String, CaseIterable {
    case calendar = "日历"
    case history = "历史"
    case settings = "设置"

    var icon: String {
        switch self {
        case .calendar: return "calendar"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "gearshape"
        }
    }
}

struct ContentView: View {
    @StateObject private var store = AttendanceStore()
    @StateObject private var popup = MarkPopup()
    @State private var tab: AppTab = .calendar
    @State private var dockDragX: CGFloat? = nil
    @State private var dockPressed = false

    var body: some View {
        ZStack(alignment: .bottom) {
            background
            Group {
                switch tab {
                case .calendar:
                    HomeView(store: store)
                case .history:
                    HistoryView(store: store)
                case .settings:
                    SettingsView(store: store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            tabBar
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
            MarkPopupOverlay(store: store, popup: popup)
        }
        .environmentObject(popup)
    }

    private var background: some View {
        LinearGradient(
            colors: [
                Color(red: 0.96, green: 0.98, blue: 0.97),
                Color(red: 0.93, green: 0.96, blue: 0.99),
                Color(red: 0.95, green: 0.99, blue: 0.96)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }

    /// Dock 滑动：手指位置换算成最近的标签序号
    private func dockIndex(forX x: CGFloat, width: CGFloat) -> Int {
        let itemW = (width - 12) / 3
        let idx = Int(((x - 6) / itemW).rounded(.down))
        return min(max(idx, 0), AppTab.allCases.count - 1)
    }

    /// Dock 胶囊位置：滑动时跟随手指，松手吸附到选中标签
    private func dockPillX(width: CGFloat) -> CGFloat {
        let itemW = (width - 12) / 3
        if let dragX = dockDragX {
            return min(max(dragX - itemW / 2, 6), width - 6 - itemW)
        }
        let idx = AppTab.allCases.firstIndex(of: tab) ?? 0
        return 6 + CGFloat(idx) * itemW
    }

    private func dockActiveIndex(width: CGFloat) -> Int {
        if let dragX = dockDragX {
            return dockIndex(forX: dragX, width: width)
        }
        return AppTab.allCases.firstIndex(of: tab) ?? 0
    }

    private var tabBar: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let itemW = (width - 12) / 3
            let active = dockActiveIndex(width: width)
            ZStack(alignment: .leading) {
                // Dock 本体：液态玻璃胶囊（独立底层，选中胶囊浮在其上折射）
                Color.clear
                    .frame(width: width, height: 64)
                    .liquidGlass(in: Capsule())
                    .glassRim(in: Capsule())
                    .shadow(color: Color.black.opacity(0.14), radius: 20, y: 7)
                // 选中胶囊：比 Dock 略高放大凸出，玻璃质感+边缘高光，滑动时跟手放大
                Color.blue.opacity(dockPressed ? 0.16 : 0.04)
                    .frame(width: itemW + 4, height: 72)
                    .liquidGlass(in: Capsule(), interactive: true)
                    .glassRim(in: Capsule())
                    .shadow(color: Color.black.opacity(0.18), radius: dockPressed ? 16 : 10, y: dockPressed ? 6 : 3)
                    .scaleEffect(dockPressed ? 1.07 : 1)
                    .offset(x: dockPillX(width: width) - 2)
                    .animation(.spring(response: 0.28, dampingFraction: 0.62), value: dockPressed)
                    .animation(dockDragX == nil ? .spring(response: 0.35, dampingFraction: 0.78) : nil, value: dockPillX(width: width))
                HStack(spacing: 0) {
                    ForEach(Array(AppTab.allCases.enumerated()), id: \.element) { index, t in
                        VStack(spacing: 3) {
                            Image(systemName: t.icon)
                                .font(.system(size: 20, weight: active == index ? .semibold : .regular))
                            Text(t.rawValue)
                                .font(.system(size: 11, weight: active == index ? .semibold : .regular))
                        }
                        .foregroundStyle(active == index ? Color.blue : Color.secondary)
                        .frame(width: itemW, height: 52)
                        .scaleEffect(dockPressed && active == index ? 1.18 : 1)
                        .opacity(dockPressed && active != index ? 0.5 : 1)
                        .animation(.spring(response: 0.24, dampingFraction: 0.58), value: dockPressed)
                        .animation(.spring(response: 0.24, dampingFraction: 0.58), value: active)
                    }
                }
                .padding(.horizontal, 6)
            }
            .frame(width: width, height: 64)
            .scaleEffect(dockPressed ? 0.97 : 1)
            .animation(.spring(response: 0.24, dampingFraction: 0.6), value: dockPressed)
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        dockPressed = true
                        dockDragX = value.location.x
                    }
                    .onEnded { value in
                        let idx = dockIndex(forX: value.location.x, width: width)
                        let target = AppTab.allCases[idx]
                        if target != tab {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.78)) {
                            tab = target
                            dockDragX = nil
                            dockPressed = false
                        }
                    }
            )
        }
        .frame(height: 64)
    }

}

// MARK: - 主页

struct HomeView: View {
    @ObservedObject var store: AttendanceStore

    private var cycle: Cycle {
        CycleMath.cycle(containing: Date(), startDay: store.cycleStartDay)
    }

    private var restCount: Int {
        cycle.days.filter { store.isRest($0) }.count
    }

    private var elapsedDays: Int {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return cycle.days.filter { $0 <= today }.count
    }

    private var attendedCount: Int {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return cycle.days.filter { $0 <= today && store.mark(for: $0) == nil }.count
    }
    private var leaveCount: Int { store.count(.leave, in: cycle) }
    private var holidayCount: Int { store.count(.holiday, in: cycle) }

    private var paidCount: Int { store.paidDays(for: cycle) }
    private var totalQuota: Int { store.leaveQuota + paidCount }
    /// 负数 = 多休
    private var remaining: Int { totalQuota - restCount }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 9) {
                header
                leaveCard
                CalendarCard(store: store, cycle: cycle)
                HStack(spacing: 14) {
                    statCard(icon: "person.fill", tint: .green, value: attendedCount, label: "出勤", sub: "已出勤")
                    statCard(icon: "leaf.fill", tint: .green, value: restCount, label: "休假", sub: "扣假期额度")
                }
                HStack(spacing: 14) {
                    statCard(icon: "person.crop.circle.badge.exclamationmark", tint: .red, value: leaveCount, label: "请假", sub: "不扣额度")
                    statCard(icon: "party.popper.fill", tint: .blue, value: holidayCount, label: "放假", sub: "不扣额度")
                }
                Color.clear.frame(height: 78)
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("考勤")
                .font(.system(size: 28, weight: .bold))
            Text("\(cycle.title) · 本周期")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
    }

    private var leaveCard: some View {
        let overRested = remaining < 0
        let quota = max(totalQuota, 1)
        let fraction = min(Double(restCount) / Double(quota), 1)
        return HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("本周期假期")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(overRested ? "多休" : "还剩")
                        .font(.system(size: 22, weight: .semibold))
                    Text("\(abs(remaining))")
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())
                    Text("天假")
                        .font(.system(size: 22, weight: .semibold))
                }
                .foregroundStyle(.white)
                Text(paidCount > 0
                     ? "额度 \(store.leaveQuota) 天 + 带薪假 \(paidCount) 天 · 已休 \(restCount) 天"
                     : "本周期共 \(store.leaveQuota) 天 · 已休 \(restCount) 天")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.85))
                    .contentTransition(.numericText())
            }
            Spacer()
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.30), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.6, dampingFraction: 0.85), value: fraction)
                VStack(spacing: 1) {
                    Text("\(Int((fraction * 100).rounded()))%")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())
                    Text("已休 \(restCount)/\(totalQuota) 天")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .foregroundStyle(.white)
            }
            .frame(width: 84, height: 84)
        }
        .padding(14)
        .background {
            ZStack {
                LinearGradient(
                    colors: overRested
                        ? [Color(red: 0.98, green: 0.45, blue: 0.25), Color(red: 0.92, green: 0.28, blue: 0.30)]
                        : [Color(red: 0.20, green: 0.85, blue: 0.45), Color(red: 0.10, green: 0.72, blue: 0.55)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Circle()
                    .fill(Color.white.opacity(0.16))
                    .frame(width: 170, height: 170)
                    .offset(x: 150, y: -70)
                Circle()
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 110, height: 110)
                    .offset(x: 190, y: 60)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: (overRested ? Color.red : Color.green).opacity(0.35), radius: 18, y: 8)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: remaining)
    }

    private func statCard(icon: String, tint: Color, value: Int, label: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 29, height: 29)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(label)
                    .font(.system(size: 15, weight: .medium))
                Text("\(value)")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                Text("天")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
            Text(sub)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .glassRim(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: Color.black.opacity(0.05), radius: 12, y: 4)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: value)
    }
}

// MARK: - 日历卡片

struct CalendarCard: View {
    @ObservedObject var store: AttendanceStore
    let cycle: Cycle
    @State private var showPaidEditor = false

    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    private var leadingBlanks: Int {
        // Calendar weekday: 1=周日 ... 7=周六，转换成周一为首列
        let wd = Calendar.current.component(.weekday, from: cycle.start)
        return (wd + 5) % 7
    }

    private var monthTitle: String {
        let cal = Calendar.current
        let s = cal.dateComponents([.year, .month], from: cycle.start)
        let e = cal.dateComponents([.year, .month], from: cycle.end)
        if s.year == e.year && s.month == e.month {
            return "\(s.year ?? 0)年\(s.month ?? 0)月"
        }
        return "\(s.year ?? 0)年\(s.month ?? 0)月 — \(e.year ?? 0)年\(e.month ?? 0)月"
    }

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Text(monthTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer()
                Text("共 \(cycle.days.count) 天")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Button {
                    showPaidEditor = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "yensign.circle.fill")
                            .font(.system(size: 12))
                        Text("本月带薪假")
                            .font(.system(size: 12, weight: .medium))
                        Text("\(store.paidDays(for: cycle)) 天")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .contentTransition(.numericText())
                    }
                    .foregroundStyle(Color(red: 0.72, green: 0.48, blue: 0.05))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.16), in: Capsule())
                    .overlay(Capsule().stroke(Color.orange.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .pressFeedback(in: RoundedRectangle(cornerRadius: 14, style: .continuous), scale: 0.90)
            }
            .sheet(isPresented: $showPaidEditor) {
                PaidLeaveEditor(store: store, cycle: cycle)
                    .presentationDetents([.height(280)])
                    .presentationDragIndicator(.visible)
            }
            HStack(spacing: 4) {
                ForEach(weekdays, id: \.self) { w in
                    Text(w)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(0..<leadingBlanks, id: \.self) { _ in
                    Color.clear.frame(height: 40)
                }
                ForEach(cycle.days, id: \.self) { day in
                    DayCell(store: store, date: day, cycle: cycle, isPaid: store.paidRestKeys(for: cycle).contains(AttendanceStore.key(for: day)))
                }
            }
            HStack(spacing: 16) {
                legend(color: .green, text: "休假")
                legend(color: .red, text: "请假")
                legend(color: .blue, text: "放假")
                legend(color: .orange, text: "带薪假")
            }
            .padding(.top, 0)
        }
        .padding(12)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .glassRim(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: Color.black.opacity(0.05), radius: 14, y: 5)
    }

    private func legend(color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}

struct DayCell: View {
    @ObservedObject var store: AttendanceStore
    @EnvironmentObject var popup: MarkPopup
    let date: Date
    let cycle: Cycle
    var isPaid: Bool = false
    @State private var frame: CGRect = .zero

    private var mark: DayMark? { store.mark(for: date) }
    private var isToday: Bool { Calendar.current.isDateInToday(date) }
    private var dayNumber: Int { Calendar.current.component(.day, from: date) }
    private var isMonthStart: Bool { dayNumber == 1 }

    private var circleColor: Color {
        if mark == .rest && isPaid { return .orange }
        if let mark { return mark.color }
        return .blue // 今天
    }
    private var filled: Bool { mark != nil || isToday }

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                popup.show(date: date, anchor: frame, cycle: cycle)
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            ZStack {
                Circle()
                    .fill(circleColor)
                    .opacity(filled ? 1 : 0)
                    .scaleEffect(filled ? 1 : 0.4)
                VStack(spacing: 0) {
                    if isMonthStart {
                        Text("\(Calendar.current.component(.month, from: date))月")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(filled ? .white.opacity(0.9) : .blue)
                    }
                    Text("\(dayNumber)")
                        .font(.system(size: 16, weight: isToday ? .bold : .regular, design: .rounded))
                        .foregroundStyle(filled ? .white : .primary)
                    if mark == .rest && isPaid {
                        Text("薪")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white.opacity(0.95))
                    } else if let mark {
                        Text(mark.short)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.95))
                    } else if isToday {
                        Text("今天")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.95))
                    }
                }
            }
            .frame(width: 40, height: 40)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .pressFeedback(in: Circle(), scale: 0.86)
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { frame = geo.frame(in: .global) }
                .onChange(of: geo.frame(in: .global)) { _, f in frame = f }
        })
        .animation(.spring(response: 0.38, dampingFraction: 0.62), value: mark)
        .animation(.spring(response: 0.38, dampingFraction: 0.62), value: isPaid)
    }
}

// MARK: - 历史页

struct HistoryView: View {
    @ObservedObject var store: AttendanceStore
    @State private var appeared = false
    @State private var selected: Cycle?

    private var cycles: [Cycle] {
        CycleMath.cycles(back: 12, from: Date(), startDay: store.cycleStartDay)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("历史")
                        .font(.system(size: 36, weight: .bold))
                    Text("每个周期的出勤与休息")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 4)

                ForEach(Array(cycles.enumerated()), id: \.element.id) { index, cycle in
                    Button {
                        selected = cycle
                    } label: {
                        historyCard(cycle: cycle, isCurrent: index == 0)
                    }
                    .buttonStyle(.plain)
                    .pressFeedback(in: RoundedRectangle(cornerRadius: 24, style: .continuous), scale: 0.96)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 24)
                    .animation(.spring(response: 0.55, dampingFraction: 0.85).delay(Double(index) * 0.06), value: appeared)
                }
                Color.clear.frame(height: 76)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
        }
        .onAppear { appeared = true }
        .sheet(item: $selected) { cycle in
            CycleDetailView(store: store, cycle: cycle)
        }
    }

    private func dotColor(day: Date, cycle: Cycle) -> Color {
        if store.paidRestKeys(for: cycle).contains(AttendanceStore.key(for: day)) { return .orange }
        return store.mark(for: day)?.color ?? Color.gray.opacity(0.25)
    }

    private func historyCard(cycle: Cycle, isCurrent: Bool) -> some View {
        let rest = store.count(.rest, in: cycle)
        let leave = store.count(.leave, in: cycle)
        let holiday = store.count(.holiday, in: cycle)
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let attended = cycle.days.filter { $0 <= today && store.mark(for: $0) == nil }.count
        let remain = store.leaveQuota + store.paidDays(for: cycle) - rest
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(cycle.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if isCurrent {
                    Text("当前周期")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.green, in: Capsule())
                } else {
                    Text("已完成")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.gray.opacity(0.12), in: Capsule())
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 16) {
                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 8, height: 8)
                    Text("出勤")
                        .foregroundStyle(.secondary)
                    Text("\(attended) 天")
                        .fontWeight(.semibold)
                }
                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 8, height: 8)
                    Text("休假")
                        .foregroundStyle(.secondary)
                    Text("\(rest) 天")
                        .fontWeight(.semibold)
                }
                HStack(spacing: 5) {
                    Circle().fill(Color.red).frame(width: 8, height: 8)
                    Text("请假")
                        .foregroundStyle(.secondary)
                    Text("\(leave) 天")
                        .fontWeight(.semibold)
                }
                HStack(spacing: 5) {
                    Circle().fill(Color.blue).frame(width: 8, height: 8)
                    Text("放假")
                        .foregroundStyle(.secondary)
                    Text("\(holiday) 天")
                        .fontWeight(.semibold)
                }
                Spacer()
                Text(remain < 0 ? "多休 \(-remain) 天" : "还剩 \(remain) 天假")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(remain < 0 ? .red : .green)
            }
            .font(.system(size: 15))
            HStack(spacing: 4) {
                ForEach(cycle.days, id: \.self) { day in
                    Circle()
                        .fill(dotColor(day: day, cycle: cycle))
                        .frame(width: store.mark(for: day) != nil ? 9 : 6, height: store.mark(for: day) != nil ? 9 : 6)
                }
                Spacer()
                Text("休息分布")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .background {
            if isCurrent {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.green.opacity(0.12))
            } else {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.white.opacity(0.18))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(isCurrent ? Color.green.opacity(0.55) : Color.white.opacity(0.7), lineWidth: isCurrent ? 1.5 : 1)
        )
        .shadow(color: Color.black.opacity(0.05), radius: 12, y: 4)
    }
}

struct CycleDetailView: View {
    @ObservedObject var store: AttendanceStore
    let cycle: Cycle
    @Environment(\.dismiss) private var dismiss
    @StateObject private var popup = MarkPopup()

    private var restCount: Int {
        cycle.days.filter { store.isRest($0) }.count
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(cycle.title)
                            .font(.system(size: 26, weight: .bold))
                        Text("休假 \(restCount) 天 · 请假 \(store.count(.leave, in: cycle)) 天 · 放假 \(store.count(.holiday, in: cycle)) 天 · 点日期可修改")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 32, height: 32)
                            .background(Color.gray.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(.plain)
                .pressFeedback(in: RoundedRectangle(cornerRadius: 14, style: .continuous), scale: 0.90)
                }
                CalendarCard(store: store, cycle: cycle)
            }
            .padding(20)
        }
        .background(
            LinearGradient(
                colors: [Color(red: 0.96, green: 0.98, blue: 0.97), Color(red: 0.94, green: 0.97, blue: 0.99)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        )
        .overlay(MarkPopupOverlay(store: store, popup: popup))
        .environmentObject(popup)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 设置页

struct SettingsView: View {
    @ObservedObject var store: AttendanceStore

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("设置")
                        .font(.system(size: 36, weight: .bold))
                    Text("假期额度和周期")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 0) {
                    settingRow(
                        icon: "leaf.fill",
                        tint: .green,
                        title: "每月假期额度",
                        subtitle: "每个周期可以休的天数",
                        value: "\(store.leaveQuota) 天",
                        binding: $store.leaveQuota,
                        range: 0...15
                    )
                    Divider().padding(.leading, 62)
                    settingRow(
                        icon: "calendar.badge.clock",
                        tint: .blue,
                        title: "周期起始日",
                        subtitle: "每月几号开始算新周期",
                        value: "\(store.cycleStartDay) 号",
                        binding: $store.cycleStartDay,
                        range: 1...28
                    )
                }
                .liquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .glassRim(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: Color.black.opacity(0.05), radius: 12, y: 4)

                Text("当前周期：\(CycleMath.cycle(containing: Date(), startDay: store.cycleStartDay).title)")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)

                Color.clear.frame(height: 76)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
        }
    }

    private func settingRow(icon: String, tint: Color, title: String, subtitle: String, value: String, binding: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(tint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 16, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(value)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .contentTransition(.numericText())
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: value)
            HStack(spacing: 8) {
                Button {
                    binding.wrappedValue = max(range.lowerBound, binding.wrappedValue - 1)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 14, weight: .bold))
                        .frame(width: 34, height: 34)
                        .background(Color.gray.opacity(0.14), in: Circle())
                        .foregroundStyle(.primary)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .pressFeedback(in: Circle(), scale: 0.84)
                Button {
                    binding.wrappedValue = min(range.upperBound, binding.wrappedValue + 1)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .frame(width: 34, height: 34)
                        .background(tint.opacity(0.16), in: Circle())
                        .foregroundStyle(tint)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .pressFeedback(in: Circle(), scale: 0.84)
            }
        }
        .padding(16)
    }
}


struct PaidLeaveEditor: View {
    @ObservedObject var store: AttendanceStore
    let cycle: Cycle
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 4) {
                Text("本月带薪假")
                    .font(.system(size: 20, weight: .bold))
                Text("\(cycle.title) · 计入可休额度")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 28) {
                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                        store.setPaidDays(store.paidDays(for: cycle) - 1, for: cycle)
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 20, weight: .bold))
                        .frame(width: 52, height: 52)
                        .background(Color.orange.opacity(0.15), in: Circle())
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .pressFeedback(in: RoundedRectangle(cornerRadius: 14, style: .continuous), scale: 0.90)
                .disabled(store.paidDays(for: cycle) <= 0)

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(store.paidDays(for: cycle))")
                        .font(.system(size: 56, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())
                    Text("天")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 110)

                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                        store.setPaidDays(min(store.paidDays(for: cycle) + 1, 31), for: cycle)
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .bold))
                        .frame(width: 52, height: 52)
                        .background(Color.orange, in: Circle())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .pressFeedback(in: RoundedRectangle(cornerRadius: 14, style: .continuous), scale: 0.90)
            }
            Text("休息日里最先休的几天会自动标成带薪假（橙色）")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("完成") { dismiss() }
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.orange, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .foregroundStyle(.white)
                .buttonStyle(.plain)
                .pressFeedback(in: RoundedRectangle(cornerRadius: 14, style: .continuous), scale: 0.90)
        }
        .padding(24)
    }
}
