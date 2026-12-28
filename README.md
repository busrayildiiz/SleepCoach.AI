# SleepCoach.AI

**A native SwiftUI baby sleep tracker with a rule-based coaching architecture.**

SleepCoach.AI helps parents record sleep, plan the rest of the day, and correct past entries. A missing nap entry can mean that no nap happened or that a parent has yet to record it. The app keeps those cases separate when it summarizes a day and evaluates the evidence for coaching.

Recording, history, rule-based guidance, and encrypted storage work locally. The app includes an evaluator for learning eligibility. Connecting it to personalized coaching is a planned step, along with production cloud AI and subscription purchases.

[Getting started](#getting-started) · [Capabilities](#current-capabilities) · [Architecture](#architecture) · [Personalization status](#personalization-status) · [Testing](#testing-and-continuous-integration)

## Interface previews

<p align="center">
  <img src="Screenshots/home.png" alt="SleepCoach.AI Home dashboard development preview" width="260" />
  <img src="Screenshots/aicoach.png" alt="SleepCoach.AI AI Coach development preview" width="260" />
</p>

These previews show an earlier development build. Recording and review interfaces continue to evolve.

## Current capabilities

- **Recording** — Start or finish a nap or night, add awake intervals, and correct past sessions using shared recording controls. Home and History show the progress of an ongoing nap.
- **Home and Coach** — Review the current sleep state, today's plan, and bedtime guidance. Open a contextual Coach explanation to see which observations or routine assumptions informed an estimate.
- **Plan history** — Compare the current plan with an earlier one. Review which wake correction, sleep entry, check-in answer, or planning rule contributed to a change.
- **Settling attempts** — Record when settling began, including attempts that ended without sleep. History shows a later retry separately and excludes conflicting intervals from comparisons.
- **History** — Inspect a day, correct a morning wake, or explore weekly and monthly patterns. Home, History, Day Detail, and Daytime Review use a consistent summary for saved wake times.
- **Daytime coverage** — Review naps, add missing entries, confirm a complete day with or without naps, and withdraw a previous confirmation.
- **Daily check-in** — Optionally record context such as settling, feeding, and changes in routine. Parents can edit their answers. These answers provide context for Coach without creating sleep events or confirming coverage.
- **Local profiles** — Create a parent and baby profile, keep private records in an encrypted vault, and delete local data from Settings.

The [recording workflow](BabySleepTracker/Services/SleepRecordingFlow.swift), [wake workflow](BabySleepTracker/Services/SleepWakeTimeWorkflow.swift), [daytime review model](BabySleepTracker/ViewModels/DaytimeCoverageReviewModel.swift), and [daily check-in](BabySleepTracker/Services/DailySleepCheckIn.swift) define how these changes are saved.

## Engineering highlights

### Sleep accounting with explicit boundaries

Night sleep belongs to the Sleep Day on which it starts, even when it continues past midnight. A separate rolling 24-hour calculation measures sleep within a moving time window.

Accounting merges overlapping intervals and subtracts valid attached awake intervals. Provisional or incomplete totals remain distinguishable from comparable completed totals. Planning can use an observed wake, a completed nap boundary, or a routine fallback while retaining the source and uncertainty of that information.

For example, a night from 21:00 to 06:00 with a 20-minute awake interval contributes **8 hours 40 minutes** to the Sleep Day on which it began. A rolling window counts only the portion of sleep inside its boundaries. An open session stays provisional until someone records its end.

See [sleep accounting and overview calculations](BabySleepTracker/Services/SleepOverviewCalculator.swift), [sleep state and planning context](BabySleepTracker/Services/SleepStateCalculator.swift), and the [orchestrator](BabySleepTracker/Services/SleepCoachOrchestrator.swift).

### Reviewable evidence and historical corrections

A parent can select a past date in History, choose a wake time, and confirm that they observed it. Changing the selection clears confirmation. When a correction would also change a linked night, the editor asks the parent to approve both changes.

```mermaid
flowchart TD
    Wake["Past morning wake"] -->|Missing or standalone| Observe["Confirm the time"]
    Wake -->|Linked to a night| Pair["Approve both edits"]
    Wake -->|Duplicate entries| Resolve["Stop and review duplicates"]
    Observe --> Check["Recheck record revisions"]
    Pair --> Check
    Check -->|Current| Save["Save and refresh the day"]
    Check -->|Changed| Review["Review the latest records"]
```

A coverage confirmation applies to a specific set of records and day boundaries. Editing a relevant record can require a fresh review. For example, a parent may know they logged both naps but be unsure when the first one ended. The app tracks coverage and timestamp verification separately. If a write is interrupted, recovery preserves the pending operation.

See the [wake editor](BabySleepTracker/Views/DayDetailView.swift), [observation provenance and recovery](BabySleepTracker/Services/ObservationProvenance.swift), and [daytime review interface](BabySleepTracker/Views/DaytimeCoverageReviewView.swift).

### Deterministic guidance and controlled language generation

Protocol-based agents handle phase information, sleep patterns, daytime and nighttime guidance, nap transitions, and rule-based insights. `SleepCoachOrchestrator` combines their outputs into shared presentation state.

The [plan history](BabySleepTracker/Services/PlanExplanation.swift) keeps comparisons in the encrypted vault. For example, after a morning wake correction, a parent can compare the previous nap estimate with the revised one. [Local outcome summaries](BabySleepTracker/Services/SleepLearning.swift) compare estimates with observed sleep onset. These summaries are descriptive. Automatic schedule changes and rescue-nap recommendations remain disabled pending [pediatric review](docs/PEDIATRIST_SORULARI.md).

The LLM integration adds natural-language interpretation over the structured analytics. Request identity, cancellation, stale-result checks, permission state, and storage generations constrain when an asynchronous result can be published or cached.

Direct Gemini requests require a configured **Debug** build and explicit consent. **Release** builds keep local tracking and deterministic guidance available with direct Gemini requests disabled.

See the [orchestrator](BabySleepTracker/Services/SleepCoachOrchestrator.swift), [LLM agent](BabySleepTracker/Services/SleepCoachLLMAgent.swift), and [cloud AI privacy boundary](BabySleepTracker/Services/CloudAIPrivacy.swift).

## Personalization status

The intended personalization model requires **at least seven recent, sufficiently valid recording days** before the first personalized assessment. Those days need not be consecutive. Elapsed calendar time and the number of dates containing records are insufficient on their own.

| Component | Current status |
| --- | --- |
| Trusted observation capture and correction | Implemented, including provenance, historical wake recovery, and parent-confirmed daytime coverage. |
| Learning-eligibility evaluator | Implemented as a pure domain component. It evaluates evidence quality, day boundaries, integrity, and recency using a versioned policy. |
| Verified eligibility in the live coaching flow | Pending integration. The evaluator does not itself activate predictions, change the UI, or grant subscription access. |
| First personalized assessment | Intended to be available without purchasing Premium once sufficient valid data exists. The complete delivery lifecycle is pending. |
| Premium coaching and detailed predictions | Purchase and entitlement integration remain planned work. |

The [History comparison model](BabySleepTracker/Views/HistoryPresentation.swift) requires at least four recorded days per week or fourteen per month to compare two periods. These thresholds apply only to descriptive comparisons.

The current Coach still contains a separate [legacy 14-day phase/readiness model](BabySleepTracker/Agents/Implements/PhaseAgent.swift). The seven-valid-day evaluator has not yet replaced that tracked-day logic.

Basic recording and initial guidance form the free entry experience. This is not an Apple subscription free trial, and recording does not automatically enroll a user in a subscription.

The [eligibility model](BabySleepTracker/Models/LearningEligibility.swift) and [evaluator](BabySleepTracker/Services/LearningEligibilityEvaluator.swift) define the implemented foundation. The [product decisions](docs/PRODUCT_DECISIONS.md) record the intended commercial model and identify the baseline for each implementation snapshot.

## Architecture

The app uses an MVVM-inspired SwiftUI architecture. Views own presentation state and coordinate domain workflows, while focused calculators, persistence adapters, and protocol-based agents provide testable boundaries.

```mermaid
flowchart TD
    UI["Recording and review"] --> Vault[("Encrypted local vault")]
    Vault --> Accounting["Sleep accounting"]
    Vault --> Evidence["Observation evidence"]
    Accounting --> Rules["Rule-based coaching"]
    Rules --> State["Home and Coach"]
    Rules -->|Debug with consent| LLM["Gemini interpretation"]
    LLM --> State
    Evidence -.-> Eligibility["Eligibility evaluator"]
    Eligibility -.-> Rules
```

Solid arrows show data flow in the app. Dashed arrows mark the work needed to supply verified evidence to the evaluator and apply its decisions in Coach.

| Area | Main responsibility |
| --- | --- |
| `BabySleepTracker/Views/` | Home, recording sheets, review flows, history, explanations, and settings. |
| `BabySleepTracker/ViewModels/` | Focused presentation and review state, including daytime coverage review. |
| `BabySleepTracker/Models/` | Sleep and wake records, evidence types, and eligibility policy/results. |
| `BabySleepTracker/Services/` | Accounting, planning context, recording workflows, provenance, persistence, privacy, and orchestration. |
| `BabySleepTracker/Agents/` | Protocols and implementations for deterministic analysis and guidance. |
| `BabySleepTrackerTests/` and `BabySleepTrackerUITests/` | Domain, persistence, orchestration, and native interaction regressions. |

**Technology** — Swift, SwiftUI, Foundation, CryptoKit, Keychain, Swift concurrency, XCTest/XCUITest, Swift Package Manager, and the Google Generative AI Swift SDK. `NotificationCenter` coordinates record refreshes. `UserDefaults` stores non-sensitive preferences.

## Privacy and local storage

Personal profiles, sleep records, observation metadata, recovery information, and cached coaching use an authenticated **AES-GCM encrypted vault** with its key stored in **Keychain**. Vault writes are atomic, and the iOS storage implementation requests Complete file protection.

- If the vault is locked, unreadable, or corrupt, the app reports that storage is unavailable and preserves the existing history.
- Cloud coaching requires explicit, revocable permission in supported development builds. Revocation prevents an older in-flight result from repopulating private coaching state.
- Cloud prompts omit direct identifiers such as names, exact birth dates, and photos. The remaining sleep information is still personal data.
- Settings provides a confirmed local-data deletion flow and an explanation of actual data use.
- Onboarding creates a local profile. A separate [migration preview](https://github.com/busrayildiiz/SleepCoach.AI/blob/540fdab640be7600f02a2871dc6db21cfadb854f/docs/BULUT_GECISI.md) can check records locally without uploading them. Consent to cloud coaching grants no permission to back up records.

**Family sharing is experimental.** The [Debug demo](https://github.com/busrayildiiz/SleepCoach.AI/blob/540fdab640be7600f02a2871dc6db21cfadb854f/BabySleepTracker/Services/FamilyDemo.swift) under **Settings → Family sharing** uses sample accounts in memory and has no access to the local vault. The [PostgreSQL prototype](https://github.com/busrayildiiz/SleepCoach.AI/blob/540fdab640be7600f02a2871dc6db21cfadb854f/backend/family/README.md) tests invitations and access revocation with synthetic data. Production sign-in and synchronization of family records are still planned.

Hardware-specific file protection, lock/unlock behavior, and encrypted backup restoration require physical-device verification before distribution. See [security and data handling](docs/SECURITY.md) for the implementation boundaries and outstanding release checks.

## Getting started

### Requirements

| Requirement | Configuration |
| --- | --- |
| Development host | macOS with Xcode. |
| iOS deployment target | iOS 16.2. |
| Language mode | Swift 5 language mode. |
| Dependency management | Swift Package Manager with the committed [package lockfile](BabySleepTracker.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved). |
| CI reference environment | Xcode 16.4 and iOS Simulator 18.5. |
| Standard simulator | iPhone 16 Pro on `macos-15` (Apple silicon). |
| Compact simulator | iPhone SE (3rd generation) on `macos-15-intel` (Intel). |

The [Xcode project](BabySleepTracker.xcodeproj/project.pbxproj) defines the build settings. The CI versions above identify the environment used for reproducible checks.

```bash
git clone https://github.com/busrayildiiz/SleepCoach.AI.git
cd SleepCoach.AI
open BabySleepTracker.xcodeproj
```

1. Allow Xcode to resolve the Swift packages.
2. Select the **BabySleepTracker** scheme and an installed iOS simulator.
3. Run the app and create a local profile.

Local tracking and deterministic guidance do not require a cloud-provider credential. Optional Debug cloud coaching follows the configuration and consent boundaries in [SECURITY.md](docs/SECURITY.md). Keep provider credentials out of the distributed app.

## Testing and continuous integration

The shared [BabySleepTracker scheme](BabySleepTracker.xcodeproj/xcshareddata/xcschemes/BabySleepTracker.xcscheme) includes both XCTest and XCUITest targets. In Xcode, use **Product → Test** or **⌘U** with the selected simulator.

Run the same scheme from the command line with the standard CI simulator installed.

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

Regression coverage includes accounting across midnight, awake intervals, unresolved sessions, morning-wake synchronization, evidence invalidation, historical corrections, storage failures, privacy permissions, and important recording/review interactions.

### What runs on a pull request

**Drafts** run app-hosted XCTest on the standard simulator. An optional [UI checkpoint](.github/workflows/ios-ui-checkpoint.yml) can collect screenshots and results for a specific draft revision. Both provide early feedback. Only full validation can satisfy the merge checks.

**Ready pull requests** run the complete scheme on both simulators with coverage enabled. In the [shared build workflow](https://github.com/busrayildiiz/SleepCoach.AI/blob/b7e4f3b598b6b76f1ffa5594abd229887e187a1e/.github/workflows/ios-test.yml), each architecture runs `build-for-testing` once. As soon as its build finishes, four independent jobs can restore the matching products and run `test-without-building`. The two devices can progress independently.

```mermaid
flowchart TD
    PR["Ready pull request"] --> Standard["Build for iPhone 16 Pro"]
    PR --> Compact["Build for iPhone SE"]
    Standard --> S["4 groups on Apple silicon"]
    Compact --> C["4 groups on Intel"]
    S --> Gate["Verify all 8 groups"]
    C --> Gate
    Gate --> Checks["GitHub merge requirements"]
    PR --> Security["CodeQL analysis"]
    Security --> Checks
```

| Group on each simulator | Coverage |
| --- | --- |
| `review` | Daytime coverage, privacy, and recording an awake interval. |
| `navigation` | Home dashboard, sleep hero, and selected plan and wake navigation scenarios. |
| `plan` | Longer plan interactions, accessibility, appearance changes, and saving an active nap. |
| `remaining` | The unit tests and every scheme test outside the first three selections. |

The [group filters](https://github.com/busrayildiiz/SleepCoach.AI/blob/b7e4f3b598b6b76f1ffa5594abd229887e187a1e/.github/scripts/full-shards.py) compute `remaining` by excluding the other selections. New tests in the shared scheme therefore run even before they receive a specific assignment. GitHub schedules the groups in parallel as machines become available. Each job runs tests serially inside its simulator.

The `merge-validation` check requires successful classification and full results on both devices. The two `build-and-test` compatibility checks report that outcome. A cancelled or failed group blocks the merge while the other groups can finish.

### After a merge

A squash merge creates a new commit ID even when every file matches the tested revision. On a normal push to `main`, the [validation check](https://github.com/busrayildiiz/SleepCoach.AI/blob/b7e4f3b598b6b76f1ffa5594abd229887e187a1e/.github/scripts/check-main-validation.js) verifies the merged PR, previous base, source revision, and exact Git tree recorded by the successful merge check. The latest PR run must also show all eight groups passing.

When the evidence matches, the workflow summary links to the original run and the simulator jobs stay idle. A different tree, a direct push, missing evidence, or an API error triggers full validation. Merge queues, `v*` tags, and manual runs also use full validation. CodeQL scans Swift, GitHub Actions, Python, and JavaScript/TypeScript independently on PRs and on `main`.

### Reading a run and retrying a job

- **Queue delays** — Check whether GitHub assigned a runner. If capacity prevented a job from starting and the revision is unchanged, rerun that job and its dependent checks. Successful groups retain their results.
- **Build products** — Each shared archive belongs to one workflow run and simulator. The [restore script](https://github.com/busrayildiiz/SleepCoach.AI/blob/b7e4f3b598b6b76f1ffa5594abd229887e187a1e/.github/scripts/ios-products.sh) checks the revision, architecture, simulator class, Xcode version, and test plan. Products expire after seven days. Rebuild the affected device and its dependent groups if the archive has expired.
- **Test failures** — Inspect the failing case and its screenshot or `.xcresult` bundle. Compact can retry a recognized Accessibility initialization failure once before any suite starts. Assertion failures require investigation.
- **Timing** — Read the slowest UI cases in each job summary. Separate queue time, compilation, product transfer, and test execution when comparing runs. Logs, results, and screenshots are retained for 30 days.

Follow [iOS CI](https://github.com/busrayildiiz/SleepCoach.AI/actions/workflows/ios-ci.yml) and [CodeQL](https://github.com/busrayildiiz/SleepCoach.AI/actions/workflows/codeql.yml) on GitHub. The [CI guide](docs/CI.md) covers local checks, test selection, and artifact access. The [workflow](.github/workflows/ios-ci.yml) and [native test runner](.github/workflows/ios-test.yml) define the executable steps.

## Next milestones

1. Connect verified Home and History observations to the learning-eligibility evaluator.
2. Deliver the first personalized assessment and connect verified eligibility to the relevant coaching and prediction decisions.
3. Implement the production AI service and Premium purchase/entitlement lifecycle.
4. Validate the complete parent journey through interface refinement, physical-device checks, and a focused beta before App Store preparation.

Production family synchronization will also require account verification, profile-level access control, and tested recovery across devices.

## Project documentation

- [Security and data handling](docs/SECURITY.md)
- [CI workflows and validation](docs/CI.md)
- [Product decisions](docs/PRODUCT_DECISIONS.md)
- [Architecture map](docs/ARCHITECTURE.md)
- [Local migration preview](https://github.com/busrayildiiz/SleepCoach.AI/blob/540fdab640be7600f02a2871dc6db21cfadb854f/docs/BULUT_GECISI.md) and [cloud data contract](https://github.com/busrayildiiz/SleepCoach.AI/blob/540fdab640be7600f02a2871dc6db21cfadb854f/docs/BULUT_VERI_SOZLESMESI.md) (Turkish)
- [Dashboard extraction notes](docs/architecture/sleep-list-view-refactor.md)
- [Repository contribution instructions](AGENTS.md)

Some detailed documents preserve implementation snapshots from earlier revisions. Their dated status sections should be read alongside the current source.

## Author

**Büşra Kalay** — Software Engineer · iOS Developer

[LinkedIn](https://www.linkedin.com/in/busrakalay/) · [GitHub](https://github.com/busrayildiiz)
