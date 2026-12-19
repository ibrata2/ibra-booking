import AppIntents
import SwiftUI
import WidgetKit

// ويدجيت «مواعيد المركز IBRA» — الحجوزات القريبة: اليوم، باچر، عقب باچر.
// البيانات يكتبها التطبيق بمجموعة التطبيق (App Group) كل ما يتغير حجز أو ينفتح التطبيق.

private let appGroup = "group.com.ibraprogram.ibraCenter"
private let dataKey = "ibra_widget_bookings"

// MARK: - البيانات

struct WBooking: Decodable, Hashable {
  let s: Double
  let e: Double
  let n: String
  let sv: String
  let st: String
  let c: Int
  let b: Bool
  let p: Bool
  let sid: Int?

  var start: Date { Date(timeIntervalSince1970: s / 1000) }
  var end: Date { Date(timeIntervalSince1970: e / 1000) }
  var color: Color {
    let v = UInt32(truncatingIfNeeded: c)
    return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
  }
  var subtitle: String { [sv, st].filter { !$0.isEmpty }.joined(separator: " · ") }
}

struct WStaff: Decodable, Hashable {
  let id: Int
  let n: String
  let c: Int
}

struct WPayload: Decodable {
  let updated: Double
  let items: [WBooking]
  let staff: [WStaff]?
}

enum Store {
  static func load() -> WPayload? {
    var raw: String?
    if let d = UserDefaults(suiteName: appGroup) { raw = d.string(forKey: dataKey) }
    if raw == nil || raw!.isEmpty,
       let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup),
       let data = try? Data(contentsOf: dir.appendingPathComponent("ibra_widget_bookings.json")) {
      raw = String(data: data, encoding: .utf8)
    }
    guard let r = raw, let data = r.data(using: .utf8) else { return nil }
    return try? JSONDecoder().decode(WPayload.self, from: data)
  }
}

// MARK: - إعدادات الويدجيت (اضغط مطولاً على الويدجيت ← تعديل الويدجيت)

enum ShowMode: String, AppEnum {
  case threeDays, today, tomorrow, afterTomorrow, counts

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "العرض"
  static var caseDisplayRepresentations: [ShowMode: DisplayRepresentation] = [
    .threeDays: "اليوم وباچر وعقب باچر",
    .today: "حجوزات اليوم فقط",
    .tomorrow: "حجوزات باچر فقط",
    .afterTomorrow: "حجوزات عقب باچر فقط",
    .counts: "عدد الحجوزات فقط",
  ]
}

struct StaffEntity: AppEntity {
  let id: Int
  let name: String

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "الموظف"
  static var defaultQuery = StaffQuery()
  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct StaffQuery: EntityQuery {
  private func all() -> [StaffEntity] {
    (Store.load()?.staff ?? []).map { StaffEntity(id: $0.id, name: $0.n) }
  }
  func entities(for identifiers: [Int]) async throws -> [StaffEntity] {
    all().filter { identifiers.contains($0.id) }
  }
  func suggestedEntities() async throws -> [StaffEntity] { all() }
}

struct BookingConfig: WidgetConfigurationIntent {
  static var title: LocalizedStringResource = "إعدادات الحجوزات"
  static var description = IntentDescription("اختار شنو يظهر بالويدجيت وحجوزات أي موظف.")

  @Parameter(title: "العرض", default: .threeDays)
  var mode: ShowMode

  @Parameter(title: "الموظف (فارغ = الكل)")
  var staff: StaffEntity?

  @Parameter(title: "إظهار الخدمة والموظف", default: true)
  var details: Bool

  init() {}
}

struct DayGroup: Identifiable {
  let id: Int        // 0 اليوم، 1 باچر، 2 عقب باچر
  let title: String
  let date: Date
  let items: [WBooking]
}

struct BookingEntry: TimelineEntry {
  let date: Date
  let hasData: Bool
  let days: [DayGroup]       // دائماً 3 أيام (للعدد)
  let mode: ShowMode
  let staffName: String
  let details: Bool

  /// الأيام المعروضة حسب الإعداد
  var shown: [DayGroup] {
    switch mode {
    case .today: return [days[0]]
    case .tomorrow: return [days[1]]
    case .afterTomorrow: return [days[2]]
    default: return days
    }
  }
  var next: WBooking? { shown.flatMap(\.items).first }
  var todayCount: Int { days.first?.items.count ?? 0 }
  /// عنوان الويدجيت: اسم الموظف إذا مختار
  var heading: String { staffName.isEmpty ? "الحجوزات القريبة" : "حجوزات \(staffName)" }

