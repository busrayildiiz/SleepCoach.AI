# SleepCoach.AI

**Track baby sleep on iOS and see why the next nap or bedtime estimate changed.**

Start a nap from Home, fill in a missing night from History, or correct a morning wake. SleepCoach.AI updates the day's plan and shows which observations and rules changed the estimate. The same records drive Home, History, and AI Coach.

The SwiftUI app works with a local profile. It calculates guidance on the device and stores records in an encrypted vault. Sleep estimates are planning aids and do not replace pediatric advice.

[Recording](#recording-and-review) · [Plan changes](#understanding-a-plan-change) · [Privacy](#privacy-and-local-storage) · [Setup](#getting-started) · [Testing](#testing-and-continuous-integration)

<p align="center">
  <img src="Screenshots/guide/today.png" width="290" alt="Home in light mode with a recorded morning wake, a one-hour nap and the current awake interval" />
  &nbsp;
  <img src="Screenshots/guide/history.png" width="290" alt="Weekly History in dark mode showing how days with insufficient records are marked" />
</p>
<p align="center"><em>Home shows today's timeline. Weekly History flags gaps so missing records do not count as zero sleep.</em></p>

## Recording and review

| Screen | What parents can do |
| --- | --- |
| **Home** | Check the current sleep state and today’s plan. Select an awake interval before, between, or after naps to add a missed nap. The app checks the neighboring records again when saving. |
| **History** | Switch between day, week, and month views. Follow a running nap on the daily timeline or compare recorded days with local Coach guidance. The Add sheet offers naps and shows morning wake and night sleep options when those records are missing. |
| **Day Detail** | Inspect sleep sessions, review awake breaks and net sleep, and add or correct a morning wake for the selected date. |
| **Daytime Review** | Correct naps, confirm that the list is complete, explicitly confirm a day with no naps, or withdraw an earlier answer. |
| **AI Coach** | Review the current recommendation, sleep cues, recording coverage, and the timing assumptions behind an estimate. |

<p align="center">
  <img src="Screenshots/guide/nap.png" width="215" alt="A live nap with Finish Nap and Add Break actions" />
  <img src="Screenshots/guide/night.png" width="215" alt="Night sleep continuing past midnight with elapsed time and an End Sleep action" />
  <img src="Screenshots/guide/day-detail.png" width="215" alt="Day Detail with a verified morning wake and no sleep sessions logged" />
</p>
<p align="center"><em>Live nap, overnight session and Day Detail on the compact simulator. All screenshots use sample data.</em></p>

### Recording a night across midnight

1. Open **Record Night Sleep** from Home or History. The full-screen form uses the same layout as **Add Nap**. For a past night, choose the date the sleep started and confirm the observed times.
2. If the night is still in progress, choose **Still Sleeping**. This clears the previous time confirmation and hides the morning wake option. Confirm the start time before saving.
3. When sleep ends, keep the original start, record the end and review any awake breaks. You can use the end time as the next morning's wake.

A night from **21:00 to 06:30** with a 20-minute awake break at 02:00 contributes **9 h 10 min** to the Sleep Day on which it started. At 03:00, History shows **2 h 40 min** of net sleep since midnight. Both views refer to one session.

### Correcting a morning wake

Open the date in History and select the morning wake. The compact editor keeps the date, time wheel, observation confirmation and save action together. Choose **I observed this morning wake** after setting the time. Changing the time clears that confirmation. Resolve any duplicate wake entries before saving.

When a correction affects a linked night, review the proposed change to the night end and confirm both times together. Home, History, Day Detail and Daytime Review show the same saved-time summary. Expand it to compare the old and new values and inspect related changes.

### Tracking time to fall asleep

Select **Start settling** and then **Baby fell asleep**, or enter the minutes manually. Choose **End without sleep** if the baby stays awake. Each retry is a separate attempt. Only time asleep counts toward sleep totals. Coach leaves overlapping attempts out of comparisons and points to History for review.

### Adding context to a day

Today’s History overview includes an optional seven-question check-in covering settling, feeding, closeness, new skills, routine, waking during naps, and the last nap. Parents can skip questions, review answers, edit them later, or delete the check-in. Answers provide local context for Coach. They cannot create a sleep session, add an awake break, or confirm recording coverage.

## Understanding a plan change

Suppose you change the morning wake from **06:30 to 07:00**. The saved summary highlights 07:00 and keeps 06:30 available for comparison. The app recalculates the forecast. In History or AI Coach, open the plan comparison to see which wake or nap set the starting point, which check-in answers supplied context and which rule determined the new estimate.

A 30-minute correction may shift the next nap by less than 30 minutes. The usual nap window or a limit on the number of naps can constrain the result.

For the 15–18 month single-nap profile, Coach can explain why a first nap falls outside the usual window when a wake was recorded and no nap is logged. A missing record alone cannot establish that the baby skipped a nap. Automatic schedule adjustments based on settling patterns and clinical rescue-nap advice remain disabled pending [pediatric review](docs/PEDIATRIST_SORULARI.md).

See the [recording flow](BabySleepTracker/Services/SleepRecordingFlow.swift), [wake corrections](BabySleepTracker/Services/SleepWakeTimeWorkflow.swift), [daily check-in](BabySleepTracker/Services/DailySleepCheckIn.swift), and [plan comparison logic](BabySleepTracker/Services/PlanExplanation.swift).

## How guidance works

### Sleep accounting and record quality

The app assigns a night to the date it began and calculates rolling 24-hour sleep separately. It merges overlapping intervals, subtracts awake breaks once and marks incomplete totals as provisional. A routine can supply a fallback estimate. Only an observation can establish when a baby woke.

A daytime confirmation applies to a specific set of records and day boundaries. Editing those records can require a fresh review. Confirming that every nap is listed leaves the accuracy of each timestamp as a separate question. Recovery checks prevent unfinished writes from counting as verified observations.

See [sleep accounting](BabySleepTracker/Services/SleepOverviewCalculator.swift), [planning context](BabySleepTracker/Services/SleepStateCalculator.swift) and [record revisions and recovery](BabySleepTracker/Services/ObservationProvenance.swift).

### Local rules and optional AI

[SleepCoachOrchestrator](BabySleepTracker/Services/SleepCoachOrchestrator.swift) combines local rules for sleep patterns, nap transitions and day and night guidance. The app saves plan comparisons locally, so parents can review an estimate without a network connection.

In configured **Debug** builds, the [language model agent](BabySleepTracker/Services/SleepCoachLLMAgent.swift) can use Gemini to explain structured results after the parent grants permission. Release builds disable direct Gemini requests. The [privacy checks](BabySleepTracker/Services/CloudAIPrivacy.swift) also apply when a response returns, so a revoked request cannot repopulate the cache.

## Personalization status

The live Coach uses a [14-day phase model](BabySleepTracker/Agents/Implements/PhaseAgent.swift). A separate [eligibility evaluator](BabySleepTracker/Services/LearningEligibilityEvaluator.swift) checks for at least **seven recent days of sufficiently reliable records**. They can be nonconsecutive. The evaluator checks coverage, integrity and recency before counting a day.

The seven-day policy is implemented but still needs to be connected to live coaching. The planned first assessment will be free. Recording does not start a subscription. Premium purchases and entitlement checks remain planned work.

See the [eligibility model](BabySleepTracker/Models/LearningEligibility.swift) and [product decisions](docs/PRODUCT_DECISIONS.md).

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

Solid lines show runtime connections. Dotted lines show where the eligibility evaluator will connect.

| Area | Main responsibility |
| --- | --- |
| `BabySleepTracker/Views/` | Home, recording sheets, review flows, history, explanations, and plan updates. |
| `BabySleepTracker/ViewModels/` | Focused presentation and review state, including daytime coverage review. |
| `BabySleepTracker/Models/` | Sleep and wake records, evidence types, and eligibility policy/results. |
| `BabySleepTracker/Services/` | Accounting, planning context, recording workflows, provenance, persistence, privacy, and orchestration. |
| `BabySleepTracker/Agents/` | Protocols and implementations for deterministic analysis and guidance. |
| `BabySleepTrackerTests/` and `BabySleepTrackerUITests/` | Domain, persistence, orchestration, and native interaction regressions. |

The app uses Swift, SwiftUI, Foundation, CryptoKit, Keychain, Swift concurrency, XCTest/XCUITest, Swift Package Manager, and the Google Generative AI Swift SDK. Views refresh through `NotificationCenter` when records change. Non-sensitive preferences live in `UserDefaults`.

## Privacy and local storage

Personal profiles, sleep records, observation metadata, recovery information, check-ins, settling observations, plan comparisons, and cached coaching use an authenticated **AES-GCM encrypted vault** with its key stored in **Keychain**. Vault writes are atomic, and the iOS storage implementation requests Complete file protection.

- If the vault is locked, unreadable or corrupt, the app reports that records are unavailable and preserves the existing history.
- Sending data to Gemini requires explicit, revocable permission in supported development builds. Revocation also prevents an older in-flight result from repopulating private coaching state.
- Cloud prompts omit direct identifiers such as names, exact birth dates, and photos. Check-in answers and settling details stay on the device. The remaining sleep information is still treated as personal data.
- Parents can review data use and delete local data after confirmation.
- Onboarding creates a **local profile**. Remote authentication and cloud synchronization are not implemented.

Hardware-specific file protection, lock/unlock behavior, and encrypted backup restoration require physical-device verification before distribution. See [security and data handling](docs/SECURITY.md) for the implementation boundaries and outstanding release checks.

### Family sharing and migration previews

Three development tools explore how a family could share records. They run independently. None connects the app to a production account or uploads the local vault.

| Tool | Scope |
| --- | --- |
| **Family sharing demo** | Debug only. Use synthetic accounts to invite a second parent, accept the invitation, add a sample wake, and revoke access. A third parent should have no access throughout. |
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
| Dependency management | Swift Package Manager. Dependency versions are pinned in `Package.resolved`. |
| CI reference environment | Xcode 16.4 and iOS Simulator 18.5 on macOS 15. |
| CI simulators | iPhone 16 Pro and iPhone SE (3rd generation). |

Build settings are defined in the [Xcode project](BabySleepTracker.xcodeproj/project.pbxproj). The [package lockfile](BabySleepTracker.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) pins external dependencies.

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

To run the shared scheme on the standard CI simulator, use the following command.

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

| Job | GitHub-hosted runner |
| --- | --- |
| Standard · iPhone 16 Pro | `macos-15` (ARM64) |
| Compact · iPhone SE (3rd generation) | `macos-15-intel` |
| Swift CodeQL | `macos-15-intel` |
| Actions, Python and JavaScript/TypeScript CodeQL | `ubuntu-latest` |

Each simulator has a repository-wide queue with one active job. The two devices can run concurrently when runners are available. Swift CodeQL has its own queue. Newer updates cancel superseded runs for the same PR or main push within a workflow.

Merging requires successful full validation on both simulators and the required CodeQL checks. Job summaries, result bundles and UI screenshots help distinguish a test failure from a runner that never started.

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

**Büşra Kalay** · Software Engineer · iOS Developer

[LinkedIn](https://www.linkedin.com/in/busrakalay/) · [GitHub](https://github.com/busrayildiiz)
