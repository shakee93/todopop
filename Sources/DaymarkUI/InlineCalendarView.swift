import SwiftUI

/// Compact calendar designed for Daymark's fixed-width panel. Unlike the native field-style
/// DatePicker it never opens a transient child window, so clicks stay inside MenuBarExtra.
public struct InlineCalendarView: View {
    @Binding private var selection: Date
    @State private var visibleMonth: Date

    private let calendar: Calendar
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    public init(selection: Binding<Date>, calendar: Calendar = .current) {
        _selection = selection
        self.calendar = calendar
        let components = calendar.dateComponents([.year, .month], from: selection.wrappedValue)
        _visibleMonth = State(initialValue: calendar.date(from: components) ?? selection.wrappedValue)
    }

    public var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 6) {
                IconHoverButton(
                    systemName: "chevron.left",
                    size: 10,
                    diameter: 24,
                    accessibilityLabel: "Previous month"
                ) { changeMonth(by: -1) }

                Spacer(minLength: 0)

                Text(visibleMonth.formatted(.dateTime.month(.wide).year()))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)

                Spacer(minLength: 0)

                IconHoverButton(
                    systemName: "chevron.right",
                    size: 10,
                    diameter: 24,
                    accessibilityLabel: "Next month"
                ) { changeMonth(by: 1) }
            }

            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                }

                ForEach(Array(monthCells.enumerated()), id: \.offset) { _, day in
                    if let day {
                        dayButton(day)
                    } else {
                        Color.clear.frame(height: 28)
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.fieldFill))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .onChange(of: selection) { _, newSelection in
            guard !calendar.isDate(newSelection, equalTo: visibleMonth, toGranularity: .month) else {
                return
            }
            visibleMonth = startOfMonth(containing: newSelection)
        }
    }

    private func dayButton(_ day: Date) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: selection)
        let today = calendar.isDateInToday(day)

        return Button {
            selection = calendar.startOfDay(for: day)
        } label: {
            Text("\(calendar.component(.day, from: day))")
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(Circle().fill(selected ? Theme.accent : .clear))
                .overlay {
                    if today && !selected {
                        Circle().strokeBorder(Theme.accent.opacity(0.75), lineWidth: 1)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let offset = max(0, min(symbols.count - 1, calendar.firstWeekday - 1))
        return Array(symbols[offset...] + symbols[..<offset])
    }

    private var monthCells: [Date?] {
        let first = startOfMonth(containing: visibleMonth)
        guard let dayRange = calendar.range(of: .day, in: .month, for: first) else { return [] }

        let weekday = calendar.component(.weekday, from: first)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        var cells = Array<Date?>(repeating: nil, count: leading)
        cells.append(contentsOf: dayRange.compactMap { day -> Date? in
            calendar.date(byAdding: .day, value: day - 1, to: first)
        })
        while !cells.count.isMultiple(of: 7) { cells.append(nil) }
        return cells
    }

    private func startOfMonth(containing date: Date) -> Date {
        let components = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: components) ?? date
    }

    private func changeMonth(by delta: Int) {
        guard let next = calendar.date(byAdding: .month, value: delta, to: visibleMonth) else { return }
        withAnimation(Theme.ease) { visibleMonth = startOfMonth(containing: next) }
    }
}

/// Shared calendar card for in-panel date flows. The caller supplies only copy and actions;
/// layout and calendar interaction remain consistent between quick-add and move-to-date.
public struct TodoDatePickerCard: View {
    @Binding private var selection: Date

    private let title: String
    private let subtitle: String?
    private let confirmTitle: String
    private let onCancel: () -> Void
    private let onConfirm: () -> Void

    public init(
        title: String,
        subtitle: String? = nil,
        selection: Binding<Date>,
        confirmTitle: String,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        _selection = selection
        self.confirmTitle = confirmTitle
        self.onCancel = onCancel
        self.onConfirm = onConfirm
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))

            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            InlineCalendarView(selection: $selection)

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                Button(confirmTitle, action: onConfirm)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 306)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
        .overlay {
            RoundedRectangle(cornerRadius: 13)
                .strokeBorder(.white.opacity(0.16))
        }
        .shadow(color: .black.opacity(0.24), radius: 18, y: 8)
        .accessibilityElement(children: .contain)
    }
}