  static func make(at now: Date, payload: WPayload?, config: BookingConfig? = nil) -> BookingEntry {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = .current
    let today = cal.startOfDay(for: now)
    let titles = ["اليوم", "باچر", "عقب باچر"]
    let staffId = config?.staff?.id
    var days: [DayGroup] = []
    for i in 0..<3 {
      let d0 = cal.date(byAdding: .day, value: i, to: today)!
      let d1 = cal.date(byAdding: .day, value: i + 1, to: today)!
      let list = (payload?.items ?? [])
        .filter { $0.start >= d0 && $0.start < d1 && $0.end > now }
        .filter { staffId == nil || $0.sid == staffId }
        .sorted { $0.s < $1.s }
      days.append(DayGroup(id: i, title: titles[i], date: d0, items: list))
    }
    return BookingEntry(date: now, hasData: payload != nil, days: days,
                        mode: config?.mode ?? .threeDays, staffName: config?.staff?.name ?? "",
                        details: config?.details ?? true)
  }
}

// MARK: - الجدول الزمني

struct Provider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> BookingEntry { sample(nil) }

  func snapshot(for configuration: BookingConfig, in context: Context) async -> BookingEntry {
    let p = Store.load()
    return context.isPreview && (p?.items.isEmpty ?? true) ? sample(configuration) : BookingEntry.make(at: Date(), payload: p, config: configuration)
  }

  func timeline(for configuration: BookingConfig, in context: Context) async -> Timeline<BookingEntry> {
    let p = Store.load()
    let now = Date()
    let cal = Calendar.current
    // نقاط التحديث: كل نهاية حجز (حتى يختفي اللي خلص) وكل منتصف ليل (حتى تتزحلق الأيام)
    var points: Set<Date> = [now]
    for b in p?.items ?? [] where b.end > now && b.end < now.addingTimeInterval(3 * 86400) { points.insert(b.end) }
    for i in 1...3 { if let m = cal.date(byAdding: .day, value: i, to: cal.startOfDay(for: now)) { points.insert(m) } }
    let entries = points.sorted().prefix(50).map { BookingEntry.make(at: $0, payload: p, config: configuration) }
    let refresh = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
    return Timeline(entries: Array(entries), policy: .after(refresh))
  }

  private func sample(_ config: BookingConfig?) -> BookingEntry {
    let now = Date()
    let cal = Calendar.current
    func at(_ day: Int, _ h: Int, _ m: Int) -> Double {
      let d = cal.date(byAdding: .day, value: day, to: cal.startOfDay(for: now))!
      return cal.date(bySettingHour: h, minute: m, second: 0, of: d)!.timeIntervalSince1970 * 1000
    }
    let items = [
      WBooking(s: at(0, 23, 0), e: at(0, 23, 45), n: "سارة أحمد", sv: "ليزر", st: "نور", c: 0xFF2F6BFF, b: false, p: false, sid: nil),
      WBooking(s: at(1, 11, 0), e: at(1, 12, 0), n: "زينب علي", sv: "تنظيف بشرة", st: "مريم", c: 0xFFE5243B, b: false, p: false, sid: nil),
      WBooking(s: at(1, 15, 30), e: at(1, 16, 0), n: "مريم حسن", sv: "بيرسنك", st: "نور", c: 0xFF2F6BFF, b: false, p: true, sid: nil),
      WBooking(s: at(2, 13, 0), e: at(2, 14, 0), n: "فاطمة كريم", sv: "ليزر", st: "مريم", c: 0xFFE5243B, b: false, p: false, sid: nil),
    ]
    return BookingEntry.make(at: now, payload: WPayload(updated: now.timeIntervalSince1970 * 1000, items: items, staff: nil), config: nil)
  }
}

// MARK: - التنسيق

