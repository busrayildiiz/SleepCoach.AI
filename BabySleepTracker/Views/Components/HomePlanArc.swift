import SwiftUI

struct HomePlanArc: View {
    let plan: HomePlanPresentation
    let selection: HomePlanPresentation.Selection
    let copy: HomePlanCopy
    let onSelect: (String) -> Void
    let onAction: (HomePlanPresentation.Action) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicType

    private var usesShortArc: Bool { plan.isEmptyDay && dynamicType.isAccessibilitySize }
    private var arcHeight: CGFloat { usesShortArc ? 54 : 98 }
    private let endpointRadius: CGFloat = 23

    var body: some View {
        let layout = HomePlanArcLayout(plan: plan)
        let hasWindow = layout.markers.contains { $0.event.state == .expected }
        let prediction = plan.nextNap.flatMap { event -> Double? in
            guard event.estimate?.window == nil, let start = event.start else { return nil }
            return layout.fraction(at: start)
        }.flatMap { (0.08...0.92).contains($0) ? $0 : nil }
        Group {
            if dynamicType.isAccessibilitySize && !plan.isEmptyDay {
                accessibleEvents(layout, prediction: prediction)
            } else {
                VStack(spacing: 0) {
                    HomeArcLabels(times: layout.markers.map(\.center)) {
                        ForEach(layout.markers, id: \.event.id) { marker in napLabel(marker.event) }
                    }
                    orbit(layout, prediction: prediction)
                    endpointCaptions
                    if usesShortArc {
                        HomePlanFocus(copy: copy, selection: selection).padding(.top, 8)
                    }
                    if plan.isEmptyHistoricalDay {
                        Text("Tap an icon to add its record")
                            .homeFont(11, relativeTo: .caption)
                            .foregroundStyle(HomeColor.muted)
                            .multilineTextAlignment(.center)
                            .padding(.top, 6)
                    }
                    if let next = plan.nextNap, prediction == nil, !hasWindow { flowEvent(next) }
                    if layout.usesEventOrder {
                        orderCaption
                    } else if layout.domain == nil && !plan.isEmptyDay {
                        Text(plan.wake.start == nil ? "A recorded morning wake is needed for the time scale."
                             : "The time scale is pending a valid bedtime.")
                            .homeFont(11, relativeTo: .caption)
                            .foregroundStyle(HomeColor.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 8)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.plan.arc")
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

    private func orbit(_ layout: HomePlanArcLayout, prediction: Double?) -> some View {
        ZStack(alignment: .top) {
            GeometryReader { geometry in
                let curve = HomeArcCurve(width: geometry.size.width, endpointInset: endpointRadius, height: arcHeight)
                track(curve, layout: layout, prediction: prediction)
                if let next = plan.nextNap, let prediction {
                    forecastMarker(next)
                        .position(curve.point(at: prediction))
                }
            }
            .frame(height: arcHeight + 22)

            if !usesShortArc {
                HomePlanFocus(copy: copy, selection: selection)
                    .padding(.horizontal, 50)
                    .padding(.top, 44)
                    .padding(.bottom, 4)
                    .accessibilitySortPriority(-1)
                    .allowsHitTesting(false)
            }

            HStack {
                endpointIcon(plan.wake)
                Spacer(minLength: 0)
                endpointIcon(plan.bedtime)
            }
            .padding(.horizontal, 1)
            .padding(.top, arcHeight - 22)
        }
    }

    @ViewBuilder
    private func track(_ curve: HomeArcCurve, layout: HomePlanArcLayout, prediction: Double?) -> some View {
        let solid = layout.domain != nil || layout.usesEventOrder || plan.isEmptyHistoricalDay
        ZStack {
            curve.path(from: 0, to: 1)
                .stroke(HomeColor.track, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: solid ? [] : [3, 5]))
            ForEach(layout.markers, id: \.event.id) { marker in
                if let segment = marker.segment {
                    let path = curve.path(from: segment.lowerBound, to: segment.upperBound)
                    if marker.event.state == .expected {
                        path.stroke(HomeColor.accent.opacity(0.18), style: StrokeStyle(lineWidth: 14, lineCap: .round))
                        path.stroke(HomeColor.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [3, 4]))
                        ForEach([segment.lowerBound, segment.upperBound], id: \.self) { edge in
                            Circle().fill(HomeColor.accent).frame(width: 6, height: 6)
                                .position(curve.point(at: edge))
                        }
                    } else {
                        path.stroke(HomeColor.ribbon, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    }
                }
            }
            if !plan.isHistorical, plan.assessment.active == nil, plan.assessment.anchor != nil,
               let now = layout.fraction(at: plan.now), (0.04...0.96).contains(now),
               prediction.map({ abs($0 - now) > 0.06 }) ?? true {
                Circle()
                    .fill(HomeColor.accent)
                    .overlay { Circle().strokeBorder(HomeColor.card, lineWidth: 2) }
                    .frame(width: 10, height: 10)
                    .position(curve.point(at: now))
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private var endpointCaptions: some View {
        HStack(alignment: .top) {
            endpointCaption(plan.wake, alignment: .leading)
            Spacer(minLength: 8)
            endpointCaption(plan.bedtime, alignment: .trailing)
        }
        .padding(.top, 2)
        .accessibilityHidden(true)
    }

    private func endpointIcon(_ event: HomePlanPresentation.Event) -> some View {
        Button { openEndpoint(event) } label: {
            endpointArt(event).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(eventAccessibility(event, interval: event.kind != .wake))
    }

    @ViewBuilder
    private func endpointArt(_ event: HomePlanPresentation.Event) -> some View {
        let selected = selection == .event(event.id)
        if event.kind == .wake {
            HomeArt.morningWake.image(size: 44)
                .opacity(event.recordID == nil && !selected ? 0.65 : 1)
        } else if event.state == .missing && plan.hasIncompleteNight {
            HomeArt.bedtimePlanned.image(size: 44)
                .mask { HomeArt.bedtime.image(size: 44) }
                .opacity(0.58)
        } else if event.state == .missing {
            HomeArt.bedtime.image(size: 44).opacity(0.55)
        } else {
            HomeArt.bedtime.image(size: 44)
                .opacity(event.recordID == nil && !selected ? (event.state == .expected ? 0.72 : 0.55) : 1)
                .overlay {
                    if event.recordID == nil && !plan.isEmptyHistoricalDay {
                        Circle().strokeBorder(HomeColor.accent.opacity(selected ? 1 : 0.65),
                                              style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 3]))
                            .padding(1)
                    }
                }
        }
    }

    private func endpointCaption(_ event: HomePlanPresentation.Event, alignment: HorizontalAlignment) -> some View {
        let time = copy.startTime(event)
        let status = copy.state(event)
        return Button { openEndpoint(event) } label: {
            VStack(alignment: alignment, spacing: 3) {
                Text(copy.title(event))
                    .homeFont(11, relativeTo: .caption)
                    .foregroundStyle(event.kind == .wake && !plan.isEmptyHistoricalDay ? HomeColor.warm : HomeColor.muted)
                eventTime(time, event: event)
                if status != time {
                    Text(status)
                        .homeFont(12, relativeTo: .footnote)
                        .foregroundStyle(status == String(localized: "Tap to add") ? HomeColor.accent : HomeColor.muted)
                }
            }
            .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 44, alignment: .top)
            .frame(maxWidth: plan.isEmptyDay ? .infinity : 116, alignment: alignment == .leading ? .leading : .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func openEndpoint(_ event: HomePlanPresentation.Event) {
        if let action = plan.recordingAction(forEndpoint: event) { onAction(action) }
        else { onSelect(event.id) }
    }

    private func napLabel(_ event: HomePlanPresentation.Event) -> some View {
        let selected = selection == .event(event.id)
        return Button { onSelect(event.id) } label: {
            VStack(spacing: 3) {
                HStack(spacing: 3) {
                    if event.state == .expected {
                        Image(systemName: "moon.fill").foregroundStyle(HomeColor.accent)
                    }
                    Text(copy.title(event))
                    if event.verified && event.state == .recorded {
                        Image(systemName: "checkmark")
                            .homeFont(11, weight: .bold, relativeTo: .caption)
                            .foregroundStyle(HomeColor.live)
                            .accessibilityHidden(true)
                    } else if event.state == .active {
                        Text("· Live")
                    }
                }
                .homeFont(11, relativeTo: .caption)
                .foregroundStyle(HomeColor.muted)
                eventTime(copy.interval(event), event: event)
                if event.state == .review || (event.state == .active && event.elapsed == nil) {
                    Text("End unconfirmed")
                        .homeFont(11, relativeTo: .caption)
                        .foregroundStyle(HomeColor.muted)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.vertical, 3)
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity)
            .background(selected || event.state == .expected ? HomeColor.inset : .clear, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(eventAccessibility(event, interval: true))
    }

    private func forecastMarker(_ event: HomePlanPresentation.Event) -> some View {
        Button { onSelect(event.id) } label: {
            forecastSymbol(selected: selection == .event(event.id))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(eventAccessibility(event, interval: false))
    }

    private func forecastSymbol(selected: Bool) -> some View {
        Image(systemName: "moon")
            .homeFont(13, weight: .semibold, relativeTo: .caption)
            .foregroundStyle(HomeColor.accent)
            .frame(width: 27, height: 27)
            .background(selected ? HomeColor.inset : HomeColor.card, in: Circle())
            .overlay { Circle().strokeBorder(HomeColor.accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 3])) }
            .opacity(selected ? 1 : 0.75)
    }

    private func accessibleEvents(_ layout: HomePlanArcLayout, prediction: Double?) -> some View {
        VStack(spacing: 6) {
            if layout.domain != nil || layout.usesEventOrder {
                GeometryReader { geometry in
                    track(HomeArcCurve(width: geometry.size.width, endpointInset: endpointRadius, height: 50),
                          layout: layout, prediction: prediction)
                }
                .frame(height: 56)
            }
            ForEach(plan.events) { event in flowEvent(event) }
            HomePlanFocus(copy: copy, selection: selection).padding(.top, 8)
            if layout.usesEventOrder { orderCaption }
        }
    }

    private func flowEvent(_ event: HomePlanPresentation.Event) -> some View {
        let selected = selection == .event(event.id)
        let time = copy.interval(event)
        let status = copy.state(event)
        return Button { openEndpoint(event) } label: {
            HStack(spacing: 9) {
                switch event.kind {
                case .wake, .night: endpointArt(event)
                case .nap:
                    if event.state == .expected { forecastSymbol(selected: selected).frame(width: 44) }
                    else if event.verified && event.state == .recorded {
                        Image(systemName: "checkmark")
                            .homeFont(11, weight: .bold, relativeTo: .caption)
                            .foregroundStyle(HomeColor.live)
                            .frame(width: 44)
                    } else {
                        Capsule().fill(HomeColor.ribbon).frame(width: 26, height: 8).frame(width: 44)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(copy.title(event)).homeFont(13, weight: .semibold, relativeTo: .subheadline)
                    eventTime(time, event: event)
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

    private func eventTime(_ time: String, event: HomePlanPresentation.Event) -> some View {
        let hasTime = event.start != nil
        let isEndpointTime = event.kind != .nap && (hasTime || plan.isEmptyDay)
        let color = selection == .event(event.id) ? HomeColor.accent : HomeColor.value
        return Text(time)
            .homeFont(isEndpointTime ? 15 : 12, weight: hasTime || (isEndpointTime && plan.isEmptyToday) ? .medium : .regular,
                      relativeTo: isEndpointTime ? .subheadline : .footnote)
            .monospacedDigit()
            .foregroundStyle(hasTime ? color : HomeColor.empty)
    }

    private func eventAccessibility(_ event: HomePlanPresentation.Event, interval: Bool) -> HomeEventAccessibility {
        let priority = plan.events.firstIndex { $0.id == event.id }.map { Double(plan.events.count - $0) } ?? 0
        let time = interval ? copy.interval(event) : copy.startTime(event)
        let status = copy.state(event)
        let label = time == status ? String(localized: "\(copy.title(event)), \(time)")
            : String(localized: "\(copy.title(event)), \(time), \(status)")
        let hint: LocalizedStringKey?
        switch plan.recordingAction(forEndpoint: event) {
        case .recordWake, .confirmWake: hint = "Opens the morning wake editor"
        case .recordNight: hint = "Opens the night sleep editor"
        default: hint = nil
        }
        return HomeEventAccessibility(label: label, selected: selection == .event(event.id), priority: priority,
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

/// Sample the ellipse once and place timestamps by cumulative path length.
private struct HomeArcCurve {
    let samples: [CGPoint]
    let lengths: [CGFloat]

    init(width: CGFloat, endpointInset: CGFloat, height: CGFloat) {
        let width = width.isFinite ? max(0, width) : 0
        let height = height.isFinite ? max(0, height) : 0
        let horizontalRadius = max(0, width / 2 - endpointInset)
        let verticalRadius = max(0, height - 8)
        samples = (0...120).map { step in
            let angle = CGFloat(step) * .pi / 120
            return CGPoint(x: width / 2 - horizontalRadius * cos(angle), y: height - verticalRadius * sin(angle))
        }
        var lengths: [CGFloat] = [0]
        for (previous, next) in zip(samples, samples.dropFirst()) {
            lengths.append((lengths.last ?? 0) + hypot(next.x - previous.x, next.y - previous.y))
        }
        self.lengths = lengths
    }

    func point(at fraction: Double) -> CGPoint {
        let distance = CGFloat(min(1, max(0, fraction))) * (lengths.last ?? 0)
        guard let index = lengths.firstIndex(where: { $0 >= distance }), index > 0 else { return samples[0] }
        let length = lengths[index] - lengths[index - 1]
        let amount = length > 0 ? (distance - lengths[index - 1]) / length : 0
        let previous = samples[index - 1]
        let next = samples[index]
        return CGPoint(x: previous.x + (next.x - previous.x) * amount, y: previous.y + (next.y - previous.y) * amount)
    }

    func path(from start: Double, to end: Double) -> Path {
        let lower = min(1, max(0, start))
        let upper = min(1, max(0, end))
        return Path { path in
            guard lower < upper else { return }
            path.move(to: point(at: lower))
            let total = lengths.last ?? 0
            for (position, length) in zip(samples, lengths) where length > lower * total && length < upper * total {
                path.addLine(to: position)
            }
            path.addLine(to: point(at: upper))
        }
    }
}

private struct HomeArcLabels: Layout {
    let times: [Double?]
    private let gap: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 320
        return CGSize(width: width, height: slots(width: width, subviews: subviews).last?.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard bounds.width.isFinite, bounds.width >= 0, bounds.origin.x.isFinite, bounds.origin.y.isFinite else { return }
        for (view, slot) in zip(subviews, slots(width: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + slot.midX, y: bounds.minY + slot.minY),
                       anchor: .top, proposal: ProposedViewSize(width: slot.width, height: nil))
        }
    }

    private func slots(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let labelWidth = min(104, max(width, 0))
        let columns = max(1, Int((width + gap) / (labelWidth + gap)))
        let curve = HomeArcCurve(width: width, endpointInset: 23, height: 98)
        var result: [CGRect] = []
        var top: CGFloat = 0
        for start in stride(from: 0, to: subviews.count, by: columns) {
            let end = min(start + columns, subviews.count)
            let rowHeight = (start..<end).map {
                subviews[$0].sizeThatFits(ProposedViewSize(width: labelWidth, height: nil)).height
            }.max() ?? 0
            var nextX: CGFloat = 0
            for index in start..<end {
                let preferred = times[index].map { curve.point(at: $0).x - labelWidth / 2 }
                    ?? CGFloat(index - start) * (labelWidth + gap)
                let latest = width - labelWidth - CGFloat(end - index - 1) * (labelWidth + gap)
                let x = min(max(nextX, preferred), latest)
                result.append(CGRect(x: x, y: top, width: labelWidth, height: rowHeight))
                nextX = x + labelWidth + gap
            }
            top += rowHeight
        }
        return result
    }
}
