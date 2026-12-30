import SwiftUI

struct YearEntry: Identifiable {
    let id: Int
    let first: String
    var count: Int

    static func index(_ items: [MacMedia]) -> [Self] {
        var years = [YearEntry]()
        for item in items {
            guard let year = item.capture?.year else { continue }
            if years.last?.id == year { years[years.count - 1].count += 1 }
            else { years.append(Self(id: year, first: item.id, count: 1)) }
        }
        return years
    }
}

struct DateSelection: Identifiable {
    let id = UUID()
    let items: [MacMedia]
}

struct DateAdjustment {
    enum Mode: String, CaseIterable { case setDate, shiftDate, resetDate }
    enum Unit: String, CaseIterable {
        case years, months, days, hours, minutes
        var component: Calendar.Component {
            switch self {
            case .years: .year
            case .months: .month
            case .days: .day
            case .hours: .hour
            case .minutes: .minute
            }
        }
        var requiredPrecision: CaptureDate.Precision {
            switch self {
            case .years: .year
            case .months: .month
            case .days: .day
            case .hours, .minutes: .time
            }
        }
    }

    var mode: Mode = .setDate
    var year: Int
    var month: Int
    var day: Int
    var clock: Date
    var includeTime = false
    var preserve = true
    var amount = 0
    var unit: Unit = .days

    init(_ initial: CaptureDate?, batch: Bool = false) {
        let calendar = CaptureDate.calendar
        clock = initial?.value ?? Date()
        year = calendar.component(.year, from: clock)
        // A batch must never inherit the first photo's month/day by accident.
        let precision = batch || initial?.source == .filesystem ? .year : initial?.precision ?? .year
        month = precision >= .month ? calendar.component(.month, from: clock) : 0
        day = precision >= .day ? calendar.component(.day, from: clock) : 0
    }

    static func lastDay(_ year: Int, _ month: Int) -> Int {
        guard let value = CaptureDate.make(year: year, month: month)?.value else { return 0 }
        return CaptureDate.calendar.range(of: .day, in: .month, for: value)?.count ?? 0
    }

    func adjusted(_ initial: CaptureDate?) -> CaptureDate? {
        let calendar = CaptureDate.calendar
        switch mode {
        case .resetDate: return nil
        case .shiftDate:
            guard let initial, initial.precision >= unit.requiredPrecision, amount != 0,
                  (-9999...9999).contains(amount),
                  let value = calendar.date(byAdding: unit.component, value: amount, to: initial.value),
                  calendar.component(.era, from: value) == 1, calendar.component(.year, from: value) <= 9999
            else { return nil }
            return CaptureDate(value: value, precision: initial.precision, source: .manual)
        case .setDate:
            let prior = preserve && initial?.source != .filesystem ? initial : nil
            let precision = prior?.precision ?? .year
            var m = month
            var d = day
            var time: DateComponents?
            if let prior {
                if m == 0 && precision >= .month { m = calendar.component(.month, from: prior.value) }
                if d == 0 && precision >= .day {
                    // February 29 and short destination months keep their last valid day.
                    d = min(calendar.component(.day, from: prior.value), Self.lastDay(year, m))
                }
                if prior.hasClock { time = calendar.dateComponents([.hour, .minute, .second], from: prior.value) }
            }
            if day > 0 && includeTime { time = calendar.dateComponents([.hour, .minute], from: clock) }
            return CaptureDate.make(year: year, month: m == 0 ? nil : m, day: d == 0 ? nil : d, clock: time)
        }
    }

    func changes(_ items: [MacMedia]) -> [String: CaptureDate?]? {
        var result = [String: CaptureDate?]()
        for item in items {
            let capture = adjusted(item.capture)
            guard mode == .resetDate || capture != nil else { return nil }
            result.updateValue(capture, forKey: item.id)
        }
        return result
    }
}

