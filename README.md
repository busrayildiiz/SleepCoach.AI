# SleepCoach.AI

**Track baby sleep on iOS and see why the next nap or bedtime estimate changed.**

Start a nap from Home, fill in a missing night from History, or correct a morning wake. SleepCoach.AI uses the same records across Home, History, and AI Coach. It calculates the plan on the device and explains which observations and rules shaped each estimate.

**For families**, recording and coaching work with a local profile and an encrypted vault. No account or API key is required. Sleep estimates are planning aids and do not replace pediatric advice.

**For developers**, Debug builds support optional Gemini coaching and Supabase family sync. Sync uses synthetic accounts and a separate encrypted vault. The app keeps the family’s actual sleep history on the device.

[Recording](#recording-and-review) · [Plan changes](#understanding-a-plan-change) · [Privacy](#privacy-and-local-storage) · [Family sync](#family-sync-in-debug) · [Setup](#getting-started) · [Testing](#testing-and-continuous-integration)

<p align="center">
  <img src="Screenshots/guide/today.png" width="290" alt="Home in light mode with a recorded morning wake, a one-hour nap and the current awake interval" />
  <img src="Screenshots/guide/history.png" width="290" alt="Weekly History in dark mode showing how days with insufficient records are marked" />
</p>

Home shows today’s timeline. Weekly History marks days with insufficient records so gaps do not count as zero sleep.

## Recording and review

| Screen | What parents can do |
| --- | --- |
| **Home** | Check the current sleep state and today’s plan. Select an awake interval before, between, or after naps to add a missed nap. The app checks the neighboring records again when saving. |
| **History** | Switch between day, week, and month views. Follow a running nap on the daily timeline or compare recorded days with local Coach guidance. The Add sheet offers naps and shows morning wake and night sleep options when those records are missing. |
| **Day Detail** | Inspect sleep sessions, review awake breaks and net sleep, and add or correct a morning wake for the selected date. |
| **Daytime Review** | Correct naps, confirm that the list is complete, explicitly confirm a day with no naps, or withdraw an earlier answer. |
| **AI Coach** | Review the current recommendation, sleep cues, recording coverage, and the timing assumptions behind an estimate. |

### Recording a night across midnight

1. Open **Record Night Sleep** from Home or History. For a past night, select the date the sleep started and confirm the times you observed.
2. Choose **Still Sleeping** if the end is unknown. This clears the previous time confirmation and hides the morning wake option. Confirm the observed start before saving.
3. When completing the night, keep the original start and record the observed end. Review any awake breaks and use the end as the morning wake when appropriate.
4. To fill in a missing wake later, open the historical date, choose the time, and select **I observed this morning wake**. Changing the time requires a fresh confirmation. Resolve duplicate wake entries before confirming.

For example, a night from 21:00 to 06:30 with a 20-minute awake break at 02:00 contributes **9 h 10 min** to the Sleep Day on which it started. During the night, at 03:00, History shows **2 h 40 min** of net sleep since midnight and links back to the original session. That view does not create a second night.

<p align="center">
  <img src="Screenshots/guide/nap.png" width="215" alt="A live nap with Finish Nap and Add Break actions" />
  <img src="Screenshots/guide/night.png" width="215" alt="Night sleep continuing past midnight with elapsed time and an End Sleep action" />
  <img src="Screenshots/guide/day-detail.png" width="215" alt="Day Detail with a verified morning wake and no sleep sessions logged" />
</p>

### Tracking time to fall asleep

Settling is optional. Select **Start settling** to time an attempt and **Baby fell asleep** when sleep begins, or enter the number of minutes manually. An attempt can end while the baby is still awake. A retry stays separate, so time spent trying to settle does not inflate sleep totals. Coach excludes overlapping attempts from its summary and directs parents to History for review.

### Adding context to a day

Today’s History overview includes an optional seven-question check-in covering settling, feeding, closeness, new skills, routine, waking during naps, and the last nap. Parents can skip questions, review answers, edit them later, or delete the check-in. Answers provide local context for Coach. They cannot create a sleep session, add an awake break, or confirm recording coverage.

## Understanding a plan change

Suppose a parent corrects a morning wake from **06:30 to 07:00**. The saved summary highlights 07:00 and retains 06:30 for comparison. Expand the summary to review related changes, including a linked night end when applicable. Home, Day Detail, History, and Daytime Review use the same summary.

The app recalculates the forecast from the corrected observations. In History and AI Coach, a saved plan comparison can show which wake or nap anchored the estimate, which check-in answers contributed context, and which rule determined the result. A 30-minute correction does not guarantee a 30-minute shift. A nap limit or the end of the usual nap window can also affect the plan.

For the 15–18 month single-nap profile, Coach can explain why a first nap falls outside the usual window when a wake was recorded and no nap is logged. A missing record alone cannot establish that the baby skipped a nap. Automatic schedule adjustments based on settling patterns and clinical rescue-nap advice remain disabled pending [pediatric review](docs/PEDIATRIST_SORULARI.md).

See the [recording flow](BabySleepTracker/Services/SleepRecordingFlow.swift), [wake corrections](BabySleepTracker/Services/SleepWakeTimeWorkflow.swift), [daily check-in](BabySleepTracker/Services/DailySleepCheckIn.swift), and [plan comparison logic](BabySleepTracker/Services/PlanExplanation.swift).

## How guidance works

### Sleep accounting with explicit boundaries

Night sleep belongs to the Sleep Day on which it starts, even when it continues past midnight. A separate rolling 24-hour calculation measures sleep within a moving time window.

Accounting merges overlapping intervals and subtracts valid attached awake intervals. Provisional or incomplete totals remain distinguishable from comparable completed totals. Planning can use an observed wake, a completed nap boundary, or a routine fallback while retaining the source and uncertainty of that information.

An unresolved session does not become a confirmed observation simply because time has passed. Analytics do not turn an assumed wake time into a recorded wake event.

See [sleep accounting and overview calculations](BabySleepTracker/Services/SleepOverviewCalculator.swift), [sleep state and planning context](BabySleepTracker/Services/SleepStateCalculator.swift), and the [orchestrator](BabySleepTracker/Services/SleepCoachOrchestrator.swift).

### Reviewable evidence and historical corrections

The observation layer tracks provenance, record revisions, night-to-wake links, and the evidence associated with a parent's coverage confirmation. Confirmation refers to a particular set of records and boundaries. Relevant edits invalidate earlier confirmation and require a fresh review.

Coverage and timestamp verification are separate concerns: confirming that all naps were recorded does not independently verify each nap's start and end. Missing coverage also remains distinct from an explicit zero-nap confirmation.

Recovery logic preserves unfinished recording operations and prevents failed writes or stale review state from silently granting trust.

See [observation provenance and recovery](BabySleepTracker/Services/ObservationProvenance.swift) and the [daytime review interface](BabySleepTracker/Views/DaytimeCoverageReviewView.swift).

### Deterministic guidance and controlled language generation

Protocol-based agents handle phase information, sleep patterns, daytime and nighttime guidance, nap transitions, and rule-based insights. `SleepCoachOrchestrator` combines their outputs into shared presentation state.

The LLM integration adds natural-language interpretation over the structured analytics. Request identity, cancellation, stale-result checks, permission state, and storage generations constrain when an asynchronous result can be published or cached.

Direct Gemini requests are available only in configured, consented **Debug** builds. **Release** builds disable those requests until a production service is implemented; local tracking and deterministic guidance remain available.

See the [orchestrator](BabySleepTracker/Services/SleepCoachOrchestrator.swift), [LLM agent](BabySleepTracker/Services/SleepCoachLLMAgent.swift), and [cloud AI privacy boundary](BabySleepTracker/Services/CloudAIPrivacy.swift).

## Personalization status

The intended personalization model requires **at least seven recent, sufficiently valid recording days** before the first personalized assessment. Those days need not be consecutive. Elapsed calendar time and the number of dates containing records are insufficient on their own.

| Component | Current status |
| --- | --- |
| Trusted observation capture and correction | Implemented, including provenance, historical wake recovery, and parent-confirmed daytime coverage. |
| Learning-eligibility evaluator | Implemented as a pure domain component. It evaluates evidence quality, day boundaries, integrity, and recency using a versioned policy. |
| Verified eligibility in the live coaching flow | Pending integration. The evaluator does not itself activate predictions, change the UI, or grant subscription access. |
| First personalized assessment | Intended to be available without purchasing Premium once sufficient valid data exists; the complete delivery lifecycle is pending. |
| Premium coaching and detailed predictions | Purchase and entitlement integration remain planned work. |

The current Coach still contains a separate [legacy 14-day phase/readiness model](BabySleepTracker/Agents/Implements/PhaseAgent.swift). The seven-valid-day evaluator has not yet replaced that tracked-day logic.

Basic recording and initial guidance form the free entry experience. This is not an Apple subscription free trial, and recording does not automatically enroll a user in a subscription.

The [eligibility model](BabySleepTracker/Models/LearningEligibility.swift) and [evaluator](BabySleepTracker/Services/LearningEligibilityEvaluator.swift) define the implemented foundation. The [product decisions](docs/PRODUCT_DECISIONS.md) record the intended commercial model; implementation-status sections in that document refer to their stated historical baseline.

## Architecture

The app uses an MVVM-inspired SwiftUI architecture. Views own presentation state and coordinate domain workflows, while focused calculators, persistence adapters, and protocol-based agents provide testable boundaries.

```mermaid
flowchart TD
    UI["Recording and review UI"] --> Workflow["Domain workflows"]
    Workflow --> Store["Encrypted local storage"]
    Store --> Accounting["Accounting and planning context"]
    Store --> Evidence["Observation evidence"]
    Accounting --> Coach["Coach orchestrator"]
    Coach --> Rules["Rule and pattern agents"]
    Coach --> Explanation["Local plan comparisons"]
    Explanation --> Review["History and AI Coach"]
    Coach --> LLM["LLM interpretation — Debug only"]
    Rules --> State["Home and Coach presentation state"]
    LLM --> State
    Evidence -. "Planned trusted provider" .-> Eligibility["Learning-eligibility evaluator"]
    Eligibility -. "Planned activation integration" .-> Coach
    subgraph Debug["Debug only · synthetic accounts"]
        Settings["Settings"] --> Session["Supabase Auth and device Keychain"]
        Settings --> Vault["Isolated encrypted test vault"]
        Vault <--> Replica["OfflineSync queue and revisions"]
        Replica <--> Transport["Supabase transport"]
        Session --> Transport
        Transport <--> RPC["Profile and observation RPCs"]
    end
```

Solid lines summarize current runtime responsibilities. Dotted connections show the verified-eligibility integration still to be completed; the evaluator itself already exists.

| Area | Main responsibility |
| --- | --- |
| `BabySleepTracker/Views/` | Home, recording sheets, review flows, history, explanations, and settings. |
| `BabySleepTracker/ViewModels/` | Focused presentation and review state, including daytime coverage review. |
| `BabySleepTracker/Models/` | Sleep and wake records, evidence types, and eligibility policy/results. |
| `BabySleepTracker/Services/` | Accounting, planning context, recording workflows, provenance, persistence, privacy, and orchestration. |
| `BabySleepTracker/Agents/` | Protocols and implementations for deterministic analysis and guidance. |
| `Packages/OfflineSync/` | Local Swift package for queued writes, server revisions, conflict resolution, sessions, and Supabase transport. |
| `supabase/` | PostgreSQL migrations, family access rules, observation functions, and local database checks. |
| `BabySleepTrackerTests/` and `BabySleepTrackerUITests/` | Domain, persistence, orchestration, and native interaction regressions. |

**Technology:** Swift, SwiftUI, Foundation, CryptoKit, Keychain, Swift concurrency, XCTest/XCUITest, Swift Package Manager, and the Google Generative AI Swift SDK. `NotificationCenter` coordinates existing record-change refresh flows; non-sensitive preferences remain in `UserDefaults`.

## Privacy and local storage

Personal profiles, sleep records, observation metadata, recovery information, check-ins, settling observations, plan comparisons, and cached coaching use an authenticated **AES-GCM encrypted vault** with its key stored in **Keychain**. Vault writes are atomic, and the iOS storage implementation requests Complete file protection.

- Locked, unreadable, or corrupt storage is surfaced as unavailable rather than replaced with an empty history.
- Sending data to Gemini requires explicit, revocable permission in supported development builds. Revocation also prevents an older in-flight result from repopulating private coaching state.
- Cloud prompts omit direct identifiers such as names, exact birth dates, and photos. Check-in answers and settling details stay on the device. The remaining sleep information is still treated as personal data.
- Settings provides a confirmed local-data deletion flow and an explanation of actual data use.
- Onboarding creates a **local profile**. The production recording flow does not sign in to Supabase or enqueue records for upload. Cloud AI consent does not authorize backup or family sharing.

Hardware-specific file protection, lock/unlock behavior, and encrypted backup restoration require physical-device verification before distribution. See [security and data handling](docs/SECURITY.md) for the implementation boundaries and outstanding release checks.

## Family sync in Debug

Two parents can share a synthetic nap across devices, edit it offline, and decide which duration to keep if their edits disagree. The development client connects to Supabase. Its encrypted files and keys are isolated by project, account, and baby profile. **The regular app vault never feeds this queue.**

### Accounts and profiles

- **Sign-in.** A one-time connection check uses a temporary session. Persistent sign-in stores tokens and expiry in the device-only Keychain, accessible while unlocked. The password is never saved. Concurrent requests share a single token refresh.
- **Sharing.** The owner can create a second test profile, invite another parent, cancel an invitation, or revoke access. The invited parent can inspect the sender and accept the invitation. The server checks access on each request.
- **Profile selection.** Only the selected profile syncs. Switching profiles opens its own queue and records. Restarting the app selects the first test profile again.
- **Revocation.** Removing a parent blocks further server access. Previously downloaded encrypted files remain on that device. Signing out stops sync and preserves pending local changes.

### What happens offline

The [OfflineSync package](Packages/OfflineSync/README.md) supports naps, night sleep, attached awake breaks, and morning wakes. The Debug screen limits automatic uploads to a designated synthetic nap. The [Supabase backend](supabase/README.md) checks the caller’s profile access and the record revision before accepting a change.

1. **Save locally.** The vault writes the observation and its queued operation together. Each account and profile has its own pending changes, last known server versions, and unresolved conflicts.
2. **Reconnect.** Sign-in, foregrounding, and new writes start a sync. After a successful foreground check, the app checks again in 15 seconds so the other parent’s changes can arrive even with an empty queue. Network failures increase the retry delay from 2 to 60 seconds. Reconnecting can end that wait early.
3. **Retry safely.** A retry reuses the operation ID and payload. The server recognizes repeated requests. Deletion markers prevent an older device from recreating a deleted record. Backgrounding the app or signing out cancels the automatic task.
4. **Review conflicts.** A revision conflict pauses automatic retries. The app keeps the local edit across restarts and compares it with the latest server value. Access denial also stops retries.

For example, both parents start with a **30-minute nap**. One changes it to **45 minutes** offline and the other to **60 minutes**. If 45 reaches the server first, the second device presents both values.

| Decision on the second device | Result |
| --- | --- |
| Keep 45 minutes | The device adopts the server value without creating another revision. |
| Send 60 minutes | The server checks the revision again. A successful write advances it once. |
| The server changed again during review | The device shows the updated comparison before accepting a choice. |

### Moving existing records

The local migration review assigns a stable baby profile ID and counts sleep sessions, awake breaks, and morning wakes. Duplicate IDs, unreadable records, or an unfinished wake correction block the review. The inventory does not upload history or establish account ownership. Transferring real records requires separate consent and a verified restore path.

## Getting started

### Requirements

| Requirement | Configuration |
| --- | --- |
| Development host | macOS with Xcode. |
| iOS deployment target | iOS 16.2. |
| Language mode | Swift 5 language mode. |
| Dependency management | Swift Package Manager; committed versions are in `Package.resolved`. |
| CI reference environment | Xcode 16.4, iOS Simulator 18.5, and the `macos-15` runner. |
| CI simulators | iPhone 16 Pro and iPhone SE (3rd generation). |

The CI toolchain is a reference environment, not a claim about the minimum supported Xcode version. Build settings are defined in the [Xcode project](BabySleepTracker.xcodeproj/project.pbxproj); the [package lockfile](BabySleepTracker.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) pins external dependencies.

```bash
git clone https://github.com/busrayildiiz/SleepCoach.AI.git
cd SleepCoach.AI
open BabySleepTracker.xcodeproj
```

1. Allow Xcode to resolve the Swift packages.
2. Select the **BabySleepTracker** scheme and an installed iOS simulator.
3. Run the app and create a local profile.
4. To try the correction flow, record a completed night with a morning wake. Open the wake date in History, correct the time, and confirm the observation. Check the saved summary and reopen the linked night to verify its end.

Local tracking and deterministic guidance do not require a cloud-provider credential. Optional Debug cloud coaching follows the configuration and consent boundaries in [SECURITY.md](docs/SECURITY.md); provider credentials must not be embedded in the distributed app.

### Optional Supabase setup

Use the `sleepcoach-dev` project and synthetic accounts only. In Xcode, duplicate the **BabySleepTracker** scheme locally, keep it unshared, and add these environment variables under **Run → Arguments**.

| Variable | Value |
| --- | --- |
| `SC_SUPABASE_REF` | The 20-character project reference from the project URL, without the protocol or domain. |
| `SC_SUPABASE_PUBLISHABLE_KEY` | The client publishable key beginning with `sb_publishable_`. |

Keep administrator keys, database credentials, and passwords out of the scheme and repository. Enter the synthetic account password only in the Debug UI.

In **Settings**, use **Supabase · Geliştirme** for a one-time connection check or **Supabase · Kalıcı test oturumu** for persistent sign-in. Open **Test profilleri ve ebeveynler** to select a profile and manage invitations.

## Testing and continuous integration

The shared [BabySleepTracker scheme](BabySleepTracker.xcodeproj/xcshareddata/xcschemes/BabySleepTracker.xcscheme) includes both XCTest and XCUITest targets. In Xcode, use **Product → Test** or **⌘U** with the selected simulator.

For an installed simulator matching CI's standard destination:

```bash
xcodebuild test \
  -project BabySleepTracker.xcodeproj \
  -scheme BabySleepTracker \
  -configuration Debug \
  -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.5' \
  -parallel-testing-enabled NO
```

Substitute an available destination when using another simulator/runtime. Native app and simulator tests require macOS and Xcode.

### What to verify

- **Recording** — Switch a past night to Still Sleeping and check that confirmation resets. Cancel and verify that no record was added.
- **History** — Check a running nap against Home, review a night across midnight, and verify that an awake break is subtracted once.
- **Coach** — Compare plans after a wake correction. Check that an unsuccessful settling attempt adds no sleep and that private check-in and settling details stay out of provider prompts.
- **Storage** — Exercise recovery from failed writes and verify that stale confirmations cannot grant learning eligibility.

### Sync and family access checks

| Scope | How to check it |
| --- | --- |
| Offline queue and transport | Run `swift test` in `Packages/OfflineSync/`. Synthetic responses cover retries and conflicting revisions without a live account. |
| Database permissions | With Docker available, run `bash supabase/tests/run-local.sh` from the repository root. It creates a temporary PostgreSQL 17 instance with simulated identities. Keep these fixtures out of the hosted SQL editor. |
| Two-device sharing | Use two foreground simulators with different synthetic parents. Share the second profile, edit a nap offline on both devices, resolve the duration, and compare revisions. Confirm the first profile is unchanged. |
| Access removal | Revoke the second parent’s access, refresh their profile list, and confirm the server rejects further sync for that profile. |

### GitHub Actions

| Trigger | Native validation |
| --- | --- |
| Draft PR update | App-hosted XCTest on iPhone 16 Pro. Developers can request a separate UI checkpoint for the selected revision. Draft checks alone cannot approve a merge. |
| Ready PR update | Full shared scheme with coverage on both devices. A failed device job can cancel its sibling. |
| Merge queue, push to main, version tag, or manual run | Full validation on both devices. |

Each simulator has its own repository-wide queue on macOS 15 ARM. The standard and compact jobs can run concurrently, with one active job per device. Swift CodeQL runs in a separate queue on `macos-15-intel`. Newer updates cancel superseded runs for the same PR or main push within a workflow.

Merge validation requires both simulator passes and CodeQL. CodeQL covers Swift, GitHub Actions, Python, and JavaScript/TypeScript. Review the job summaries, logs, result bundles, and UI screenshots when diagnosing a failure.

Current results are available in [iOS CI](https://github.com/busrayildiiz/SleepCoach.AI/actions/workflows/ios-ci.yml) and [CodeQL](https://github.com/busrayildiiz/SleepCoach.AI/actions/workflows/codeql.yml). See the [workflow configuration](.github/workflows/ios-ci.yml), [reusable native runner](.github/workflows/ios-test.yml), and [CI guide](docs/CI.md) for routing, gates, and evidence access.

## Next milestones

1. Connect verified observation quality to live coaching and deliver the first personalized assessment.
2. Complete pediatric review before activating additional schedule adjustments.
3. Implement production AI access and Premium purchases with entitlement checks.
4. Preserve observation sources and night-to-wake links during transfer. Verify backup and restore before enabling uploads of real records.
5. Define how revoked access affects offline copies, implement account deletion, and replace full profile downloads with incremental updates.
6. Verify data protection and recovery on physical devices before beta distribution.

## Project documentation

- [Security and data handling](docs/SECURITY.md)
- [OfflineSync and Debug account setup](Packages/OfflineSync/README.md) · Turkish
- [Supabase schema and access controls](supabase/README.md) · Turkish
- [CI workflows and validation](docs/CI.md)
- [Product decisions](docs/PRODUCT_DECISIONS.md)
- [Architecture map](docs/ARCHITECTURE.md)
- [Dashboard extraction notes](docs/architecture/sleep-list-view-refactor.md)
- [Repository contribution instructions](AGENTS.md)

Some detailed documents preserve implementation snapshots from earlier revisions. Their dated status sections should be read alongside the current source.

## Author

**Büşra Kalay** — Software Engineer · iOS Developer

[LinkedIn](https://www.linkedin.com/in/busrakalay/) · [GitHub](https://github.com/busrayildiiz)
