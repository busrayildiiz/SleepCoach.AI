import SwiftUI

struct HomeCoachDestination: Identifiable {
    let id = UUID()
    let request: ScopedSleepGuidance.Request
    let title: String
    let subtitle: String
}

struct HomeCoachSheet: View {
    let destination: HomeCoachDestination
    @ObservedObject var orchestrator: SleepCoachOrchestrator
    let refresh: () -> ScopedSleepGuidance.Request?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType
    @AccessibilityFocusState private var titleFocused: Bool
    @State private var result: ScopedSleepGuidance.Result?
    @State private var retry = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(destination.title)
                        .homeFont(20, weight: .semibold, relativeTo: .title3)
                        .foregroundStyle(HomeColor.heading)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($titleFocused)
                    Spacer(minLength: 8)
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .homeFont(14, weight: .semibold)
                            .frame(width: 44, height: 44)
                            .background(HomeColor.inset, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("home.coach.close")
                }
                Text(destination.subtitle)
                    .homeFont(12, relativeTo: .footnote)
                    .foregroundStyle(HomeColor.muted)
                content
                Button("Done") { dismiss() }
                    .buttonStyle(HomeActionStyle(primary: true))
                    .padding(.top, 4)
            }
            .foregroundStyle(HomeColor.ink)
            .padding(16)
            .background(HomeColor.card, in: RoundedRectangle(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(HomeColor.line).allowsHitTesting(false) }
            .padding(.horizontal, 12)
            .padding(.vertical, 22)
        }
        .background(HomeColor.stage.ignoresSafeArea())
        .presentationDetents(dynamicType.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("home.coach.sheet")
        .onAppear { titleFocused = true }
        .task(id: retry) { @MainActor in
            result = nil
            guard let request = retry == 0 ? destination.request : refresh(),
                  request.key.profile == destination.request.key.profile,
                  request.key.day == destination.request.key.day,
                  request.key.scope == destination.request.key.scope else {
                result = .stale
                return
            }
            let response = await orchestrator.scopedGuidance(for: request)
            guard !Task.isCancelled else { return }
            result = response
        }
    }

    @ViewBuilder private var content: some View {
        switch result {
        case .none:
            HStack(spacing: 8) {
                ProgressView().tint(HomeColor.accent)
                Text("Reviewing your records…")
            }
            .homeFont(13, relativeTo: .subheadline)
        case .guidance(let interpretation, let nextStep):
            paragraph("What the records show", interpretation)
            paragraph("Your next step", nextStep)
        case .insufficient(let explanation):
            paragraph("More information needed", explanation)
        case .unavailable:
            paragraph("Guidance unavailable", String(localized: "The app couldn’t read the saved records. Try again when they are available."))
            Button("Try again") { retry += 1 }.buttonStyle(HomeActionStyle())
        case .stale:
            paragraph("Records changed", String(localized: "Refresh to review the latest information for this selection."))
            Button("Refresh guidance") { retry += 1 }.buttonStyle(HomeActionStyle())
        }
    }

    private func paragraph(_ heading: LocalizedStringKey, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(heading)
                .homeFont(13, weight: .semibold, relativeTo: .subheadline)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .homeFont(13, relativeTo: .subheadline)
                .foregroundStyle(HomeColor.muted)
                .lineSpacing(4)
        }
        .accessibilityIdentifier("home.coach.paragraph")
    }
}

struct HomePlanUpdate: Identifiable {
    struct Item: Identifiable {
        enum Status { case changed, failed }
        let title: String
        let status: Status
        let detail: String
        var id: String { title }

        var label: LocalizedStringKey {
            switch status {
            case .changed: return "Updated"
            case .failed: return "Unavailable"
            }
        }
    }

    let id: UUID
    let days: [Date]
    let calendar: Calendar
    let centered: Bool
    var results: [Item]? = nil
    var failed: Bool { results?.contains { $0.status == .failed } == true }
}

extension View {
    func homePlanUpdate(_ update: HomePlanUpdate?, onDismiss: @escaping () -> Void,
                        onRetry: @escaping () -> Void) -> some View {
        allowsHitTesting(update == nil)
            .accessibilityHidden(update != nil)
            .overlay {
                if let update {
                    ZStack {
                        HomeColor.scrim.ignoresSafeArea().accessibilityHidden(true)
                        HomePlanUpdatePanel(update: update, onDismiss: onDismiss, onRetry: onRetry)
                            .id(update.id)
                    }
                }
            }
    }
}

struct HomePlanUpdatePanel: View {
    let update: HomePlanUpdate
    let onDismiss: () -> Void
    let onRetry: () -> Void
    @Environment(\.locale) private var locale
    @AccessibilityFocusState private var headerFocused: Bool

    private var dates: String {
        let format = HomeDateFormat(calendar: update.calendar, locale: locale)
        return update.days.map(format.day).formatted(.list(type: .and))
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            panel.fixedSize(horizontal: false, vertical: true)
            ScrollView { panel.padding(.vertical, 8) }
        }
        .frame(maxWidth: 420)
        .padding(16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.update")
        .accessibilityAction(.escape) { onDismiss() }
        .onAppear { headerFocused = true }
        .onChange(of: update.results != nil) { finished in
            if finished {
                UIAccessibility.post(notification: .announcement,
                    argument: update.failed ? String(localized: "Plan refresh unavailable") : String(localized: "Sleep record updated"))
            }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(update.results == nil ? "Updating your plan" : (update.failed ? "Plan refresh unavailable" : "Record updated"))
                    .homeFont(20, weight: .semibold, relativeTo: .title3)
                    .foregroundStyle(HomeColor.heading)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("home.update.status")
                    .accessibilityFocused($headerFocused)
                Spacer(minLength: 8)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .homeFont(13, weight: .semibold)
                        .frame(width: 44, height: 44)
                        .background(HomeColor.inset, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close update")
                .accessibilityIdentifier("home.update.close")
            }
            Text("Saved · \(dates)")
                .homeFont(11, relativeTo: .caption)
                .foregroundStyle(HomeColor.muted)
            if let results = update.results {
                ForEach(results) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        (Text(item.title).fontWeight(.semibold) + Text(" · ") + Text(item.label))
                            .homeFont(12, relativeTo: .footnote)
                        Text(item.detail)
                            .homeFont(11, relativeTo: .caption)
                            .foregroundStyle(HomeColor.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
                if update.failed { Button("Retry refresh", action: onRetry).buttonStyle(HomeActionStyle()) }
                Button("Done", action: onDismiss)
                    .buttonStyle(HomeActionStyle())
                    .accessibilityIdentifier("home.update.done")
            } else {
                HStack(spacing: 8) {
                    ProgressView().tint(HomeColor.accent)
                    Text("Recalculating sleep totals and estimates")
                        .homeFont(12, relativeTo: .footnote)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .foregroundStyle(HomeColor.ink)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HomeColor.card, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(HomeColor.line).allowsHitTesting(false) }
        .shadow(color: HomeColor.shadow, radius: 12, y: 5)
    }
}