struct DateEditor: View {
    let selection: DateSelection
    let apply: ([String: CaptureDate?]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var edit: DateAdjustment
    @State private var invalid = false

    init(selection: DateSelection, apply: @escaping ([String: CaptureDate?]) -> Void) {
        self.selection = selection
        self.apply = apply
        var initial = DateAdjustment(selection.items.first?.capture, batch: selection.items.count > 1)
        if selection.items.contains(where: { ($0.capture?.precision ?? .year) < .day }) { initial.unit = .years }
        _edit = State(initialValue: initial)
    }

    private var days: Int { DateAdjustment.lastDay(edit.year, edit.month) }
    private var first: MacMedia { selection.items[0] }
    private var units: [DateAdjustment.Unit] {
        let precision = selection.items.compactMap { $0.capture?.precision }.min() ?? .year
        return DateAdjustment.Unit.allCases.filter { $0.requiredPrecision <= precision }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Thumbnail(item: first, edge: 144).frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(mac("adjustDate")).font(.title2.weight(.semibold))
                    Text(L10n.selected(selection.items.count)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            Picker(mac("adjustDate"), selection: $edit.mode) {
                Text(mac("setDate")).tag(DateAdjustment.Mode.setDate)
                if selection.items.allSatisfy({ $0.capture != nil }) {
                    Text(mac("shiftDate")).tag(DateAdjustment.Mode.shiftDate)
                }
                if selection.items.contains(where: { $0.correction != nil }) {
                    Text(L10n.reset).tag(DateAdjustment.Mode.resetDate)
                }
            }.pickerStyle(.segmented).labelsHidden()
            switch edit.mode {
            case .setDate: fields
            case .shiftDate:
                HStack {
                    TextField(mac("offset"), value: $edit.amount, format: .number.grouping(.never))
                        .frame(width: 76)
                    Stepper(mac("offset"), value: $edit.amount, in: -9999...9999).labelsHidden()
                    Picker(mac("unit"), selection: $edit.unit) {
                        ForEach(units, id: \.self) { unit in Text(mac(unit.rawValue)).tag(unit) }
                    }.labelsHidden()
                }
            case .resetDate: Text(mac("useDetected"))
            }
            VStack(alignment: .leading, spacing: 6) {
                if let capture = first.capture {
                    Text(mac(capture.source == .folder ? "folderDate" : capture.source.rawValue) + " · " + capture.label())
                    if let year = capture.conflict {
                        Text(String(format: mac("conflict"), String(year))).foregroundStyle(.orange)
                    }
                }
                if let preview = edit.mode == .resetDate ? first.detected : edit.adjusted(first.capture) {
                    Label(preview.label(), systemImage: "arrow.right").fontWeight(.semibold).foregroundStyle(.primary)
                }
                Text(mac("localDates")).font(.callout).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }.foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L10n.cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(mac("applyDate")) {
                    if let changes = edit.changes(selection.items) { apply(changes) }
                    else { invalid = true }
                }.keyboardShortcut(.defaultAction)
                    .disabled(edit.mode != .resetDate && edit.adjusted(first.capture) == nil)
            }
        }.frame(width: 372).padding(24)
            .alert(mac("invalidDates"), isPresented: $invalid) { Button(L10n.ok) {} }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading) {
                    Text(mac("year"))
                    HStack(spacing: 3) {
                        TextField(mac("year"), value: $edit.year, format: .number.grouping(.never))
                            .frame(width: 60)
                        Stepper(mac("year"), value: $edit.year, in: 1...9999).labelsHidden()
                    }
                }
                VStack(alignment: .leading) {
                    Text(mac("month"))
                    Picker(mac("month"), selection: $edit.month) {
                        Text("—").tag(0)
                        ForEach(1...12, id: \.self) { month in
                            Text(CaptureDate.calendar.standaloneMonthSymbols[month - 1]).tag(month)
                        }
                    }.labelsHidden().frame(maxWidth: .infinity)
                }
                VStack(alignment: .leading) {
                    Text(mac("day"))
                    Picker(mac("day"), selection: $edit.day) {
                        Text("—").tag(0)
                        ForEach(1..<(days + 1), id: \.self) { Text(String($0)).tag($0) }
                    }.labelsHidden().disabled(edit.month == 0)
                }.frame(width: 75)
            }.onChange(of: days) {
                edit.day = min(days, edit.day)
                if edit.day == 0 { edit.includeTime = false }
            }
            if edit.day > 0 {
                HStack {
                    Toggle(mac("time"), isOn: $edit.includeTime)
                    if edit.includeTime { DatePicker(mac("time"), selection: $edit.clock, displayedComponents: .hourAndMinute).labelsHidden() }
                }
            }
            if !edit.includeTime || edit.day == 0 {
                Toggle(mac("preserveDetails"), isOn: $edit.preserve)
            }
        }
    }
}
