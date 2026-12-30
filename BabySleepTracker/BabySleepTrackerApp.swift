import SwiftUI
import UIKit
import UserNotifications

@main
struct BabySleepTrackerApp: App {
    #if DEBUG
    @UIApplicationDelegateAdaptor(CaregiverAppDelegate.self) private var caregiverDelegate
    @Environment(\.scenePhase) private var phase
    #endif

    @MainActor init() {
        #if DEBUG && targetEnvironment(simulator)
        // Explicit opt-in only in the UI-test runner's simulator app container.
        if DaytimeCoverageUITestFixture.enabled {
            DaytimeCoverageUITestFixture.prepare()
        } else if TodayPlanUITestFixture.enabled {
            TodayPlanUITestFixture.prepare()
        } else if HeroUITestFixture.enabled {
            HeroUITestFixture.prepare()
        } else if HomeCardTestFixture.enabled {
            HomeCardTestFixture.prepare()
        } else if ProcessInfo.processInfo.environment["RECORDING_UI_TESTS"] == "1" {
            let defaults = UserDefaults.standard
            do { try SecureDataStore.shared.eraseAll() }
            catch { return }
            if let domain = Bundle.main.bundleIdentifier {
                defaults.removePersistentDomain(forName: domain)
            }
            defaults.set("light", forKey: "appAppearance")
            defaults.set(true, forKey: "authComplete")
            defaults.set(true, forKey: "onboardingComplete")
            SecureDataStore.shared.set(true, forKey: "profileSetupComplete_v1")
            let referenceCapture = ProcessInfo.processInfo.environment["RECORDING_REFERENCE_SCREENSHOTS"] == "1"
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date().addingTimeInterval(-86400)
            let referenceEnd = Calendar.current.date(bySettingHour: 6, minute: 30, second: 0, of: yesterday) ?? yesterday
            let parent = SleepRecord(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                date: referenceCapture ? referenceEnd.addingTimeInterval(-8 * 3600) : Date().addingTimeInterval(-7200),
                duration: referenceCapture ? 480 : 60,
                kind: referenceCapture ? .nightSleep : .dayNap
            )
            var fixture = [parent]
            if referenceCapture {
                // A completed overnight session with an existing awake interval for ring review.
                fixture.append(SleepRecord(date: parent.date.addingTimeInterval(7200), duration: 37,
                                           kind: .break, parentNapID: parent.id))
            }
            SleepRecordPersistence().save(fixture)
            SecureDataStore.shared.removeObject(forKey: "dailyWakeRecords_v1")
        }
        #endif
        SmartReminders.shared.install()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(AppAppearanceModifier())
                #if DEBUG
                .onAppear { DevelopmentSyncModel.shared.setActive(phase == .active) }
                .onChange(of: phase) { DevelopmentSyncModel.shared.setActive($0 == .active) }
                #endif
        }
    }
}

struct WindowAppearance: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> AppearanceView {
        let view = AppearanceView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.style = style
        return view
    }

    func updateUIView(_ uiView: AppearanceView, context: Context) {
        uiView.style = style
    }

    final class AppearanceView: UIView {
        var style: UIUserInterfaceStyle = .unspecified {
            didSet { applyStyle() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyStyle()
        }

        private func applyStyle() {
            guard let window,
                  window.overrideUserInterfaceStyle != style else {
                return
            }
            window.overrideUserInterfaceStyle = style
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
enum DaytimeCoverageUITestFixture {
    static var enabled: Bool { ProcessInfo.processInfo.environment["DAYTIME_COVERAGE_UI_TESTS"] == "1" }

    static func prepare() {
        let environment = ProcessInfo.processInfo.environment
        guard environment["DAYTIME_COVERAGE_RESET"] != "0" else { return }
        let store = SecureDataStore.shared
        do {
            try store.eraseAll()
            try store.write(["profileSetupComplete_v1": true, "babyName": "Baby"])
        } catch { return }
        if let domain = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: domain) }
        UserDefaults.standard.set(true, forKey: "authComplete")
        UserDefaults.standard.set(true, forKey: "onboardingComplete")

        let now = Date()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
              let morning = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: yesterday) else { return }
        let wakes = DailyWakeRecordPersistence(defaults: store)
        let sleeps = SleepRecordPersistence(defaults: store)
        let historical = HistoricalWakeDraft(day: yesterday, calendar: calendar, persistence: wakes)
        let recovery = SleepWakeTimeWorkflow(selectedWakeTime: morning, now: now, calendar: calendar,
                                             wakeRecords: [], sleepRecords: [], wakePersistence: wakes, sleepPersistence: sleeps)
        guard recovery.recoverHistoricalWake(historical, confirmation: historical.confirmObservedWake(at: morning)) == .saved,
              environment["DAYTIME_COVERAGE_SCENARIO"] != "missingFollowing" else { return }

        var current = WakeObservationDraft(initial: today.addingTimeInterval(60))
        current.selected = today
        guard current.submit(save: { time, capture in
            SleepWakeTimeWorkflow(selectedWakeTime: time, now: now, calendar: calendar,
                                  wakeRecords: [], sleepRecords: [], wakePersistence: wakes, sleepPersistence: sleeps,
                                  capture: capture).execute().evidencePublicationSucceeded
        }) else { return }

        if environment["DAYTIME_COVERAGE_SCENARIO"] == "duplicateMorning", let existing = wakes.load() {
            let duplicate = DailyWakeRecord(day: yesterday, wakeTime: morning.addingTimeInterval(15 * 60))
            _ = wakes.save(existing + [duplicate])
        }

        if environment["DAYTIME_COVERAGE_SCENARIO"] == "withNaps" {
            let naps = [12, 9].compactMap { hour -> SleepRecord? in
                guard let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: yesterday) else { return nil }
                return SleepRecord(date: start, duration: 45, endDate: start.addingTimeInterval(45 * 60))
            }
            _ = sleeps.save(naps)
        }
    }

    static func reviewStorage() -> ObservationStorage {
        let storage = ObservationStorage(defaults: SecureDataStore.shared)
        guard enabled, ProcessInfo.processInfo.environment["DAYTIME_COVERAGE_FAIL_SAVE"] == "1" else { return storage }
        var failNextAnswer = true
        return ObservationStorage(defaults: storage.defaults, writer: { data, key in
            if failNextAnswer, key == ObservationProvenance.key,
               let metadata = try? JSONDecoder().decode(ObservationProvenance.self, from: data), !metadata.daytime.isEmpty {
                failNextAnswer = false
                return false
            }
            return storage.write(data, key)
        })
    }
}
#endif

