import SwiftUI

struct SpotterAvailabilityFields: View {
    @Binding var schedule: [SpotterAvailabilitySlot]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedDay: SpotterAvailabilityDay

    // The picker edits local clock values independent of date, time zone, or daylight saving.
    private static let clockCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    init(schedule: Binding<[SpotterAvailabilitySlot]>) {
        _schedule = schedule
        let scheduledDays = Set(schedule.wrappedValue.map(\.day))
        _selectedDay = State(initialValue: SpotterAvailabilityDay.allCases.first(where: scheduledDays.contains) ?? .mon)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            dayPicker

            Text(selectedDay.title)
                .font(FWBFont.headline.weight(.semibold))
                .foregroundStyle(Color.fwbHeading)
                .accessibilityAddTraits(.isHeader)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { periodButtons }
                VStack(alignment: .leading, spacing: 6) { periodButtons }
            }

            exactHours(for: selectedDay)
        }
    }

    @ViewBuilder
    private var dayPicker: some View {
        if dynamicTypeSize.isAccessibilitySize {
            daysGrid(minimumWidth: 140, fullNames: true)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    ForEach(SpotterAvailabilityDay.allCases) { day in
                        dayChip(day, fullName: false)
                    }
                }
                daysGrid(minimumWidth: 44, fullNames: false)
            }
        }
    }

    private func daysGrid(minimumWidth: CGFloat, fullNames: Bool) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: 5)], spacing: 5) {
            ForEach(SpotterAvailabilityDay.allCases) { day in
                dayChip(day, fullName: fullNames)
            }
        }
    }

    private func dayChip(_ day: SpotterAvailabilityDay, fullName: Bool) -> some View {
        let isSelected = day == selectedDay
        let daySlot = slot(for: day)
        let hasAvailability = daySlot != nil
        let needsReview = daySlot?.isValid == false
        let marker = isSelected ? Color.fwbBrandPrimaryInk : (needsReview ? Color.fwbRed : Color.fwbLime)
        return Button {
            selectedDay = day
        } label: {
            VStack(spacing: 2) {
                Text(fullName ? day.title : day.shortTitle)
                    .font(FWBFont.subheadline.weight(.semibold))
                    .fixedSize(horizontal: !fullName, vertical: true)

                Circle()
                    .fill(hasAvailability ? marker : .clear)
                    .frame(width: 4, height: 4)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 4)
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(isSelected ? Color.fwbBrandPrimaryInk : Color.fwbHeading)
            .background(
                isSelected ? Color.fwbAccentFill : Color.fwbSurface,
                in: RoundedRectangle(cornerRadius: 10)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.title)
        .accessibilityValue(needsReview ? "Review availability" : (hasAvailability ? "Availability set" : "No availability"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("spotter.availability.day.\(day.rawValue)")
    }

    private var periodButtons: some View {
        ForEach(SpotterAvailabilityPeriod.allCases) { period in
            let isSelected = slot(for: selectedDay)?.periods.contains(period) == true
            Button {
                update(selectedDay) { slot in
                    if isSelected {
                        slot.periods.removeAll { $0 == period }
                    } else {
                        slot.periods.append(period)
                    }
                }
            } label: {
                Label(period.title, systemImage: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(isSelected ? Color.fwbLime : Color.fwbHeading)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 44)
                    .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("spotter.availability.period.\(period.rawValue)")
        }
    }

    private func exactHours(for day: SpotterAvailabilityDay) -> some View {
        let currentSlot = slot(for: day)
        let allowsExactHours = currentSlot?.startMinute != nil || currentSlot?.endMinute != nil
        let start = preferredStart(for: currentSlot)
        return VStack(alignment: .leading, spacing: 8) {
            Toggle("Set exact hours", isOn: Binding(
                get: {
                    let slot = slot(for: day)
                    return slot?.startMinute != nil || slot?.endMinute != nil
                },
                set: { enabled in
                    update(day) { slot in
                        slot.startMinute = enabled ? start : nil
                        slot.endMinute = enabled ? start + 60 : nil
                    }
                }
            ))
            .accessibilityIdentifier("spotter.availability.exactHours")

            if allowsExactHours {
                DatePicker("Start", selection: time(for: day, keyPath: \.startMinute, fallback: start),
                           displayedComponents: .hourAndMinute)
                    .accessibilityLabel("\(day.title) start time")
                    .accessibilityIdentifier("spotter.availability.start")
                DatePicker("End", selection: time(for: day, keyPath: \.endMinute, fallback: start + 60),
                           displayedComponents: .hourAndMinute)
                    .accessibilityLabel("\(day.title) end time")
                    .accessibilityIdentifier("spotter.availability.end")
                if let startMinute = currentSlot?.startMinute, let endMinute = currentSlot?.endMinute,
                   endMinute <= startMinute {
                    Text("End time must be after start time.")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbRed)
                        .accessibilityIdentifier("spotter.availability.invalidHours")
                }
                if currentSlot?.periods.isEmpty == true {
                    Text("Choose morning, afternoon, or evening for this day.")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbRed)
                        .accessibilityIdentifier("spotter.availability.missingPeriod")
                }
            }
        }
        .font(FWBFont.subheadline)
        .tint(Color.fwbActionTint)
        .environment(\.calendar, Self.clockCalendar)
        .environment(\.timeZone, Self.clockCalendar.timeZone)
    }

    private func preferredStart(for slot: SpotterAvailabilitySlot?) -> Int {
        let first = SpotterAvailabilityPeriod.allCases.first { slot?.periods.contains($0) == true }
        switch first {
        case .afternoon: return 13 * 60
        case .evening: return 18 * 60
        default: return 8 * 60
        }
    }

    private func time(
        for day: SpotterAvailabilityDay, keyPath: WritableKeyPath<SpotterAvailabilitySlot, Int?>, fallback: Int
    ) -> Binding<Date> {
        Binding(
            get: {
                let minutes = slot(for: day)?[keyPath: keyPath] ?? fallback
                return Date(timeIntervalSince1970: TimeInterval(minutes) * 60)
            },
            set: { date in
                guard let current = slot(for: day), current.startMinute != nil || current.endMinute != nil else { return }
                let clock = Self.clockCalendar.dateComponents([.hour, .minute], from: date)
                guard let hour = clock.hour, let minute = clock.minute else { return }
                update(day) { $0[keyPath: keyPath] = hour * 60 + minute }
            }
        )
    }

    private func slot(for day: SpotterAvailabilityDay) -> SpotterAvailabilitySlot? {
        schedule.first { $0.day == day }
    }

    private func update(_ day: SpotterAvailabilityDay, change: (inout SpotterAvailabilitySlot) -> Void) {
        let index = schedule.firstIndex { $0.day == day }
        var slot = index.map { schedule[$0] }
            ?? SpotterAvailabilitySlot(day: day, periods: [], startMinute: nil, endMinute: nil)
        change(&slot)
        if slot.periods.isEmpty && slot.startMinute == nil && slot.endMinute == nil {
            if let index { schedule.remove(at: index) }
        } else if let index {
            schedule[index] = slot
        } else {
            schedule.append(slot)
        }
    }
}

struct SpotterGymsFields: View {
    @Binding var names: [String]
    @Binding var share: Bool

    private static let nameLimit = 80
    private static let gymLimit = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(names.indices, id: \.self) { index in
                gymField(at: index)
            }

            if names.count < Self.gymLimit {
                Button {
                    names.append("")
                } label: {
                    Label("Add gym", systemImage: "plus.circle")
                        .font(FWBFont.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.fwbLime)
                .accessibilityIdentifier("spotter.gyms.add")
            }

            Toggle("Show gyms on my Spotter profile", isOn: $share)
                .font(FWBFont.subheadline)
                .tint(Color.fwbActionTint)
                .accessibilityIdentifier("spotter.gyms.visibility")
        }
    }

    private func gymField(at index: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                TextField("Gym name", text: name(at: index))
                    .font(FWBFont.body)
                    .textContentType(.organizationName)
                    .textInputAutocapitalization(.words)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
                    .accessibilityLabel("Gym \(index + 1) name")
                    .accessibilityIdentifier("spotter.gyms.name.\(index)")

                Button(role: .destructive) {
                    if names.indices.contains(index) { names.remove(at: index) }
                } label: {
                    Image(systemName: "trash")
                        .font(FWBFont.body)
                        .foregroundStyle(Color.fwbRed)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove gym \(index + 1)")
                .accessibilityIdentifier("spotter.gyms.remove.\(index)")
            }

            if name(at: index).wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count > Self.nameLimit {
                Text("Use up to \(Self.nameLimit) characters for this gym name.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbRed)
            }
        }
    }

    private func name(at index: Int) -> Binding<String> {
        Binding(
            get: { names.indices.contains(index) ? names[index] : "" },
            set: { value in
                if names.indices.contains(index) { names[index] = value }
            }
        )
    }
}
