import SwiftUI

struct HomePlanArc: View {
    let plan: HomePlanPresentation
    let selection: HomePlanPresentation.Selection
    let copy: HomePlanCopy
    let onSelect: (HomePlanPresentation.Selection?) -> Void
    let onAction: (HomePlanPresentation.Action) -> Void
    @Binding var showAwake: Bool

    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let layout = HomePlanArcLayout(plan: plan)
        let useEventList = dynamicType.isAccessibilitySize && !plan.isEmptyDay
        let ranges = layout.markers.compactMap(\.segment)
        let prediction = layout.predictionPosition

        VStack(spacing: 0) {
            SleepOrbit(segments: ranges, dashed: plan.wake.recordID == nil || plan.bedtime.recordID == nil) { geometry in
                ForEach(plan.awakeWindows, id: \.afterID) { window in
                    if let range = layout.awakeRange(window) {
                        awakeButton(window, range: range, layout: layout, geometry: geometry)
                    }
                }
                if !geometry.stacked {
                    markers(layout, ranges: ranges, geometry: geometry, prediction: prediction)
                }
            } summary: {
                if useEventList {
                    VStack(spacing: 6) {
                        ForEach(plan.events) { event in flowEvent(event) }
                    }
                }
                focus
            } endpoint: { sun in
                if !useEventList {
                    endpoint(sun ? plan.wake : plan.bedtime)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(HomeColor.ink)

            if dynamicType >= .xxLarge && !useEventList {
                ForEach(plan.events.filter { $0.id != plan.wake.id && $0.id != plan.bedtime.id }) { event in
                    flowEvent(event)
                }
            } else if !useEventList, let next = plan.nextNap, prediction == nil {
                flowEvent(next)
            }
            if plan.isEmptyHistoricalDay {
                Text("Tap an icon to add its record")
                    .homeFont(11, relativeTo: .caption)
                    .foregroundStyle(HomeColor.muted)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
            }
            if layout.usesEventOrder {
                orderCaption
            } else if layout.domain == nil && !plan.isEmptyDay && plan.assessment.anchor == nil && plan.assessment.active == nil {
                Text(plan.wake.start == nil ? "A recorded morning wake is needed for the time scale."
                     : "The time scale is pending a valid bedtime.")
                    .homeFont(11, relativeTo: .caption)
                    .foregroundStyle(HomeColor.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.plan.arc")
    }

    private func awakeButton(_ window: NapRecordingWindow, range: ClosedRange<Double>,
                             layout: HomePlanArcLayout, geometry: SleepOrbitGeometry) -> some View {
        let selected = selection == .awake(window)
        let path = geometry.curve(range.lowerBound, range.upperBound)
        // Give the thin track a finger-sized hit area without covering the center or adjacent ribbons.
        let hit = path.strokedPath(StrokeStyle(lineWidth: 44, lineCap: .butt, lineJoin: .round))
        let bounds = hit.boundingRect
        let elapsed = window.nextSleep == nil ? layout.fraction(at: plan.now) ?? 1 : range.upperBound
        let inset = min(0.016, (min(elapsed, range.upperBound) - range.lowerBound) / 4)
        let lower = max(0.045, range.lowerBound + inset)
        let upper = min(0.955, range.upperBound - inset, elapsed)
        let content = copy.focus(.awake(window))
        let minutes = Int(window.end(at: plan.now).timeIntervalSince(window.start) / 60)
        return ZStack(alignment: .topLeading) {
            if selected && upper > lower {
                let highlight = geometry.curve(lower, upper)
                let amber = Color(red: 0.94, green: 0.66, blue: 0.25)
                highlight.stroke(amber.opacity(0.19), style: StrokeStyle(lineWidth: 15, lineCap: .round))
                    .allowsHitTesting(false)
                highlight.stroke(amber, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .allowsHitTesting(false)
            }
            Button { onSelect(selected ? nil : .awake(window)) } label: {
                Color.clear
                    .frame(width: bounds.width, height: bounds.height)
                    .contentShape(hit.offsetBy(dx: -bounds.minX, dy: -bounds.minY))
            }
            .accessibilityLabel("Awake time, \(content.detail), \(TimeFormat.minutes(minutes))")
            .accessibilityHint(selected ? "Deselect awake time" : "Select to add a nap in this interval")
            .accessibilityIdentifier("home.plan.awake.\(window.afterID)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .position(x: bounds.midX, y: bounds.midY)
        }
    }

    private var orderCaption: some View {
        Text(plan.needsNightRecord && plan.bedtime.start == nil ? "Events in order · night start unknown · not to scale"
             : "Events in order · not to scale")
            .homeFont(11, relativeTo: .caption)
            .foregroundStyle(HomeColor.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .accessibilitySortPriority(-2)
            .accessibilityIdentifier("home.plan.arc.order")
    }

    @ViewBuilder
    private func markers(_ layout: HomePlanArcLayout, ranges: [ClosedRange<Double>],
                         geometry: SleepOrbitGeometry, prediction: Double?) -> some View {
        let nextX = prediction.map { geometry.point($0).x }
        let clearOfPrediction = ranges.allSatisfy { range in
            guard let nextX else { return true }
            return abs(geometry.labelPosition(for: range).x - nextX) > geometry.labelWidth(for: range) / 2 + 24
        }
        if !plan.isHistorical, plan.assessment.active == nil, plan.assessment.anchor != nil,
           let now = layout.fraction(at: plan.now) ?? ranges.last.map({ $0.upperBound + 0.045 }), (0.12...0.88).contains(now),
           prediction.map({ abs($0 - now) > 0.08 }) ?? true {
            Circle()
                .fill(HomeColor.accent)
                .overlay { Circle().strokeBorder(HomeColor.card, lineWidth: 2) }
                .frame(width: 10, height: 10)
                .position(geometry.point(now))
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
        if ranges.count == layout.markers.count && geometry.canPlaceLabels(ranges) && clearOfPrediction {
            ForEach(layout.markers, id: \.event.id) { marker in
                if let range = marker.segment {
                    napButton(marker.event, width: geometry.labelWidth(for: range))
                        .position(geometry.labelPosition(for: range))
                }
            }
            if let next = plan.nextNap, let prediction {
                forecastMarker(next).position(geometry.point(prediction))
            }
        } else {
            // Keep each event selectable when labels overlap or a sleep has no confirmed end.
            let buttons = HStack(spacing: 10) {
                ForEach(layout.markers, id: \.event.id) { marker in
                    napButton(marker.event, width: nil)
                }
                if let next = plan.nextNap, prediction != nil { forecastMarker(next) }
            }
            ViewThatFits(in: .horizontal) {
                buttons.fixedSize(horizontal: true, vertical: false)
                ScrollView(.horizontal) { buttons }
            }
            .frame(width: geometry.width, height: 44)
            .offset(y: -20)
        }
    }

    private func napButton(_ event: HomePlanPresentation.Event, width: CGFloat?) -> some View {
        let minutes = event.state == .active ? event.elapsed : event.minutes
        let duration = minutes.map(TimeFormat.minutes) ?? copy.startTime(event)
        return Button { onSelect(.event(event.id)) } label: {
            if let width {
                SleepOrbitLabel(text: duration, width: width)
            } else {
                Text(event.state == .review ? "\(copy.title(event)) · \(copy.state(event))" : duration)
                    .homeFont(12.5, weight: .semibold, relativeTo: .caption)
                    .foregroundStyle(HomeColor.accent)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
        }
        .modifier(eventAccessibility(event, interval: true))
    }

    @ViewBuilder private var focus: some View {
        if let item = plan.prediction(for: selection), let estimate = item.estimate {
            HomeForecastFocus(copy: copy, event: item, estimate: estimate, showAwake: showAwake,
                              restoreEstimate: { showAwake = false })
        } else if plan.isMissingNightContext(selection), let routine = plan.usualBedtime {
            VStack(spacing: 4) {
                Text("USUAL BEDTIME").homeFont(11, weight: .bold).foregroundStyle(HomeColor.accent)
                Text(copy.format.dashboardTime(routine)).homeFont(31, weight: .bold)
                    .lineLimit(1).minimumScaleFactor(0.65).accessibilityIdentifier("home.plan.focus.value")
                Text("From your routine").homeFont(12).foregroundStyle(HomeColor.muted)
            }.frame(maxWidth: .infinity)
        } else if let event = plan.event(for: selection), event.state == .active, let elapsed = event.elapsed {
            SleepOrbitSummary(caption: "Elapsed") {
                HomeDuration(TimeFormat.minutes(elapsed), number: 36, unit: 20)
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .accessibilityIdentifier("home.plan.focus.value")
            }
        } else {
            observationFocus
        }
    }

    private var observationFocus: some View {
        let content = copy.focus(selection)
        let isSummary = selection == .summary && !plan.isEmptyDay && plan.overview.recordedMinutes != nil
        let daytimeOnly = plan.overview.nightMinutes == nil && plan.overview.napCount > 0
        let caption = isSummary ? (daytimeOnly ? "Daytime sleep only" : "Recorded sleep") : content.title
        return VStack(spacing: 3) {
            SleepOrbitSummary(caption: caption) {
                focusValue(content.value)
                    .accessibilityIdentifier("home.plan.focus.value")
            }
            if !isSummary {
                Text(content.detail).homeFont(12, weight: selection.isAwakeWindow ? .semibold : .regular, relativeTo: .footnote)
                    .foregroundStyle(selection.isAwakeWindow ? HomeColor.warm : HomeColor.muted)
            }
        }
        .multilineTextAlignment(isSummary ? .leading : .center)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.plan.focus")
        .accessibilitySortPriority(-1)
        .contentShape(Rectangle())
        .onTapGesture { if selection.isAwakeWindow { onSelect(nil) } }
        .allowsHitTesting(selection.isAwakeWindow)
    }

    @ViewBuilder private func focusValue(_ value: HomePlanCopy.FocusValue) -> some View {
        switch value {
        case .duration(let minutes):
            HistoryAmount(minutes: minutes).accessibilityAddTraits(.isStaticText)
        case .time(let time):
            Text(time).homeFont(37, weight: .semibold).lineLimit(1).minimumScaleFactor(0.55)
        case .status(let status):
            Text(status).homeFont(18, weight: .semibold).lineLimit(2).minimumScaleFactor(0.75)
        case .unconfirmedDuration:
            Text("—").homeFont(18).foregroundStyle(HomeColor.empty)
                .accessibilityLabel(Text("Duration unconfirmed"))
        }
    }

    private func endpoint(_ event: HomePlanPresentation.Event) -> some View {
        let sun = event.kind == .wake
        let canAdd = plan.recordingAction(forEndpoint: event) != nil
        let placeholder = sun ? (canAdd ? "Add wake" : "Wake") : (canAdd ? "Add bedtime" : "Bedtime")
        let time = event.recordID == nil ? nil : event.start.map(copy.format.dashboardTime)
        return Button { openEndpoint(event) } label: {
            VStack(spacing: 0) {
                endpointIcon(event, size: 50)
                Text(time ?? placeholder)
                    .homeFont(12.5, weight: .semibold, relativeTo: .footnote)
                    .foregroundStyle(HomeColor.accent)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: dynamicType >= .xxLarge ? .infinity : 81)
            .contentShape(Rectangle())
        }
        .modifier(eventAccessibility(event, interval: !sun))
    }

    private func endpointIcon(_ event: HomePlanPresentation.Event, size: CGFloat) -> some View {
        let name = event.kind == .wake ? "HomeWake" : "HomeBedtime"
        let missing = event.recordID == nil
        return Image(missing ? name + "Missing" : name).resizable().scaledToFit()
            .frame(width: size, height: size)
            .opacity(missing ? (scheme == .dark ? 0.60 : 0.70) : 1)
            .accessibilityHidden(true)
    }

    private func openEndpoint(_ event: HomePlanPresentation.Event) {
        if let action = plan.recordingAction(forEndpoint: event) { onAction(action) }
        else { onSelect(.event(event.id)) }
    }

    private func forecastMarker(_ event: HomePlanPresentation.Event) -> some View {
        Button {
            showAwake = false
            onSelect(plan.prediction(for: plan.defaultSelection)?.id == event.id ? nil : .event(event.id))
        } label: {
            forecastSymbol(selected: isSelected(event))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(eventAccessibility(event, interval: false))
    }

    private func forecastSymbol(selected: Bool) -> some View {
        Image(systemName: "moon.stars")
            .homeFont(13, weight: .semibold, relativeTo: .caption)
            .foregroundStyle(HomeColor.accent)
            .frame(width: 27, height: 27)
            .background(selected ? HomeColor.inset : HomeColor.card, in: Circle())
            .overlay { Circle().strokeBorder(HomeColor.accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 3])) }
            .opacity(selected ? 1 : 0.75)
    }

    private func isSelected(_ event: HomePlanPresentation.Event) -> Bool {
        if event.state == .expected {
            return !showAwake && plan.prediction(for: selection)?.id == event.id
        }
        return selection == .event(event.id)
    }

    private func flowEvent(_ event: HomePlanPresentation.Event) -> some View {
        let selected = isSelected(event)
        let time = copy.interval(event)
        let status = copy.state(event)
        return Button { openEndpoint(event) } label: {
            HStack(spacing: 9) {
                switch event.kind {
                case .wake, .night: endpointIcon(event, size: 44)
                case .nap:
                    if event.state == .expected { forecastSymbol(selected: selected).frame(width: 44) }
                    else {
                        Capsule().fill(HomeColor.ribbon).frame(width: 26, height: 8).frame(width: 44)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(copy.title(event)).homeFont(13, weight: .semibold, relativeTo: .subheadline)
                    Text(time).homeFont(12, weight: .medium, relativeTo: .footnote)
                        .monospacedDigit()
                        .foregroundStyle(selected ? HomeColor.accent : HomeColor.value)
                    if status != time {
                        Text(status).homeFont(12, relativeTo: .footnote)
                            .foregroundStyle(HomeColor.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            .background(selected ? HomeColor.inset : .clear, in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(HomeColor.ink)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(eventAccessibility(event, interval: true))
    }

    private func eventAccessibility(_ event: HomePlanPresentation.Event, interval: Bool) -> HomeEventAccessibility {
        let priority = plan.events.firstIndex { $0.id == event.id }.map { Double(plan.events.count - $0) } ?? 0
        let time = interval ? copy.interval(event) : copy.startTime(event)
        let status = copy.state(event)
        var label = time == status ? String(localized: "\(copy.title(event)), \(time)")
            : String(localized: "\(copy.title(event)), \(time), \(status)")
        if event.kind == .night && event.state == .expected {
            label = "Add bedtime, not recorded. " + label
        }
        let hint: LocalizedStringKey?
        switch plan.recordingAction(forEndpoint: event) {
        case .recordWake, .confirmWake: hint = "Opens the morning wake editor"
        case .recordNight: hint = "Opens the night sleep editor"
        default: hint = nil
        }
        return HomeEventAccessibility(label: label, selected: isSelected(event), priority: priority,
                                      identifier: "home.plan.event.\(event.id)", hint: hint)
    }
}

private struct HomeEventAccessibility: ViewModifier {
    let label: String
    let selected: Bool
    let priority: Double
    let identifier: String
    let hint: LocalizedStringKey?

    func body(content: Content) -> some View {
        content
            .accessibilityLabel(Text(label))
            .accessibilityHint(Text(hint ?? ""))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilitySortPriority(priority)
            .accessibilityIdentifier(identifier)
    }
}