#if DEBUG
@MainActor
final class CaregiverAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        CaregiverPush.shared.received(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        CaregiverPush.shared.registrationFailed()
    }

    func applicationSignificantTimeChange(_ application: UIApplication) {
        CaregiverPush.shared.refresh()
    }
}

@MainActor
final class CaregiverPush: ObservableObject {
    static let shared = CaregiverPush()
    @Published private(set) var status = "Waiting for notification permission."
    @Published private(set) var remoteActive = false
    private let defaults = UserDefaults.standard
    private var token: String?
    private var registering = false
    private var last: CaregiverRegistration?
    private var pending: Task<Void, Never>?
    private var revision = 0
    private var retryAfter = Date.distantPast

    private var installation: UUID {
        if let raw = defaults.string(forKey: "familyPushInstallation"), let saved = UUID(uuidString: raw) {
            return saved
        }
        let id = UUID()
        defaults.set(id.uuidString, forKey: "familyPushInstallation")
        return id
    }

    func received(_ data: Data) {
        registering = false
        token = data.map { String(format: "%02x", $0) }.joined()
        refresh(force: true)
    }

    func registrationFailed() {
        registering = false
        token = nil
        remoteActive = false
        retryAfter = Date().addingTimeInterval(120)
        status = "Apple registration failed. Check device signing and Push Notifications."
    }

    func refresh(force: Bool = false) {
        guard defaults.bool(forKey: "familyDevAlerts") else {
            if defaults.bool(forKey: "familyPushLinked"), pending == nil { disable() }
            return
        }
        let auth = SmartReminders.shared.authorization
        if auth == .denied {
            if defaults.bool(forKey: "familyPushLinked"), pending == nil { disable() }
            status = "Notifications are disabled in iOS."
            return
        }
        guard auth == .authorized, let scope = FamilySharing.shared.selected,
              let session = FamilySharing.shared.session else { return }
        #if targetEnvironment(simulator)
        status = "Use a physical iPhone for sandbox push. Foreground updates are available."
        #else
        guard let token else {
            if !registering && (force || Date() >= retryAfter) {
                registering = true
                status = "Registering this device with Apple…"
                UIApplication.shared.registerForRemoteNotifications()
            }
            return
        }
        let quiet = QuietHours(rawValue: defaults.string(forKey: "quietHours") ?? "") ?? QuietHours()
        let request = CaregiverRegistration(p_installation: installation, p_token: token,
            p_profile: scope.profile, p_membership: scope.membership, p_zone: TimeZone.current.identifier,
            p_start: quiet.enabled ? quiet.start : nil, p_end: quiet.enabled ? quiet.end : nil)
        guard force || request != last || (pending == nil && !remoteActive && Date() >= retryAfter) else { return }
        last = request
        status = "Syncing notification settings…"
        let prior = pending
        revision += 1
        let current = revision
        pending = Task {
            await prior?.value
            guard current == revision else { return }
            defer { if current == revision { pending = nil } }
            do {
                defaults.set(true, forKey: "familyPushLinked")
                try await session.registerPush(request, account: scope.account)
                guard current == revision else { return }
                let ready = try await session.pushReady()
                guard current == revision else { return }
                remoteActive = ready
                retryAfter = Date().addingTimeInterval(120)
                status = ready ? "Sandbox push registered. Quiet Hours synced." :
                    "Apple signing credentials unavailable. Foreground updates only."
            } catch {
                guard current == revision else { return }
                retryAfter = Date().addingTimeInterval(30)
                status = "Settings not confirmed. Previous hours may still apply. Retry when online."
            }
        }
        #endif
    }

    func disable() {
        let prior = pending
        revision += 1
        let current = revision
        remoteActive = false
        last = nil
        token = nil
        registering = false
        retryAfter = .distantPast
        if UIApplication.shared.isRegisteredForRemoteNotifications {
            UIApplication.shared.unregisterForRemoteNotifications()
        }
        guard defaults.bool(forKey: "familyPushLinked"), let session = FamilySharing.shared.session else {
            pending = nil
            return
        }
        let id = installation
        pending = Task {
            await prior?.value
            defer { if revision == current { pending = nil } }
            do {
                try await session.removePush(id)
                if revision == current { defaults.removeObject(forKey: "familyPushLinked") }
            } catch { status = "Server removal pending. Retry when online." }
        }
    }

    func finishRemoval() async { await pending?.value }
}
#endif