enum Fmt {
  static func time(_ d: Date) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
    let h = c.hour ?? 0, m = c.minute ?? 0
    let h12 = h % 12 == 0 ? 12 : h % 12
    return String(format: "%d:%02d", h12, m)
  }
  static func ampm(_ d: Date) -> String { Calendar.current.component(.hour, from: d) < 12 ? "ص" : "م" }
  static func weekday(_ d: Date) -> String {
    let names = ["الأحد", "الإثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"]
    return names[(Calendar.current.component(.weekday, from: d) - 1) % 7]
  }
  static func count(_ n: Int) -> String {
    switch n {
    case 0: return "ماكو حجوزات"
    case 1: return "حجز واحد"
    case 2: return "حجزين"
    case 3...10: return "\(n) حجوزات"
    default: return "\(n) حجز"
    }
  }
}

// MARK: - الألوان

enum Palette {
  static let blue = Color(red: 0.184, green: 0.420, blue: 1.0)      // #2F6BFF
  static let red = Color(red: 0.898, green: 0.141, blue: 0.231)     // #E5243B
  static let ink = Color.white
  static let dim = Color.white.opacity(0.62)
  static let faint = Color.white.opacity(0.14)
  static let bg = LinearGradient(
    colors: [Color(red: 0.078, green: 0.106, blue: 0.239), Color(red: 0.043, green: 0.063, blue: 0.149)],
    startPoint: .top, endPoint: .bottom)
}

// MARK: - العروض

struct BookingRow: View {
  let b: WBooking
  var compact = false
  var details = true

  var body: some View {
    HStack(alignment: .center, spacing: 8) {
      RoundedRectangle(cornerRadius: 2)
        .fill(b.b ? Palette.dim : b.color)
        .frame(width: 4, height: compact || !details ? 24 : 32)
      VStack(alignment: .leading, spacing: 1) {
        Text(b.n.isEmpty ? "زبون" : b.n)
          .font(.system(size: compact ? 13 : 15, weight: .semibold))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        if details && !compact && !b.subtitle.isEmpty {
          Text(b.subtitle)
            .font(.system(size: 12))
            .foregroundStyle(Palette.dim)
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if b.p {
        Image(systemName: "hourglass")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(Palette.dim)
          .accessibilityLabel("بانتظار التأكيد")
      }
      HStack(alignment: .firstTextBaseline, spacing: 2) {
        Text(Fmt.time(b.start)).font(.system(size: compact ? 13 : 15, weight: .bold)).monospacedDigit()
        Text(Fmt.ampm(b.start)).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.dim)
      }
      .foregroundStyle(Palette.ink)
      .environment(\.layoutDirection, .leftToRight)
    }
  }
}

struct DayHeader: View {
  let g: DayGroup
  var body: some View {
    HStack(spacing: 6) {
      Text(g.title).font(.system(size: 13, weight: .bold)).foregroundStyle(g.id == 0 ? Palette.blue : Palette.ink)
      Text(Fmt.weekday(g.date)).font(.system(size: 12)).foregroundStyle(Palette.dim)
      Spacer(minLength: 4)
      Text(Fmt.count(g.items.count)).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.dim)
    }
  }
}

