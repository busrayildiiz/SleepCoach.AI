<p align="center">
  <img src="BabySleepTracker/Assets.xcassets/TodaySleepZzzCloud.imageset/TodaySleepZzzCloud.png" width="112" alt="" />
</p>
<h1 align="center">SleepCoach.AI</h1>
<p align="center"><strong>Track baby sleep. See what changed the plan.</strong></p>

<p align="center">
  <img alt="iOS 16.2 and later" src="https://img.shields.io/badge/iOS-16.2%2B-242333?logo=apple&amp;logoColor=white" />
  <img alt="Swift 5 language mode" src="https://img.shields.io/badge/Swift-5-C64322?logo=swift&amp;logoColor=white" />
  <img alt="SwiftUI" src="https://img.shields.io/badge/UI-SwiftUI-6745AC" />
  <img alt="Supabase in Debug builds" src="https://img.shields.io/badge/Supabase-Debug-176653?logo=supabase&amp;logoColor=white" />
</p>

SleepCoach.AI is a native iOS app that helps parents record naps and nights, plan the next sleep, and understand why an estimate moved. Recording and guidance work offline with a local profile. No account or API key is required.

[Features](#features) · [How coaching works](#how-coaching-works) · [Engineering decisions](#engineering-decisions) · [Architecture](#application-architecture) · [Family sync](#offline-first-family-sync) · [Quick start](#quick-start) · [Testing](#testing-and-ci)

<p align="center">
  <img src="Screenshots/guide/today.png" width="29%" alt="Home showing the current awake window and a recorded morning nap" />
  <img src="Screenshots/guide/nap.png" width="29%" alt="Live nap with controls to finish sleep or add an awake break" />
  <img src="Screenshots/guide/night.png" width="29%" alt="Dark mode showing a night still in progress after midnight" />
</p>
<p align="center"><em>Today’s plan, a live nap, and overnight tracking. Screens use sample data.</em></p>

## Features

| Parent’s question | What the app shows |
| --- | --- |
| When did my baby last sleep? | **Home** shows the current awake window, naps, and an ongoing night on one timeline. Select a gap to add a missed nap. |
| How long did it take to fall asleep? | **Settling** tracks a live attempt or accepts a duration later. An attempt that ends awake stays separate from sleep time. |
| Did we record everything? | **History** offers day, week, and month views. Parents can correct a wake, review awake breaks, and confirm a day with no naps. |
| Why did the next nap move? | **AI Coach** shows the wake or nap behind the estimate, the rule that applied, and relevant answers from an optional daily check-in. |

<details>
<summary><strong>See how History handles missing records</strong></summary>

<p align="center">
  <img src="Screenshots/guide/history.png" width="32%" alt="Weekly History excludes days without enough records from the average" />
  <img src="Screenshots/guide/day-detail.png" width="32%" alt="Day Detail shows a verified wake and an unknown sleep total" />
</p>

A confirmed morning wake tells the app when the day began. It cannot tell the app whether a nap happened. History keeps missing coverage distinct from a confirmed zero-nap day. Editing a record can reopen a previously completed review.

</details>

## How coaching works

A parent corrects a morning wake from **06:30 to 07:00**. Should the next nap move by half an hour?

It depends on what happened next. If the baby has already finished a nap, that nap’s end may be the best starting point for the next estimate. If the first nap now falls outside the usual window, Coach may leave it out and explain why. A missing entry alone cannot tell us that the baby skipped a nap.

| What the parent sees | What the app does |
| --- | --- |
| The saved time alongside the previous value | Checks whether the wake is linked to the previous night and updates the related observation when appropriate. |
| A revised plan on Home | Recalculates from the available wake, completed naps, age profile, and routine. |
| An explanation in History and AI Coach | Compares saved plans and identifies the observations, check-in context, and timing rule behind the change. |

Sleep estimates support everyday planning. They do not replace pediatric advice.

## Engineering decisions

The hardest part of sleep tracking is deciding **what the app can safely conclude from incomplete records**. That question shapes the UI, the data model, and the division of work between local code and cloud services.

| Decision | Why it matters | Implementation |
| --- | --- | --- |
| Keep calculations independent of screen state | A correction made in History must produce the same totals as one made on Home. | SwiftUI, focused view models, and [domain workflows](#application-architecture) |
| Preserve the source of each observation | A guessed wake time can help with planning but must never count as verified history. | Foundation calendar arithmetic and [observation revisions](#sleep-accounting-and-data-quality) |
| Separate schedule calculation from generated text | Parents can still get a plan offline and inspect what changed it. | [Protocol-based Swift agents](#coaching-architecture) and optional Gemini |
| Check asynchronous results before saving them | An older response can arrive after a correction or consent change. | [Swift concurrency and request identity](#handling-late-responses) |
| Keep a durable record of pending edits | A lost network response leaves the device uncertain whether a write succeeded. | [Swift Package Manager, Supabase, and PostgreSQL](#offline-first-family-sync) |
| Protect records and keys separately | A copied data file should reveal no readable sleep history. | [CryptoKit, Keychain, and iOS file protection](#privacy-and-security) |

## Application architecture

I used **SwiftUI** for the recording screens because the available actions change with the current sleep state. An active nap exposes actions to add a break or finish the session. A past night requires confirmation of the observed times. Both flows reuse recording components while keeping their own validation rules.

The design is **MVVM-inspired**. Home owns its sheet routing, clock, and refresh state. A dedicated view model manages the more involved daytime review. Shared services decide whether a record is valid and what it changes.

```mermaid
flowchart TD
    Home["Home"] --> Workflow["Recording and wake workflows"]
    History["History and Day Detail"] --> Workflow
    Review["Daytime review model"] --> Workflow
    Workflow --> Store["Encrypted local vault"]
    Store --> Facts["Records, revisions and coverage"]
    Facts --> Totals["Sleep accounting"]
    Facts --> Context["Planning context"]
    Totals --> Coach["Coach orchestrator"]
    Context --> Coach
    Coach --> Snapshot["Shared plan and explanation"]
    Snapshot --> UI["Home, History and AI Coach"]
```

**The trade-off.** Keeping presentation state in the view makes a recording flow easy to follow, but Home still coordinates several refresh paths. The most important boundary is that a screen cannot decide on its own whether an earlier observation remains trustworthy.

<details>
<summary><strong>Follow a correction through the code</strong></summary>

1. [SleepListView](BabySleepTracker/Views/SleepListView.swift) or [DayDetailView](BabySleepTracker/Views/DayDetailView.swift) collects an observed time.
2. [SleepWakeTimeWorkflow](BabySleepTracker/Services/SleepWakeTimeWorkflow.swift) checks the date, existing wakes, and links to a recorded night. Ambiguous duplicates require review.
3. [ObservationProvenance](BabySleepTracker/Services/ObservationProvenance.swift) tracks which revisions supported a confirmation. A relevant edit can invalidate that confirmation.
4. [SleepOverviewCalculator](BabySleepTracker/Services/SleepOverviewCalculator.swift) derives the totals. [SleepStateCalculator](BabySleepTracker/Services/SleepStateCalculator.swift) determines the current state and inputs available for planning.
5. [DaytimeCoverageReviewModel](BabySleepTracker/ViewModels/DaytimeCoverageReviewModel.swift) lets the parent review the revised evidence and confirm coverage again.

See the [architecture map](docs/ARCHITECTURE.md) and [dashboard refactoring notes](docs/architecture/sleep-list-view-refactor.md) for the remaining responsibilities of the views.

</details>

## Sleep accounting and data quality

### One night, three questions

A baby sleeps from **21:00 to 06:30** and wakes for **20 minutes at 02:00**. A single duration stored against a calendar date would lose information that different screens need.

| Question | Calculation | Answer |
| --- | --- | --- |
| How much sleep belongs to the night that started yesterday? | Assign the session to its starting Sleep Day and subtract the break. | 9 h 10 min |
| At 03:00, how much sleep has happened since midnight? | Count only the elapsed portion after local midnight, less the break. | 2 h 40 min |
| At noon today, how much of this night falls in the last 24 hours? | Intersect the session with the moving window from noon yesterday to noon today. | 9 h 10 min |

The [accounting logic](BabySleepTracker/Services/SleepOverviewCalculator.swift) works with intervals. Overlapping sleep contributes once, and overlapping awake breaks are subtracted once. The [timeline](BabySleepTracker/Services/SleepTimelineCalculator.swift) can show a night on both sides of midnight without creating a duplicate session.

I use Foundation’s **Calendar** for local day boundaries and explicit reference times for calculations. A local day can be shorter or longer than 24 hours when clocks change. A rolling 24-hour window always measures elapsed time.

### What counts as evidence?

- **Observed time** records what a parent saw. A routine can supply a fallback estimate while the observed time remains unknown.
- **Coverage** answers whether the parent recorded every nap. Confirming an empty day is meaningful. Leaving a day empty says nothing about how much the baby slept.
- **Context** includes optional check-in answers and settling attempts. An attempt that ends awake contributes no sleep. A later retry is a separate observation.

<details>
<summary><strong>Why seven recorded dates do not establish readiness</strong></summary>

The [learning evaluator](BabySleepTracker/Services/LearningEligibilityEvaluator.swift) checks the quality, recency, and integrity of the evidence for each day. Seven sufficiently reliable days can qualify even if they are nonconsecutive. Seven dates with unknown coverage cannot.

Keeping the evaluator independent makes it possible to check a policy change against fixed histories before it affects recommendations. The live Coach still uses the [14-day readiness model](BabySleepTracker/Agents/Implements/PhaseAgent.swift). The seven-day assessment does not yet control live predictions or paid access.

[Eligibility policy](BabySleepTracker/Models/LearningEligibility.swift) · [Boundary cases](BabySleepTrackerTests/LearningEligibilityEvaluatorTests.swift) · [Product decisions](docs/PRODUCT_DECISIONS.md)

</details>

## Coaching architecture

I split coaching into **specialized Swift components** with protocol-defined inputs and outputs. Each agent has a narrow responsibility. The [orchestrator](BabySleepTracker/Services/SleepCoachOrchestrator.swift) coordinates them and assembles an `OrchestratedSnapshot` that the interface can use immediately.

```mermaid
flowchart TD
    Inputs["Age, records, routine and current time"] --> Phase["Phase and readiness"]
    Phase --> Pattern["Pattern analysis when eligible"]
    Inputs --> Context["Observed or fallback timing"]
    Pattern --> Day["Daytime prediction"]
    Pattern --> Night["Bedtime prediction"]
    Context --> Day
    Context --> Night
    Day --> Result["OrchestratedSnapshot"]
    Night --> Result
    Pattern --> Rules["Nap transitions and insights"]
    Rules --> Result
    Result --> Local["On-device plan"]
    Result -.-> Optional["Optional Gemini interpretation · Debug"]
```

| Component | Decision it owns |
| --- | --- |
| Phase and pattern agents | Assess readiness and summarize patterns when the age profile permits analysis. |
| Daytime and nighttime agents | Estimate the next nap and bedtime from the current planning context. |
| Transition and insight agents | Evaluate signs of a changing nap pattern and turn rule results into guidance. |
| [Plan history](https://github.com/busrayildiiz/SleepCoach.AI/blob/71fca17d1dbe999348fa8556426bf1f1dc33d10c/BabySleepTracker/Services/PlanExplanation.swift) | Preserve the inputs and rule behind a decision so a later correction can be explained. |
| [Language model adapter](BabySleepTracker/Services/SleepCoachLLMAgent.swift) | Produce optional natural-language interpretation from structured results. |

**Why protocols?** The orchestrator accepts its agents as dependencies. A test can supply a delayed language model response while keeping the real scheduling logic. That makes timing bugs reproducible without network access. The cost is more interfaces to maintain as the shared snapshot evolves.

### Handling late responses

Swift task cancellation is cooperative. A provider may still finish a request after the parent has changed a record. The app checks that a result still belongs to the current plan before publishing or caching it.

```mermaid
sequenceDiagram
    participant P as Parent
    participant C as Coach
    participant G as Gemini
    C->>G: Request wording for plan A
    P->>C: Correct the morning wake
    C->>C: Recalculate and publish local plan B
    G-->>C: Return wording for plan A
    C->>C: Reject the outdated result
```

<details>
<summary><strong>Four checks before a response can update the screen</strong></summary>

| Check | Failure it prevents |
| --- | --- |
| Request token and cancellation state | A slow request finishes after its replacement. |
| Source fingerprint | The underlying records or profile changed during generation. |
| Vault availability and generation | A response belongs to a previous storage session. |
| Current permission | The parent withdrew consent while the request was in flight. |

The same safeguards apply to cached coaching. Otherwise, an obsolete response could disappear from the current screen and return the next time the app opens.

[Orchestrator regression cases](BabySleepTrackerTests/SleepCoachOrchestratorTests.swift) · [Consent handling](BabySleepTracker/Services/CloudAIPrivacy.swift)

</details>

## Offline-first family sync

**Scope.** Family sync runs in Debug with synthetic accounts and an isolated encrypted vault. The regular app keeps real sleep history on the device. The demo exercises a shared nap across two devices, including offline edits, retries, and revocation.

I put the synchronization logic in a **local Swift package**. The replica depends on storage and transport protocols, so the same conflict rules can run with a simulated server or the Supabase adapter. The app supplies encrypted persistence. PostgreSQL checks membership and record revisions on the server.

```mermaid
sequenceDiagram
    participant A as Parent A
    participant S as PostgreSQL via Supabase
    participant B as Parent B
    Note over A,B: Both devices have a 30-minute nap at revision 1
    A->>A: Queue 45 minutes offline
    B->>B: Queue 60 minutes offline
    A->>S: Submit 45 against revision 1
    S-->>A: Accepted at revision 2
    B->>S: Submit 60 against revision 1
    S-->>B: Revision conflict
    B->>S: Fetch current record
    S-->>B: 45 minutes at revision 2
    B->>B: Ask which duration to keep
```

Keeping **45 minutes** accepts the server’s value without another write. Choosing **60 minutes** submits a new edit against revision 2. If the record changed again, the device asks for a fresh decision. This extra step protects one parent’s correction from being silently overwritten by the other.

<details>
<summary><strong>How the queue survives interruptions and duplicate delivery</strong></summary>

- **Atomic local writes.** The observation and its pending operation are saved together. A restart can recover the edit and the work still owed to the server.
- **Idempotent retries.** If the server commits a change but the response is lost, the device retries with the same operation ID. PostgreSQL checks the stored receipt, caller, and payload before acknowledging a repeat.
- **Deletion markers.** The server retains evidence of a deletion so an older device cannot silently recreate the record.
- **Foreground refresh.** The selected profile refreshes even when the local queue is empty. This lets another parent’s edits arrive. Full snapshots simplify recovery but increase transfer costs as the history grows.

[Replica implementation](https://github.com/busrayildiiz/SleepCoach.AI/blob/9434bde3de2e2b54cdac3a23d6e1994c0baf0cf0/Packages/OfflineSync/Sources/OfflineSync/Replica.swift) · [PostgreSQL write logic](https://github.com/busrayildiiz/SleepCoach.AI/blob/634358eb3f18933e92f04382bdb9f19f55f114dd/supabase/migrations/20261225000200_observations.sql)

</details>

### Authentication and access control

Supabase Auth identifies the account. PostgreSQL checks whether that account can access the requested profile. This separation matters when a parent still has a valid session after the profile owner revokes an invitation or removes access.

Each account and profile has a separate queue and encrypted files. The owner can invite a second parent or revoke access. Revocation blocks future requests. Files already downloaded to another device remain there, which makes offline retention a separate product and privacy decision.

The Debug client keeps session tokens in the device-only Keychain and coordinates concurrent refresh requests. It never stores the password. Signing out stops automatic sync and preserves pending work for that account.

[OfflineSync setup](https://github.com/busrayildiiz/SleepCoach.AI/blob/9434bde3de2e2b54cdac3a23d6e1994c0baf0cf0/Packages/OfflineSync/README.md) · [Supabase schema](https://github.com/busrayildiiz/SleepCoach.AI/blob/634358eb3f18933e92f04382bdb9f19f55f114dd/supabase/README.md) · Both guides are in Turkish.

## Privacy and security

| Protection | Why I used it |
| --- | --- |
| CryptoKit AES-GCM | Encrypts the vault and detects changes to its contents before the app trusts the data. |
| Keychain and iOS file protection | Keep the encryption key separate from the encrypted records and restrict access while the device is locked. |
| Atomic file replacement | Keeps the previous file intact if writing a replacement fails before commit. |
| Explicit unavailable state | A locked or unreadable vault must never appear to be an empty history that the app can overwrite. |

The [vault](BabySleepTracker/Services/SecureDataStore.swift) holds profiles, sleep records, check-ins, and plan history. Parents can delete local data from Settings.

Gemini requires separate, revocable consent in Debug builds. Prompts exclude names, exact birth dates, photos, check-in answers, and settling details. The remaining sleep information is still personal. Coaching permission does not authorize backup or family sharing.

[Security and data handling](docs/SECURITY.md) documents the remaining physical-device checks.

## Quick start

Use macOS with Xcode and an iOS 16.2 or later simulator. CI uses Xcode 16.4 with iOS 18.5.

```bash
git clone https://github.com/busrayildiiz/SleepCoach.AI.git
cd SleepCoach.AI
open BabySleepTracker.xcodeproj
```

1. Let Xcode resolve the Swift packages.
2. Select the **BabySleepTracker** scheme and an installed simulator.
3. Press **⌘R** and create a local profile.

**Try a correction.** Record a completed night with a morning wake. Open the wake date in History, correct the time, and review the linked night and updated forecast.

## Testing and CI

I use **XCTest** for rules that depend on precise timestamps, record revisions, and the order in which requests finish. **XCUITest** covers what a parent can actually do on screen, including confirmation, cancellation, and corrections on a compact device.

| Risk | Regression coverage |
| --- | --- |
| A night crosses midnight and appears twice | [History presentation](BabySleepTrackerTests/HistoryPresentationTests.swift) checks that live progress keeps the original night intact. |
| A save fails between a night and its linked wake | [Vault tests](BabySleepTrackerTests/SecureDataStoreTests.swift) check that neither half is published on its own. |
| A provider ignores cancellation | [Orchestrator tests](BabySleepTrackerTests/SleepCoachOrchestratorTests.swift) check that an older result cannot replace a newer cache entry or clear its loading state. |
| A week of incomplete entries looks like enough data | [Eligibility tests](BabySleepTrackerTests/LearningEligibilityEvaluatorTests.swift) distinguish verified days from calendar dates. |

Use **Product → Test** with the shared **BabySleepTracker** scheme in Xcode.

GitHub Actions runs app-hosted unit tests for draft pull requests and the full scheme on **iPhone 16 Pro** and **iPhone SE (3rd generation)** for ready pull requests. Separate queues let the two screen sizes run concurrently while limiting each device configuration to one active job across the repository. Swift CodeQL uses a separate Intel runner to reduce contention for the ARM runners used by the simulators.

[CI guide](docs/CI.md) · [iOS workflows](https://github.com/busrayildiiz/SleepCoach.AI/actions/workflows/ios-ci.yml) · [CodeQL](https://github.com/busrayildiiz/SleepCoach.AI/actions/workflows/codeql.yml)

## Roadmap

- Connect verified recording quality to the first personalized assessment.
- Review additional nap and bedtime adjustments with pediatric specialists.
- Validate consent, account deletion, and restoration before enabling family sync for real records.
- Verify device locking, encrypted backup recovery, and the full parent journey on physical devices.

## Author

**Büşra Kalay** · Software Engineer & iOS Developer

[LinkedIn](https://www.linkedin.com/in/busrakalay/) · [GitHub](https://github.com/busrayildiiz)
