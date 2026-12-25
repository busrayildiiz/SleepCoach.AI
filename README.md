# SleepCoach.AI

**An iOS app for recording baby sleep and understanding why the next nap or bedtime estimate changed.**

Parents can start a nap from Home, fill in a missing night from History, and see how a corrected morning wake affects the rest of the day. SwiftUI presents the same underlying sleep records across Home, History, and AI Coach. The app calculates guidance on the device and keeps a local history of the observations and rules behind each plan.

**Development status.** Recording, review, and rule-based coaching work with a local profile. Direct Gemini requests and the sample family sharing demo are limited to Debug builds. Production accounts, cloud sync, and Premium purchases are still in development. Sleep estimates are for planning and do not replace pediatric advice.

[Parent workflows](#recording-and-review) · [Plan explanations](#understanding-a-plan-change) · [Privacy](#privacy-and-local-storage) · [Setup](#getting-started) · [Testing](#testing-and-continuous-integration)

## Interface previews

<p align="center">
  <img src="Screenshots/home.png" alt="SleepCoach.AI Home dashboard development preview" width="260" />
  <img src="Screenshots/aicoach.png" alt="SleepCoach.AI AI Coach development preview" width="260" />
</p>

These previews show an earlier development build. Recording and review interfaces continue to evolve.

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
```

Solid lines summarize current runtime responsibilities. Dotted connections show the verified-eligibility integration still to be completed; the evaluator itself already exists.

| Area | Main responsibility |
| --- | --- |
| `BabySleepTracker/Views/` | Home, recording sheets, review flows, history, explanations, and settings. |
| `BabySleepTracker/ViewModels/` | Focused presentation and review state, including daytime coverage review. |
| `BabySleepTracker/Models/` | Sleep and wake records, evidence types, and eligibility policy/results. |
| `BabySleepTracker/Services/` | Accounting, planning context, recording workflows, provenance, persistence, privacy, and orchestration. |
| `BabySleepTracker/Agents/` | Protocols and implementations for deterministic analysis and guidance. |
| `BabySleepTrackerTests/` and `BabySleepTrackerUITests/` | Domain, persistence, orchestration, and native interaction regressions. |

**Technology:** Swift, SwiftUI, Foundation, CryptoKit, Keychain, Swift concurrency, XCTest/XCUITest, Swift Package Manager, and the Google Generative AI Swift SDK. `NotificationCenter` coordinates existing record-change refresh flows; non-sensitive preferences remain in `UserDefaults`.

## Privacy and local storage

Personal profiles, sleep records, observation metadata, recovery information, check-ins, settling observations, plan comparisons, and cached coaching use an authenticated **AES-GCM encrypted vault** with its key stored in **Keychain**. Vault writes are atomic, and the iOS storage implementation requests Complete file protection.

- Locked, unreadable, or corrupt storage is surfaced as unavailable rather than replaced with an empty history.
- Sending data to Gemini requires explicit, revocable permission in supported development builds. Revocation also prevents an older in-flight result from repopulating private coaching state.
- Cloud prompts omit direct identifiers such as names, exact birth dates, and photos. Check-in answers and settling details stay on the device. The remaining sleep information is still treated as personal data.
- Settings provides a confirmed local-data deletion flow and an explanation of actual data use.
- Onboarding creates a **local profile**. Remote authentication and cloud synchronization are not implemented.

Hardware-specific file protection, lock/unlock behavior, and encrypted backup restoration require physical-device verification before distribution. See [security and data handling](docs/SECURITY.md) for the implementation boundaries and outstanding release checks.

### Family sharing and migration previews

Three development tools explore how a family could share records. They run independently. None connects the app to a production account or uploads the local vault.

| Tool | Scope |
| --- | --- |
| **Settings → Developer Preview → Family sharing** | Debug only. Use synthetic accounts to invite a second parent, accept the invitation, add a sample wake, and revoke access. A third parent should have no access throughout. |
| **Local migration inventory** | A service-level review with no user-facing migration screen. It creates or reuses a stable local baby profile ID and counts sleep records, awake breaks, and morning wakes. Unreadable records, duplicate IDs, or pending wake corrections block review. |
| **PostgreSQL access prototype** | A separate test suite uses an in-memory PGlite database and simulated identities to check profile access, invitations, and revocation. |

A local profile ID alone cannot prove ownership. Permission to use cloud AI does not authorize backup or synchronization. See the [migration notes](docs/BULUT_GECISI.md) and [data contract](docs/BULUT_VERI_SOZLESMESI.md) in Turkish.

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

### Family access tests

With Node.js 24, run the [standalone prototype tests](backend/family/README.md) from the repository root. Each test uses synthetic data. No database server, service account, or API key is required.

```bash
cd backend/family
npm ci --ignore-scripts
npm test
```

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
4. Validate account ownership, separate transfer consent, restore behavior, and offline conflicts before enabling family sync.
5. Verify data protection and recovery on physical devices before beta distribution.

## Project documentation

- [Security and data handling](docs/SECURITY.md)
- [CI workflows and validation](docs/CI.md)
- [Product decisions](docs/PRODUCT_DECISIONS.md)
- [Architecture map](docs/ARCHITECTURE.md)
- [Dashboard extraction notes](docs/architecture/sleep-list-view-refactor.md)
- [Repository contribution instructions](AGENTS.md)

Some detailed documents preserve implementation snapshots from earlier revisions. Their dated status sections should be read alongside the current source.

## Author

**Büşra Kalay** — Software Engineer · iOS Developer

[LinkedIn](https://www.linkedin.com/in/busrakalay/) · [GitHub](https://github.com/busrayildiiz)