struct EmptyNote: View {
  let text: String
  var body: some View {
    Text(text).font(.system(size: 12)).foregroundStyle(Palette.dim).frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct TitleBar: View {
  let text: String
  var size: CGFloat = 13
  var body: some View {
    HStack {
      Text(text).font(.system(size: size, weight: .bold)).foregroundStyle(Palette.blue).lineLimit(1).minimumScaleFactor(0.8)
      Spacer(minLength: 4)
      Image(systemName: "calendar").font(.system(size: size, weight: .bold)).foregroundStyle(Palette.dim)
    }
  }
}

/// قائمة يوم واحد أو عدة أيام بعدد صفوف محدد
struct DaysList: View {
  let e: BookingEntry
  let rows: Int
  var compact = false

  var body: some View {
    let groups = e.shown
    let caps = capacities(groups.map(\.items.count), rows)
    VStack(alignment: .leading, spacing: compact ? 4 : 6) {
      ForEach(Array(groups.enumerated()), id: \.element.id) { i, g in
        VStack(alignment: .leading, spacing: compact ? 3 : 5) {
          DayHeader(g: g)
          if g.items.isEmpty {
            EmptyNote(text: e.hasData ? "فاضي" : "افتح التطبيق مرة حتى تظهر الحجوزات")
          } else {
            ForEach(g.items.prefix(caps[i]), id: \.self) { BookingRow(b: $0, compact: compact, details: e.details) }
            if g.items.count > caps[i] {
              Text("+\(g.items.count - caps[i]) بعد").font(.system(size: 11)).foregroundStyle(Palette.dim)
            }
          }
        }
        if i < groups.count - 1 { Rectangle().fill(Palette.faint).frame(height: 1) }
      }
    }
  }
}

/// توزيع الصفوف على الأيام حسب عدد حجوزات كل يوم
func capacities(_ counts: [Int], _ total: Int) -> [Int] {
  var caps = Array(repeating: 0, count: counts.count)
  var left = total
  var progressed = true
  while left > 0 && progressed {
    progressed = false
    for i in counts.indices where left > 0 && caps[i] < counts[i] {
      caps[i] += 1; left -= 1; progressed = true
    }
  }
  return caps
}

/// عدد الحجوزات: اليوم وباچر وعقب باچر
struct CountsView: View {
  let e: BookingEntry
  @Environment(\.widgetFamily) var family

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      TitleBar(text: e.staffName.isEmpty ? "عدد الحجوزات" : e.staffName, size: family == .systemSmall ? 12 : 15)
      if family == .systemSmall {
        Spacer(minLength: 0)
        Text("\(e.todayCount)").font(.system(size: 48, weight: .bold, design: .rounded)).foregroundStyle(Palette.ink)
          .contentTransition(.numericText())
        Text("حجز اليوم").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.dim)
        Spacer(minLength: 0)
        HStack(spacing: 10) {
          mini("باچر", e.days[1].items.count)
          mini("عقب باچر", e.days[2].items.count)
        }
      } else {
        Spacer(minLength: 0)
        HStack(spacing: 0) {
          ForEach(e.days) { g in
            VStack(spacing: 2) {
              Text("\(g.items.count)").font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(g.id == 0 ? Palette.blue : Palette.ink)
              Text(g.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
              Text(Fmt.weekday(g.date)).font(.system(size: 11)).foregroundStyle(Palette.dim)
            }
            .frame(maxWidth: .infinity)
            if g.id < 2 { Rectangle().fill(Palette.faint).frame(width: 1, height: 56) }
          }
        }
        Spacer(minLength: 0)
        if family != .systemMedium, let n = e.next {
          Rectangle().fill(Palette.faint).frame(height: 1)
          Text("الحجز الجاي").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.dim)
          BookingRow(b: n, details: e.details)
          Spacer(minLength: 0)
        }
      }
    }
  }

  private func mini(_ t: String, _ n: Int) -> some View {
    HStack(spacing: 3) {
      Text("\(n)").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.ink)
      Text(t).font(.system(size: 11)).foregroundStyle(Palette.dim).lineLimit(1)
    }
  }
}

/// صغير: الحجز الجاي بحجم كبير + عدد اليوم
struct SmallView: View {
  let e: BookingEntry
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      TitleBar(text: e.staffName.isEmpty ? "الحجز الجاي" : e.staffName, size: 12)
      Spacer(minLength: 0)
      if let n = e.next {
        let g = e.days.first { $0.items.contains(n) }
        Text(g?.title ?? "").font(.system(size: 12)).foregroundStyle(Palette.dim)
        HStack(alignment: .firstTextBaseline, spacing: 3) {
          Text(Fmt.time(n.start)).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
          Text(Fmt.ampm(n.start)).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.dim)
        }
        .foregroundStyle(Palette.ink)
        .environment(\.layoutDirection, .leftToRight)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .minimumScaleFactor(0.7)
        Text(n.n.isEmpty ? "زبون" : n.n).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1)
        if e.details && !n.subtitle.isEmpty {
          Text(n.subtitle).font(.system(size: 12)).foregroundStyle(Palette.dim).lineLimit(1)
        }
      } else {
        Image(systemName: "checkmark.circle").font(.system(size: 28)).foregroundStyle(Palette.dim)
        Text(e.hasData ? "ماكو حجوزات قريبة" : "افتح التطبيق مرة حتى تظهر الحجوزات")
          .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink).lineLimit(3)
      }
      Spacer(minLength: 0)
      let g0 = e.shown.first!
      Text(g0.title + ": " + Fmt.count(g0.items.count)).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.dim).lineLimit(1)
    }
  }
}

