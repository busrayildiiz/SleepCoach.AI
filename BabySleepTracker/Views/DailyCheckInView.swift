import SwiftUI

struct DailyCheckInInvitation: View {
    let day: Date
    let calendar: Calendar
    let hasNaps: Bool
    @State private var session: CheckInSession?
    @State private var failed = false
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        let saved = try? CheckInSession(day: day, calendar: calendar, store: .shared).saved
        Button {
            do {
                guard calendar.startOfDay(for: Date()) == day else { throw SecureStorageFailure.staleOperation }
                session = try CheckInSession(day: day, calendar: calendar, store: .shared)
            } catch { failed = true }
        } label: {
            HStack(spacing: 11) {
                HistoryArt("TodaySleepBedtimeRoutine", 49)
                VStack(alignment: .leading, spacing: 4) {
                    Text(saved?.guidance == nil ? "How was sleep today?" : "Today’s check-in")
                        .homeFont(16, weight: .semibold).foregroundStyle(HomeColor.heading)
                    if let saved, let note = saved.guidance {
                        Text(note).homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.ink).lineLimit(3)
                        Text("Saved · \(saved.answers.count) of \(saved.questions.count) answered · Edit")
                            .homeFont(12, weight: .semibold).foregroundStyle(HomeColor.accent)
                    } else {
                        Text("Give Coach more context · \(DailySleepCheckIn.Question.daily.count) optional questions")
                            .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(HomeColor.accent)
                    .frame(width: 31, height: 31).background(HomeColor.card, in: Circle()).accessibilityHidden(true)
            }
            .padding(14)
            .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(HomeColor.ribbon.opacity(0.32)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityFocused($focused)
        .accessibilityIdentifier("history.checkIn")
        .fullScreenCover(item: $session, onDismiss: { focused = true }) { initial in
            DailyCheckInView(session: initial, hasNaps: hasNaps)
        }
        .alert("Check-in unavailable", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: { Text("Reopen today in History and try again.") }
    }
}

private extension DailySleepCheckIn.Question {
    var art: String {
        switch self {
        case .settling: return "TodaySleepNapActive"
        case .feeding: return "TodayPlanWakeTime"
        case .closeness: return "TodaySleepNightActive"
        case .practice: return "HomeAICoach"
        case .outcome: return "TodaySleepNapCompleted"
        case .cues: return "TodayPlanWakeTime"
        case .routine: return "TodaySleepBedtimeRoutine"
        case .waking: return "TodaySleepLikelyNext"
        case .mood: return "TodaySleepMorningConfirmed"
        case .ending: return "TodaySleepNapCompleted"
        }
    }
}

private struct DailyCheckInView: View {
    typealias Question = DailySleepCheckIn.Question
    let session: CheckInSession
    let hasNaps: Bool
    @State private var flow: CheckInFlow
    @State private var confirmingClose = false
    @State private var confirmingDelete = false
    @State private var error: String?
    @State private var pending: DailySleepCheckIn.Answer?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @AccessibilityFocusState private var promptFocused: Bool

    init(session: CheckInSession, hasNaps: Bool) {
        self.hasNaps = hasNaps
        self.session = session
        _flow = State(initialValue: CheckInFlow(session.saved))
    }

    private var count: Int { flow.questions.count }
    private var changed: Bool { flow.original != flow.draft }
    private var hasSaved: Bool { !flow.original.answers.isEmpty }

    var body: some View {
        VStack(spacing: 8) {
            header
            ScrollView {
                VStack(spacing: 16) {
                    if let question = flow.question { page(question) }
                    else { review }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .frame(maxWidth: 520).frame(maxWidth: .infinity)
            }
            .disabled(pending != nil)
            .id(flow.index)
            .accessibilityIdentifier("checkIn.scroll")
            if flow.question == nil { footer }
        }
        .background {
            ZStack {
                HomeColor.stage
                RadialGradient(colors: [HomeColor.ribbon.opacity(0.17), .clear],
                               center: .init(x: 0.5, y: 0.24), startRadius: 8, endRadius: 245)
            }.ignoresSafeArea()
        }
        .foregroundStyle(HomeColor.ink)
        .buttonStyle(.plain)
        .tint(HomeColor.accent)
        .interactiveDismissDisabled()
        .accessibilityAction(.escape, close)
        .task(id: pending) {
            guard let choice = pending else { return }
            do { try await Task.sleep(nanoseconds: 220_000_000) } catch { return }
            guard !Task.isCancelled else { return }
            pending = nil
            advance(choice)
        }
        .confirmationDialog("Discard changes?", isPresented: $confirmingClose, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep answering", role: .cancel) {}
        }
        .confirmationDialog("Delete today’s check-in?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete check-in", role: .destructive) { save(.init()) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Couldn’t save check-in", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
        .onReceive(NotificationCenter.default.publisher(for: .secureDataStoreDidChange)) { _ in
            if session.generation != SecureDataStore.shared.generation || !SecureDataStore.shared.isAvailable {
                dismiss()
            }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 44).background(HomeColor.card, in: Circle())
                }.accessibilityLabel("Close").accessibilityIdentifier("checkIn.close")
                Text("Daily check-in").homeFont(17, weight: .semibold)
                    .frame(maxWidth: .infinity, alignment: .center)
                if flow.question != nil {
                    Text("\(flow.index + 1) / \(count)").monospacedDigit().homeFont(15, weight: .semibold)
                        .foregroundStyle(HomeColor.accent).fixedSize()
                        .accessibilityLabel("Question \(flow.index + 1) of \(count)")
                } else { Color.clear.frame(width: 44, height: 1) }
            }
            if flow.question != nil {
                HStack(spacing: 6) {
                    ForEach(0..<count, id: \.self) { i in
                        Capsule().fill(i <= flow.index ? HomeColor.primary : HomeColor.track).frame(height: 5)
                    }
                }.accessibilityHidden(true)
            }
        }.padding(.horizontal, 20).padding(.top, 8).disabled(pending != nil)
    }

    @ViewBuilder private func page(_ question: Question) -> some View {
        VStack(spacing: 10) {
            HistoryArt(question.art, type.isAccessibilitySize ? 70 : 114)
            Text(question.label.uppercased()).tracking(1.3).homeFont(12, weight: .semibold, relativeTo: .caption)
                .foregroundStyle(HomeColor.accent)
            Text(question.prompt).homeFont(26, weight: .bold, relativeTo: .title2)
                .foregroundStyle(HomeColor.heading).accessibilityAddTraits(.isHeader)
                .accessibilityFocused($promptFocused)
            Text(question.hint).homeFont(15, relativeTo: .subheadline).foregroundStyle(HomeColor.muted)
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .onAppear { promptFocused = true }
        VStack(spacing: 10) {
            ForEach(question.options, id: \.self) { choice in
                option(choice, selected: (pending ?? flow.draft.answers[question]) == choice)
            }
        }.padding(.top, 6)
        HStack {
            if flow.index > 0 || flow.isEditing {
                Button { flow.back() } label: {
                    Label(flow.isEditing ? "Review" : "Back", systemImage: "chevron.left")
                        .frame(minHeight: 44)
                }.accessibilityIdentifier("checkIn.back")
            }
            Spacer()
            Button("Skip") { advance(nil) }
                .frame(minHeight: 44).accessibilityIdentifier("checkIn.skip")
                .accessibilityHint("Leaves this question unanswered")
        }.homeFont(15, weight: .semibold).foregroundStyle(HomeColor.accent)
        if flow.canSkipNaps && !hasNaps {
            Button("No naps yet · Skip nap questions") { flow.skipNaps() }
                .homeFont(14, weight: .medium).foregroundStyle(HomeColor.accent).frame(minHeight: 44)
                .accessibilityIdentifier("checkIn.skipNaps")
        }
    }

    private func option(_ answer: DailySleepCheckIn.Answer, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 19)
        return Button {
            guard pending == nil else { return }
            pending = answer
        } label: {
            HStack(spacing: 12) {
                Text(answer.title).homeFont(16, weight: .medium)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? HomeColor.accent : HomeColor.ribbon)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 18).padding(.vertical, 12).frame(minHeight: 56)
            .background(selected ? HomeColor.inset : HomeColor.card, in: shape)
            .overlay(shape.strokeBorder(selected ? HomeColor.accent : HomeColor.line, lineWidth: selected ? 1.6 : 1))
            .contentShape(shape)
        }
        .accessibilityIdentifier("checkIn.answer." + answer.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Selects and continues")
    }

    @ViewBuilder private var review: some View {
        Text("Your day at a glance").homeFont(24, weight: .bold, relativeTo: .title2)
            .accessibilityAddTraits(.isHeader).accessibilityFocused($promptFocused)
            .onAppear { promptFocused = true }
        if let note = flow.draft.guidance {
            HStack(alignment: .top, spacing: 10) {
                HomeArt.coach.image(size: 39)
                Text(note).homeFont(14).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.padding(14).background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 20))
        }
        VStack(spacing: 0) {
            ForEach(flow.questions, id: \.self) { item in
                if item != .settling { Divider() }
                Button { flow.edit(item) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.label).homeFont(13).foregroundStyle(HomeColor.muted)
                            Text(flow.draft.answers[item]?.title ?? "Skipped").homeFont(15, weight: .semibold)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "pencil").foregroundStyle(HomeColor.accent).accessibilityHidden(true)
                    }.padding(.vertical, 10).frame(minHeight: 48).contentShape(Rectangle())
                }.accessibilityIdentifier("checkIn.edit." + item.rawValue).accessibilityHint("Edit answer")
            }
        }
        .padding(.horizontal, 16).modifier(HomeCardSurface())
        Text("Your answers stay on this device and add context to Coach. They won’t change your sleep records.")
            .homeFont(13).foregroundStyle(HomeColor.muted).multilineTextAlignment(.center)
        if hasSaved {
            Button("Delete check-in", role: .destructive) { confirmingDelete = true }
                .frame(minHeight: 44).accessibilityIdentifier("checkIn.delete")
        }
    }

    private var footer: some View {
        Button(changed ? (flow.draft.answers.isEmpty ? "Remove answers" : "Save check-in") : "Done") {
            if !changed { dismiss() }
            else if flow.draft.answers.isEmpty { confirmingDelete = true }
            else { save(flow.draft) }
        }
        .buttonStyle(HomeActionStyle(primary: true, minHeight: 50))
        .padding(.horizontal, 20).padding(.bottom, 8)
        .accessibilityIdentifier("checkIn.save")
    }

    private func advance(_ answer: DailySleepCheckIn.Answer?) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { flow.answer(answer) }
    }

    private func close() {
        if changed { confirmingClose = true } else { dismiss() }
    }

    private func save(_ answers: DailySleepCheckIn) {
        do {
            try session.save(answers, now: Date(), calendar: .current, store: .shared)
            dismiss()
        } catch {
            self.error = (error as? SecureStorageFailure)?.message ?? "Try again."
        }
    }
}
