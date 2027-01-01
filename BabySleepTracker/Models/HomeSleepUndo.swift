import Foundation

/// A short-lived receipt for a Home action. The receipt never stores a draft's
/// creation capability or writes a previous collection back over the current one.
struct HomeSleepUndo {
    let parentID: UUID
    let recordID: UUID
    let breakStart: Date?
    let expires: Date
    var isBreak: Bool { breakStart != nil }

    private let captured: Date
    private let store: ObjectIdentifier
    private let generation: UUID?
    private let revision: Revision

    // Settling edits intentionally do not change an observation's persisted revision.
    // They still invalidate Undo, as do edits reverted to their original times.
    private struct Revision: Equatable {
        let observations: String
        let settling: [UUID: SettlingTime]

        init(_ snapshot: LearningEvidenceSnapshot) {
            var records = snapshot
            records.daytime = []
            observations = ObservationProvenance.digest(ScopedSleepGuidance.Request.revision(records))
            settling = records.sleeps.reduce(into: [:]) { values, item in
                values[item.record.id] = item.record.settling
            }
        }
    }

    /// Call immediately after the corresponding recording command succeeds, with
    /// its actual submitted value and the ongoing parent from the original draft.
    static func capture(_ record: SleepRecord, previous: SleepRecord, now: Date,
                        persistence: SleepRecordPersistence) -> HomeSleepUndo? {
        ObservationStorage.lock.lock()
        defer { ObservationStorage.lock.unlock() }
        let defaults = persistence.defaults
        let generation = defaults.generationToken
        guard previous.isOngoing, previous.parentNapID == nil, record.recordingDraft,
              let end = record.completedEnd(at: now), now.timeIntervalSinceReferenceDate.isFinite,
              let snapshot = currentSnapshot(defaults, generation: generation),
              let saved = snapshot.sleeps.first(where: { $0.record.id == record.id })?.record,
              saved.persistedRevision != nil, saved.settling == record.settling,
              ObservationProvenance.sleepIdentity(saved) == ObservationProvenance.sleepIdentity(record)
        else { return nil }

        let expires: Date
        let baseline = ObservationProvenance.sleepIdentity(previous)
        switch (previous.kind, record.kind) {
        case (.dayNap, .dayNap):
            guard record.id == previous.id, record.date == previous.date,
                  record.createdAt == previous.createdAt, record.settling == previous.settling,
                  record.recordingBaseline == baseline, record.recordingRevision == previous.persistedRevision,
                  record.nightCompletionIntent != nil, record.observationCapture?.previousContent == baseline
            else { return nil }
            expires = end.addingTimeInterval(30 * 60)
        case (.nightSleep, .break):
            guard record.parentNapID == previous.id, record.recordingBaseline == nil,
                  record.creationIntent?.reservation?.recordID == record.id,
                  record.parentBaseline == baseline, record.parentRevision == previous.persistedRevision,
                  let parent = snapshot.sleeps.first(where: { $0.record.id == previous.id })?.record,
                  SleepRecordVersion(previous).matches(parent), parent.settling == previous.settling
            else { return nil }
            expires = end.addingTimeInterval(5 * 60)
        default:
            return nil
        }
        guard now < expires, canResume(previous, after: record, in: snapshot, at: now) else { return nil }
        return Self(parentID: previous.id, recordID: record.id, breakStart: record.kind == .break ? record.date : nil,
                    expires: expires, captured: now, store: ObjectIdentifier(defaults), generation: generation,
                    revision: Revision(snapshot))
    }

    func isCurrent(in snapshot: LearningEvidenceSnapshot, at now: Date) -> Bool {
        snapshot.storageIsReadable && now >= captured && now < expires && Revision(snapshot) == revision
    }

    func apply(at now: Date, persistence: SleepRecordPersistence) -> Bool {
        ObservationStorage.lock.lock()
        defer { ObservationStorage.lock.unlock() }
        let defaults = persistence.defaults
        guard ObjectIdentifier(defaults) == store,
              let snapshot = Self.currentSnapshot(defaults, generation: generation),
              isCurrent(in: snapshot, at: now),
              let parent = snapshot.sleeps.first(where: { $0.record.id == parentID })?.record
        else { return false }

        if isBreak {
            guard persistence.delete(ids: [recordID]),
                  let result = Self.currentSnapshot(defaults, generation: generation) else { return false }
            var expected = snapshot
            expected.sleeps.removeAll { $0.record.id == recordID }
            return Revision(result) == Revision(expected)
        }

        // Use the normal edit baseline and revision. Removing an end does not
        // attest a new observation of the start or create a morning wake.
        var draft = SleepRecordingDraft(defaultDate: parent.date, editing: parent, now: now)
        draft.isOngoing = true
        guard let open = draft.record(kind: .dayNap, editing: parent, now: now),
              persistence.saveRecording(open, now: now),
              let result = Self.currentSnapshot(defaults, generation: generation),
              let saved = result.sleeps.first(where: { $0.record.id == parentID }),
              saved.record.settling == open.settling,
              ObservationProvenance.sleepIdentity(saved.record) == ObservationProvenance.sleepIdentity(open),
              let index = snapshot.sleeps.firstIndex(where: { $0.record.id == parentID })
        else { return false }
        // Recording notifications briefly release the lock. Re-read before reporting success.
        var expected = snapshot
        expected.sleeps[index] = saved
        return Revision(result) == Revision(expected)
    }

    private static func currentSnapshot(_ store: any PrivateDataStore, generation: UUID?) -> LearningEvidenceSnapshot? {
        guard store.isAvailable, store.generationToken == generation,
              store.object(forKey: ObservationCompletionPending.key) == nil,
              store.object(forKey: StandaloneWakePending.key) == nil else { return nil }
        let snapshot = TrustedObservationAdapter(defaults: store).snapshot(includeDaytime: false)
        guard snapshot.storageIsReadable, store.generationToken == generation else { return nil }
        return snapshot
    }

    // Reopening would extend this session until now. Reject another open sleep,
    // a later wake, any overlapping sleep, or a break outside its parent.
    private static func canResume(_ parent: SleepRecord, after record: SleepRecord,
                                  in snapshot: LearningEvidenceSnapshot, at now: Date) -> Bool {
        let sleeps = snapshot.sleeps.map(\.record)
        let wakes = snapshot.wakes.map(\.record)
        guard Set(sleeps.map(\.id) + wakes.map(\.id)).count == sleeps.count + wakes.count,
              wakes.allSatisfy({ $0.wakeTime < parent.date }),
              sleeps.allSatisfy({ sleep in
                  sleep.id == parent.id || sleep.kind == .break ||
                      sleep.completedEnd(at: now).map { $0 <= parent.date } == true
              }) else { return false }
        let breaks = sleeps.filter { $0.kind == .break && $0.parentNapID == parent.id }
            .sorted { $0.date < $1.date }
        var last = parent.date
        for pause in breaks {
            guard pause.date >= last, let end = pause.completedEnd(at: now), end <= (record.observedEnd ?? now)
            else { return false }
            last = end
        }
        return record.kind != .break || breaks.last?.id == record.id
    }
}