/// وسط: يومين بعمودين، أو يوم واحد بقائمة
struct MediumView: View {
  let e: BookingEntry
  var body: some View {
    if e.shown.count == 1 {
      VStack(alignment: .leading, spacing: 6) {
        if !e.staffName.isEmpty { TitleBar(text: e.heading, size: 12) }
        DaysList(e: e, rows: e.staffName.isEmpty ? 3 : 2, compact: false)
        Spacer(minLength: 0)
      }
    } else {
      VStack(alignment: .leading, spacing: 6) {
        if !e.staffName.isEmpty { TitleBar(text: e.heading, size: 12) }
        HStack(alignment: .top, spacing: 12) {
          ForEach(e.days.prefix(2)) { g in
            VStack(alignment: .leading, spacing: 6) {
              DayHeader(g: g)
              Rectangle().fill(Palette.faint).frame(height: 1)
              let cap = e.staffName.isEmpty ? 3 : 2
              if g.items.isEmpty {
                EmptyNote(text: e.hasData ? "فاضي" : "افتح التطبيق")
              } else {
                ForEach(g.items.prefix(cap), id: \.self) { BookingRow(b: $0, compact: true, details: e.details) }
                if g.items.count > cap {
                  Text("+\(g.items.count - cap) بعد").font(.system(size: 11)).foregroundStyle(Palette.dim)
                }
              }
              Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if g.id == 0 { Rectangle().fill(Palette.faint).frame(width: 1) }
          }
        }
      }
    }
  }
}

/// كبير: الأيام المختارة
struct LargeView: View {
  let e: BookingEntry
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      TitleBar(text: e.heading, size: 17)
      DaysList(e: e, rows: e.shown.count == 1 ? (e.details ? 7 : 9) : (e.details ? 6 : 8))
      Spacer(minLength: 0)
    }
  }
}

/// شاشة القفل
struct AccessoryView: View {
  let e: BookingEntry
  @Environment(\.widgetFamily) var family
  var body: some View {
    switch family {
    case .accessoryCircular:
      let g = e.shown.first!
      ZStack {
        AccessoryWidgetBackground()
        VStack(spacing: 0) {
          Text("\(g.items.count)").font(.system(size: 20, weight: .bold)).widgetAccentable()
          Text(g.title).font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.7)
        }
      }
    default:
      VStack(alignment: .leading, spacing: 1) {
        if e.mode == .counts {
          Text(e.staffName.isEmpty ? "الحجوزات" : e.staffName).font(.system(size: 14, weight: .bold)).widgetAccentable()
          Text("اليوم \(e.days[0].items.count) · باچر \(e.days[1].items.count) · عقب باچر \(e.days[2].items.count)")
            .font(.system(size: 13)).lineLimit(2)
        } else if let n = e.next {
          let g = e.days.first { $0.items.contains(n) }
          Text("\(g?.title ?? "") \(Fmt.time(n.start)) \(Fmt.ampm(n.start))").font(.system(size: 15, weight: .bold)).widgetAccentable()
          Text(n.n.isEmpty ? "زبون" : n.n).font(.system(size: 13)).lineLimit(1)
          if e.details && !n.subtitle.isEmpty { Text(n.subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
        } else {
          Text("الحجوزات").font(.system(size: 15, weight: .bold)).widgetAccentable()
          Text("ماكو حجوزات قريبة").font(.system(size: 13))
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

struct BookingWidgetView: View {
  let e: BookingEntry
  @Environment(\.widgetFamily) var family

  var body: some View {
    Group {
      switch family {
      case .accessoryRectangular, .accessoryCircular: AccessoryView(e: e)
      case _ where e.mode == .counts: CountsView(e: e)
      case .systemSmall: SmallView(e: e)
      case .systemMedium: MediumView(e: e)
      default: LargeView(e: e)
      }
    }
    .environment(\.layoutDirection, .rightToLeft)
    .environment(\.locale, Locale(identifier: "ar_IQ"))
    .containerBackground(for: .widget) {
      if family == .accessoryRectangular || family == .accessoryCircular { Color.clear } else { Palette.bg }
    }
  }
}

@main
struct BookingWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: "IbraCenterBookings", intent: BookingConfig.self, provider: Provider()) { entry in
      BookingWidgetView(e: entry)
    }
    .configurationDisplayName("الحجوزات القريبة")
    .description("حجوزات اليوم وباچر وعقب باچر — اضغط مطولاً ← تعديل الويدجيت لاختيار العرض والموظف")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular])
  }
}
