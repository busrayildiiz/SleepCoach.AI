# SleepCoach.AI

SleepCoach.AI is a native SwiftUI baby sleep tracking app that helps parents log naps, night sleep, wake-up times, and wake periods. The AI Coach explains the next nap or bedtime estimate and shows which observations support it.

The app combines a calm daily tracking experience with an agent-based prediction system. Sleep calculations run on the device, so a parent can record a wake-up and see the updated plan offline.

---

## Overview

SleepCoach.AI is designed for parents who want a simple but intelligent way to understand their baby's sleep patterns.

The app supports day naps, night sleep, ongoing sleep sessions, wake-up logging, wake periods, daily summaries, bedtime guidance, and an AI Coach experience that explains what to do next and why.

The product goal is to make baby sleep tracking feel clear and calm. A parent can see the next step at a glance and open the reasoning behind it when they need more detail.

SleepCoach.AI uses an agent-based prediction architecture where independent components analyze sleep phases, patterns, daily context, and data quality. The orchestrator combines their results into one snapshot. The app uses the same snapshot for the next recommendation and its explanation.

[Architecture](#architecture-diagram) · [AI pipeline](#ai-pipeline) · [Wake-up logic](#wake-up--night-sleep-state-machine) · [Data flow](#data-flow) · [Engineering decisions](#engineering-decisions) · [Testing](#testing-strategy) · [Roadmap](#roadmap)

---

## Screenshots

<p align="center">
  <a href="Screenshots/home.png"><img src="Screenshots/home.png" alt="Home with an active nap, elapsed sleep and controls to finish the nap or add an awake interval" width="30%" /></a>
  <a href="Screenshots/history.png"><img src="Screenshots/history.png" alt="History with a selected day, sleep overview and live nap progress" width="30%" /></a>
  <a href="Screenshots/aicoach.png"><img src="Screenshots/aicoach.png" alt="AI Coach in dark mode with current sleep guidance and the Reasoning tab" width="30%" /></a>
</p>

**Home · History · AI Coach**

Home shows an active nap, History places sleep in the context of a day, and Coach explains what to record when the baby wakes.

<details>
<summary>Day detail, linked wake correction, and Coach reasoning</summary>

<p align="center">
  <a href="Screenshots/day-detail.png"><img src="Screenshots/day-detail.png" alt="Day detail with the saved morning wake and its verification status" width="30%" /></a>
  <a href="Screenshots/linked-wake.png"><img src="Screenshots/linked-wake.png" alt="Confirmation before changing both a morning wake and the linked night end" width="30%" /></a>
  <a href="Screenshots/reasoning.png"><img src="Screenshots/reasoning.png" alt="Coach Reasoning with the planning source, recording coverage and decision flow" width="30%" /></a>
</p>

</details>

Captured with synthetic profiles on the iPhone SE (3rd generation) simulator in the [navigation UI tests](https://github.com/busrayildiiz/SleepCoach.AI/actions/runs/52257760132/job/161682248768). Each image opens at full resolution.

---

## Technology Stack

- Swift and SwiftUI
- MVVM-inspired architecture
- Agent-based prediction architecture with injectable Swift protocols
- Foundation calendars and Swift concurrency
- CryptoKit AES-GCM and Keychain for private data, `UserDefaults` for preferences
- NotificationCenter-based refresh flow
- XCTest and XCUITest
- Swift Package Manager and the Google Generative AI Swift SDK
- GitHub Actions and CodeQL

---

## SleepListView Refactoring

[`SleepListView`](BabySleepTracker/Views/SleepListView.swift) remains the SwiftUI integration point. It owns `@State`, UI lifecycle and callbacks, notification subscriptions, sheet presentation, and assignment of calculator and workflow results back into view state. It also coordinates when the orchestrator regenerates its snapshot.

| Extracted component | Responsibility |
| --- | --- |
| [`SleepOverviewCalculator`](BabySleepTracker/Services/SleepOverviewCalculator.swift) | Overview metrics, Sleep Day totals and rolling 24-hour accounting. |
| [`SleepTimelineCalculator`](BabySleepTracker/Services/SleepTimelineCalculator.swift) | Semantic timeline assembly for recorded intervals. |
| [`SleepStateCalculator`](BabySleepTracker/Services/SleepStateCalculator.swift) | Active sleep, unresolved sessions, and the source of the current planning boundary. |
| [`SleepRecordPersistence`](BabySleepTracker/Services/SleepRecordPersistence.swift) and [`DailyWakeRecordPersistence`](BabySleepTracker/Services/DailyWakeRecordPersistence.swift) | Reading and saving sleep records and daily wake observations. |
| [`SleepListSheetRouter`](BabySleepTracker/Views/SleepListSheetRouter.swift) | Sheet routing and callback wiring. |
| [`SleepWakeTimeWorkflow`](BabySleepTracker/Services/SleepWakeTimeWorkflow.swift) | Wake-time normalization, qualifying night closure, linked corrections, and recovery. |

The wake workflow runs independently of SwiftUI view state, `NotificationCenter`, and `SleepCoachOrchestrator`. Tests can supply the calendar, observations, and storage directly. The dashboard still owns its records even though a separate `SleepListViewModel` exists in the project. See the [extraction guide](docs/architecture/sleep-list-view-refactor.md) for the original refactoring decisions.

---

## Production-First Engineering Status

The project prioritizes data integrity, predictable behavior, maintainability, and testability. A parent should be able to correct yesterday's records without silently changing today's observations or losing the explanation for an earlier plan.

- **Orchestration** — The orchestrator compares new sleep totals with the previous snapshot when choosing a coaching trigger. Notification coalescing limits duplicate work. A manual refresh uses the records that belong to its snapshot.
- **Asynchronous safety** — Request tokens, cancellation, a fingerprint of the source data, and the vault generation prevent a delayed response from overwriting a newer result. Revoking consent clears cached cloud guidance and invalidates pending requests.
- **Recovery** — Interrupted saves remain recoverable. The app checks revisions before publishing observation evidence and reports unreadable storage as unavailable.
- **Learning** — The evaluator for verified days exists. Integrating its output with the coaching and purchase flows remains on the roadmap.

### Personalization status

The intended personalization model requires **at least seven recent, sufficiently valid recording days** before the first personalized assessment. Those days need not be consecutive. Elapsed calendar time and the number of dates containing records are insufficient on their own.

**Learning progress and first summary.** Open the amber progress row on Home or scroll to the sunrise in AI Coach. Select a day to check its wake times and daytime coverage. The summary needs seven complete days in the past 21, including three in the past seven and one in the past three.

| Component | Current status |
| --- | --- |
| Trusted observation capture and correction | Implemented, including provenance, historical wake recovery, and parent-confirmed daytime coverage. |
| Learning-eligibility evaluator | Implemented as a pure domain component. It evaluates evidence quality, day boundaries, integrity, and recency using a versioned policy. |
| On-device sleep summary | **View free summary** opens a coach’s letter based on the latest seven qualifying days. Tap the first-nap observation or daily averages to inspect the dates and records. The letter updates as records change, independently of prediction and purchase eligibility. |
| Verified eligibility in the live coaching flow | Pending integration. The evaluator does not itself activate predictions, change the UI, or grant subscription access. |
| First personalized assessment | Intended to be available without purchasing Premium once sufficient valid data exists. The complete delivery lifecycle is pending. |
| Premium coaching and detailed predictions | Purchase and entitlement integration remain planned work. |

The [History comparison model](BabySleepTracker/Views/HistoryPresentation.swift) requires at least four recorded days per week or fourteen per month to compare two periods. These thresholds apply only to descriptive comparisons.

The current Coach still contains a separate [legacy 14-day phase/readiness model](BabySleepTracker/Agents/Implements/PhaseAgent.swift). The seven-valid-day evaluator has not yet replaced that tracked-day logic.

Basic recording and initial guidance form the free entry experience. This is not an Apple subscription free trial, and recording does not automatically enroll a user in a subscription.

The [eligibility model](BabySleepTracker/Models/LearningEligibility.swift) and [evaluator](BabySleepTracker/Services/LearningEligibilityEvaluator.swift) define the implemented foundation. The [product decisions](docs/PRODUCT_DECISIONS.md) record the intended commercial model and identify the baseline for each implementation snapshot.

---

## Core Features

- **Sleep session logging** — Track day naps and night sleep with start time, duration, and ongoing state.

- **Wake-up tracking** — Log an observed morning wake, recover a missing past wake, or correct a saved time. A linked correction asks for confirmation before changing both records.

- **Adjust recording times** — For morning wake and Finish Nap, drag the minute ruler or use the five-minute buttons. In a nap or night sleep, tap **Start** or **End** to reveal the ruler for that time. Release to apply the preview without changing the date. Tap the pencil for the date and time picker. Use **Still sleeping** to leave an end open. Start settling or enter minutes below the sleep card to track time before sleep.

- **Wake periods** — Add awake intervals inside naps or night sleep and subtract them from net sleep.
  In **Add Awake Break**, choose the wake time and a duration of 5, 10, 15, 20 or 30 minutes. Adjust by one minute or edit the return to sleep directly. Moving the wake time keeps the duration. If you entered a specific return time, check it again after moving the start. The sheet shows the new net sleep for a completed session, including breaks that cross midnight.

- **Smart home dashboard** — See the next nap, bedtime window, daily rhythm, wake-up status, and sleep summary. Open the guidance for a specific sleep to see the assumptions behind it.

- **Home tour and sleep arc** — New local profiles can skip the four-step guide or tap anywhere to advance each explanation. A pale sun or moon means the actual time is still missing. Tap a forecast for its basis or the awake heading to switch to elapsed time.

- **Quick sleep actions** — During night sleep, tap Woke up and then Back asleep to log a waking of at least one minute. A running timer can resume after unlocking the phone while the app stays in memory. After a full restart, add the earlier waking from View details. Undo is available for up to 30 minutes after a nap ends and five minutes after a waking ends. Locking the app or changing the records clears Undo.

- **Night appearance** — An active night switches the app to dark mode. Morning confirmation restores the selected System, Dark or Light preference. Forecasts and naps leave appearance unchanged.

- **Ongoing sleep support** — Keep a nap or night active until its end is recorded. Follow the live nap from Home or History. An eligible morning wake can close the corresponding night.

- **AI Coach** — Switch between **Coach** and **Reasoning** to inspect the recommendation, its source, recording coverage, and decision flow.
  Coach shows the next action first. Tap the question beneath it to see which observation, routine or missing record shaped the advice. Reasoning opens one short answer at a time and keeps the schedule on Coach. The sun opens its eyes on the first interaction with the coach and stays awake for the session.

- **History and day detail** — Review earlier dates, add or correct records, and compare weeks or months with sufficient observations. Home, History, Day Detail, and Daytime Review share a consistent summary of a saved wake.
- **History timelines** — Tap a sleep or awake interval in Day to inspect it. Week aligns seven days from 6 a.m. to 8 a.m. the next day. Tap the average to see which days were excluded. The chart window does not shorten recorded durations.
- **Monthly sleep map** — Switch between Total, Night and Naps. Select a date to preview its records, then tap the preview to open Day. The summary uses complete days only. Colors describe recorded duration, without setting sleep targets.

- **Daytime coverage and daily check-in** — Confirm that all naps are present, including a day with zero naps, or withdraw a previous confirmation. Optional [check-in answers](BabySleepTracker/Services/DailySleepCheckIn.swift) about settling, feeding, and routine changes give Coach context without creating observations.

- **Plan history and settling attempts** — Compare a revised plan with its earlier estimate. Record attempts that ended without sleep and review a later retry separately. Conflicting intervals stay out of comparisons.

---

## Architecture Diagram

The app starts in `BabySleepTrackerApp`. `RootView` handles local onboarding, then `ContentView` connects tracking, History, Coach, and Settings. Each agent is a Swift component with a focused responsibility.

```mermaid
flowchart TD
    UI["SleepCoach.AI · SwiftUI"]
    UI --> Home["Home dashboard"]
    UI --> History["History and day detail"]
    UI --> Settings["Settings"]
    Home --> Forms["Add and edit sheets"]
    History --> Forms
    Forms --> Records["Sleep records and breaks"]
    Forms --> Wakes["Daily wake records"]
    Records --> Vault[("Encrypted local vault")]
    Wakes --> Vault
    Settings -->|Profile| Vault
    Vault -->|Records and planning context| Orchestrator["SleepCoachOrchestrator"]
    Orchestrator --> Phase["Phase Agent<br/>Pattern Agent<br/>Insight Agent"]
    Orchestrator --> Prediction["Daytime Prediction Agent<br/>Night Prediction Agent"]
    Orchestrator --> Transition["Nap Transition Agent<br/>Overtired Calculator"]
    Phase --> Snapshot["OrchestratedSnapshot"]
    Prediction --> Snapshot
    Transition --> Snapshot
    Snapshot --> Dashboard["Home guidance"]
    Snapshot --> Coach["AI Coach"]
    Snapshot -->|Debug with consent| LLM["LLM Coach Agent"]
    LLM -->|Validated coaching text| Coach
```

### Agent responsibilities

| Component | Decision or output |
| --- | --- |
| [Phase Agent](BabySleepTracker/Agents/Implements/PhaseAgent.swift) | Describes the current phase and readiness using age, tracked days, and available anchors. |
| [Pattern Agent](BabySleepTracker/Agents/Implements/PatternAgent.swift) | Extracts patterns from recorded sleep and wake times when the age gate permits it. |
| [Daytime Prediction Agent](BabySleepTracker/Agents/Implements/DaytimePredictionAgent.swift) | Calculates the next nap estimate and its window using the planning context. |
| [Night Prediction Agent](BabySleepTracker/Agents/Implements/NightPredictionAgent.swift) | Estimates the bedtime window. |
| [Nap Transition Agent](BabySleepTracker/Agents/Implements/NapTransitionAgent.swift) | Evaluates signs of a change in nap count. |
| [Overtired Calculator](BabySleepTracker/Agents/Implements/OvertiredCalculator.swift) | Supplies the last-nap cutoff and evaluates comparable rolling sleep totals. |
| [Insight Agent](BabySleepTracker/Agents/Implements/InsightAgent.swift) | Builds rule-based insights from the evaluated phase and pattern. |
| [LLM Coach Agent](BabySleepTracker/Services/SleepCoachLLMAgent.swift) | Interprets permitted facts in natural language when optional cloud coaching is available. |

---

## AI Pipeline

```mermaid
flowchart TD
    Input["Sleep and wake records"] --> Quality["Data quality checks"]
    Input --> Phase["Phase detection"]
    Phase -->|Age permits| Pattern["Pattern extraction"]
    Input --> Context["Planning context"]
    Context --> Prediction["Age and timing rules"]
    Pattern --> Prediction
    Prediction --> Daytime["Next nap estimate"]
    Prediction --> Night["Bedtime window"]
    Input --> Transition["Nap transition assessment"]
    Phase --> RuleInsights["Rule-based insights"]
    Pattern --> RuleInsights
    Quality --> Snapshot["Coach snapshot"]
    Daytime --> Choice["Next sleep decision"]
    Night --> Choice
    Context -->|Nap count and cutoff| Choice
    Choice --> Snapshot
    Transition --> Snapshot
    RuleInsights --> Snapshot
    Snapshot -->|On-device guidance| CoachUI["AI Coach"]
    Snapshot -->|Permitted request| LLM["Gemini interpretation"]
    LLM --> Validate["Validate response and source"]
    Validate -->|Still current| Text["Optional coaching text"]
    Text --> CoachUI
```

### Why not pure AI?

Sleep prediction affects real-world parenting decisions. A parent who asks why a nap moved should be able to trace the change to a recorded event and a rule. The deterministic agents calculate the times. The language model can explain the result, but it cannot change the recorded wake, mark a day complete, or choose a new cutoff.

For example, if a parent corrects a morning wake from **08:20 to 08:35** and that wake is still the planning anchor, the next calculation starts from 08:35. If the revised estimate reaches the nap cutoff, the plan can switch to bedtime. The [plan explanation](BabySleepTracker/Services/PlanExplanation.swift) records the previous and current inputs and the rule that applied. A completed nap later in the day can become the new anchor.

The order of the rules matters. An active sleep takes priority. Otherwise the orchestrator checks whether the cutoff has passed, whether the proposed nap reaches it, and whether the age-based nap limit has been met. Any of those three conditions moves attention to bedtime. With none of them present, the next nap remains the focus.

### When the LLM runs

1. **Build local guidance first.** [`SleepCoachOrchestrator`](BabySleepTracker/Services/SleepCoachOrchestrator.swift) publishes the snapshot before requesting a language response. A new day, additional completed nap time, a strong nap-transition signal, or an explicit refresh can prompt a request.
2. **Check availability and consent.** Direct Gemini requests require a configured Debug build, a development key, and a live [permission receipt](BabySleepTracker/Services/CloudAIPrivacy.swift). Release builds keep tracking and deterministic guidance on device.
3. **Limit the information sent.** General coaching can use age in months, sleep totals, timing estimates, and quality summaries. For a plan-change explanation, `PlanNarrative` supplies sentence choices with placeholders. The device fills in times and check-in context locally.
4. **Validate before publishing.** The app checks the task, request token, source fingerprint, consent, and storage generation again after the asynchronous call. Invalid or outdated responses leave the local explanation available.
5. **Expire cached guidance.** Cached coaching expires after 24 hours. The app distinguishes a matching source from stale or expired data. Revocation clears the cloud response, and an interrupted cache write cannot count as a completed refresh.

A general [coaching response](BabySleepTracker/Services/SleepCoachLLMAgent.swift) can contain a parent-facing message, a pattern insight, a confidence note, and an optional alert. A new response with no alert clears the old one. If the device goes offline, the local rules and their explanation still work. Only cached coaching that matches the current evidence and remains within its lifetime can accompany them.

[Transport privacy tests](BabySleepTrackerTests/CloudAITransportPrivacyTests.swift) cover the information sent to the provider. [Orchestrator tests](BabySleepTrackerTests/SleepCoachOrchestratorTests.swift) exercise refresh and publication behavior.

---

## Wake-Up / Night Sleep State Machine

A morning wake and a night session can describe the same boundary. They also have separate identities. The recording workflow checks the selected night, the observed time, and the current record revisions before it closes or corrects a night.

```mermaid
stateDiagram-v2
    state "No active night" as NoNightSleep
    state "Night in progress" as OngoingNightSleep
    state "End needs review" as NeedsReview
    state "Night completed" as ClosedNightSleep
    state "Morning wake saved" as WakeLogged
    state "Day in progress" as DayStarted
    state "Nap in progress" as DayNapLogged

    [*] --> NoNightSleep
    NoNightSleep --> OngoingNightSleep: Start a night
    NoNightSleep --> WakeLogged: Save a standalone wake
    OngoingNightSleep --> OngoingNightSleep: Confirm still sleeping
    OngoingNightSleep --> NeedsReview: End becomes uncertain
    NeedsReview --> OngoingNightSleep: Confirm still sleeping
    NeedsReview --> ClosedNightSleep: Record the observed end
    OngoingNightSleep --> ClosedNightSleep: End manually or confirm a linked wake
    ClosedNightSleep --> WakeLogged: Save the observed morning wake
    WakeLogged --> DayStarted
    DayStarted --> DayNapLogged: Start a nap
    DayNapLogged --> DayStarted: Finish the nap
    DayStarted --> OngoingNightSleep: Start the next night
```

**A wake earlier than the night start cannot close that night.** If a parent enters an 08:00 morning wake after starting a new night at 20:00 on the same date, the evening session stays open. An observed 08:00 wake the following day can close the matching night after validation.

Elapsed time alone cannot supply a missing end. A **Still Sleeping** confirmation says that the baby was asleep at that instant. It does not create an observed end or a permanent wake record.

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

---

## Data Flow

```mermaid
flowchart TD
    User["Parent input"] --> AddSleep["Add or edit sleep"]
    User --> AddWake["Record a wake"]
    User --> AddBreak["Add an awake period"]
    AddSleep --> SleepRecord["SleepRecord"]
    AddBreak --> BreakRecord["Break linked to its parent"]
    AddWake --> DailyWakeRecord["DailyWakeRecord"]
    SleepRecord --> Commit["Validate and persist changes"]
    BreakRecord --> Commit
    DailyWakeRecord --> Commit
    Commit --> LocalStorage[("Encrypted records and evidence")]
    LocalStorage --> Notifications["Change notifications"]
    Notifications --> Reload["Reload records and coalesce updates"]
    Reload --> Accounting["Sleep accounting and state"]
    Accounting --> Orchestrator["SleepCoachOrchestrator"]
    Orchestrator --> Snapshot["OrchestratedSnapshot"]
    Snapshot --> HomeUI["Home dashboard"]
    Snapshot --> CoachUI["AI Coach"]
    Snapshot --> Archive["Local plan history"]
    Reload --> HistoryUI["History and day detail"]
    Archive --> HistoryUI
```

### Sleep accounting with explicit boundaries

Night sleep belongs to the Sleep Day on which it starts, even when it continues past midnight. A separate rolling 24-hour calculation measures sleep within a moving time window.

Accounting merges overlapping intervals and subtracts valid attached awake intervals. Provisional or incomplete totals remain distinguishable from comparable completed totals. Planning can use an observed wake, a completed nap boundary, or a routine fallback while retaining the source and uncertainty of that information.

For example, a night from 21:00 to 06:00 with a 20-minute awake interval contributes **8 hours 40 minutes** to the Sleep Day on which it began. A rolling window counts only the portion of sleep inside its boundaries. An open session stays provisional until someone records its end.

See [sleep accounting and overview calculations](BabySleepTracker/Services/SleepOverviewCalculator.swift), [sleep state and planning context](BabySleepTracker/Services/SleepStateCalculator.swift), and the [orchestrator](BabySleepTracker/Services/SleepCoachOrchestrator.swift).

### Privacy and local storage

Personal profiles, sleep records, observation metadata, recovery information, and cached coaching use an authenticated **AES-GCM encrypted vault** with its key stored in **Keychain**. Vault writes are atomic, and the iOS storage implementation requests Complete file protection.

- If the vault is locked, unreadable, or corrupt, the app reports that storage is unavailable and preserves the existing history.
- Cloud coaching requires explicit, revocable permission in supported development builds. Revocation prevents an older in-flight result from repopulating private coaching state.
- Cloud prompts omit direct identifiers such as names, exact birth dates, and photos. The remaining sleep information is still personal data.
- Settings provides a confirmed local-data deletion flow and an explanation of actual data use.
- Onboarding creates a local profile. A separate [migration preview](https://github.com/busrayildiiz/SleepCoach.AI/blob/540fdab640be7600f02a2871dc6db21cfadb854f/docs/BULUT_GECISI.md) can check records locally without uploading them. Consent to cloud coaching grants no permission to back up records.
- In **Create a Profile**, choose usual wake and bedtime before selecting preferences. These times are saved with the profile as routine hints, never as observed sleep. A short day walkthrough follows the first save. Skip it or follow the steps at your own pace. Returning profiles go straight to Home.

**Family sharing is experimental.** The [Debug demo](https://github.com/busrayildiiz/SleepCoach.AI/blob/540fdab640be7600f02a2871dc6db21cfadb854f/BabySleepTracker/Services/FamilyDemo.swift) under **Settings → Family sharing** uses sample accounts in memory and has no access to the local vault. The [PostgreSQL prototype](https://github.com/busrayildiiz/SleepCoach.AI/blob/540fdab640be7600f02a2871dc6db21cfadb854f/backend/family/README.md) tests invitations and access revocation with synthetic data. Production sign-in and synchronization of family records are still planned.

Hardware-specific file protection, lock/unlock behavior, and encrypted backup restoration require physical-device verification before distribution. See [security and data handling](docs/SECURITY.md) for the implementation boundaries and outstanding release checks.

---

### Family sync in Debug builds

The [Supabase backend](supabase/README.md) and [OfflineSync package](Packages/OfflineSync/README.md) support family sync in the encrypted Debug test vault. Use synthetic records only. Offline edits queue for retry when connectivity returns. If two caregivers edit the same record, they can choose the local or server version. A new device can restore records the account is authorized to access. Unsent edits remain on the original device.

This test workflow does not enable automatic backup of real profiles in Release builds.

## Project Structure

The following map highlights the app target, test targets, and the files involved in recording, planning, and coaching.

```text
SleepCoach.AI/
├── BabySleepTracker.xcodeproj/
├── BabySleepTracker/
│   ├── BabySleepTrackerApp.swift
│   ├── Models/
│   │   ├── SleepRecord.swift
│   │   ├── SleepKind.swift
│   │   ├── SegmentKind.swift
│   │   ├── DailyWakeRecord.swift
│   │   └── LearningEligibility.swift
│   ├── Views/
│   │   ├── SleepListView.swift
│   │   ├── SleepListSheetRouter.swift
│   │   ├── InsightView.swift
│   │   ├── HistoryView.swift
│   │   ├── DayDetailView.swift
│   │   ├── AddRecordView.swift
│   │   ├── AddBreakView.swift
│   │   └── SettingView.swift
│   ├── ViewModels/
│   │   ├── AddRecordViewModel.swift
│   │   ├── SleepListViewModel.swift
│   │   ├── DayDetailViewModel.swift
│   │   └── DaytimeCoverageReviewModel.swift
│   ├── Services/
│   │   ├── SleepCoachOrchestrator.swift
│   │   ├── SleepCoachLLMAgent.swift
│   │   ├── CloudAIPrivacy.swift
│   │   ├── SleepTimelineCalculator.swift
│   │   ├── SleepOverviewCalculator.swift
│   │   ├── SleepStateCalculator.swift
│   │   ├── SleepRecordPersistence.swift
│   │   ├── DailyWakeRecordPersistence.swift
│   │   ├── SleepRecordingFlow.swift
│   │   ├── SleepWakeTimeWorkflow.swift
│   │   ├── SleepAPI.swift
│   │   ├── SleepStore.swift
│   │   ├── ObservationProvenance.swift
│   │   ├── SecureDataStore.swift
│   │   ├── LearningEligibilityEvaluator.swift
│   │   ├── PlanExplanation.swift
│   │   └── SleepLearning.swift
│   ├── Agents/
│   │   ├── Implements/
│   │   └── Protocols/
│   ├── Memory/
│   │   └── SleepMemoryStore.swift
│   └── Utils/
│       ├── Date+Extensions.swift
│       └── TimeFormat.swift
├── BabySleepTrackerTests/
├── BabySleepTrackerUITests/
├── .github/
│   ├── workflows/
│   └── scripts/
└── docs/
```

The repository also contains [`SleepMemoryStore`](BabySleepTracker/Memory/SleepMemoryStore.swift), `SleepStore`, and separate view models for the list and day detail. The active dashboard reads through the sleep and wake persistence adapters. The [architecture map](docs/ARCHITECTURE.md) records the history of these paths and identifies the revision it describes.

---

## Engineering Decisions

| Decision | Why it matters |
| --- | --- |
| SwiftUI owns presentation state | Sheets, navigation, and notifications stay close to the view. Calculators and workflows can be tested with fixed dates and isolated stores. |
| Keep morning wakes separate from sleep records | A wake can anchor the day even when the previous night is missing. Explicit links protect paired corrections. |
| Keep ongoing sessions open | The app can show elapsed time while waiting for an observed end. An estimate cannot silently create sleep history. |
| Separate recorded coverage from verified timestamps | A day with no confirmed naps, a day with missing data, and a day with uncertain times support different conclusions. |
| Use focused agents behind protocols | A change to bedtime calculations can be tested independently of phase detection, nap transitions, and language generation. |
| Calculate predictions locally | The same rules remain available offline. The optional LLM can explain the result without deciding when a baby should sleep. |
| Separate Coach and Reasoning | A tired parent can see the next action first and inspect the evidence or uncertainty when needed. |
| Keep private data in a vault | The early prototype used `UserDefaults` for private records. The current app uses authenticated encryption and Keychain-backed keys. Preferences stay separate. |
| Treat outcome summaries as descriptive | [Local comparisons](BabySleepTracker/Services/SleepLearning.swift) use current records and the earlier plan. A settling attempt that ended without sleep contributes no sleep minutes. |

Automatic schedule changes and rescue-nap recommendations remain disabled pending [pediatric review](docs/PEDIATRIST_SORULARI.md).

---

## Testing Strategy

Focused tests exercise calculator and persistence boundaries using explicit dates, calendars, and isolated stores. The [wake workflow tests](BabySleepTrackerTests/SleepWakeTimeWorkflowTests.swift) exercise corrections without reading SwiftUI `@State`. Other suites cover [verified days](BabySleepTrackerTests/LearningEligibilityEvaluatorTests.swift), [plan explanations and settling attempts](BabySleepTrackerTests/AdaptiveSleepPlanningTests.swift), agents, storage recovery, and cloud privacy.

### Getting started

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

### Running the native tests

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

Recording UI tests wait for controls to accept taps after tab changes and sheet dismissals. They also check that History stays in the weekly view when you return from Home. When reviewing yesterday’s naps, the tests wait for the Home date button to settle and verify the selected date before opening Day detail.

The ongoing nap and night sleep tests wait for Home to show the saved session. At larger text sizes, the night test scrolls within Night details to reach the link to the sleep day.

Once a control is fully visible, the shared UI test helper stops scrolling while it waits for the control to accept a tap. The Add Break regression covers the iPhone SE layout and the 44-point tap target.

### Preparing a pull request

Before opening a PR, including a draft, compare each branch with its intended base and add the branch’s contribution to the relevant sections of this README. Preserve existing content and explain any changes to usage, setup, or limitations. For internal changes, describe their impact on development or testing. Recheck the additions if the branch or its base changes before merging.

### What runs on a pull request

The following diagram describes the [parallel validation workflow](https://github.com/busrayildiiz/SleepCoach.AI/blob/b7e4f3b598b6b76f1ffa5594abd229887e187a1e/.github/workflows/ios-ci.yml). For a particular checkout, see its [workflow definition](.github/workflows/ios-ci.yml) and [native test runner](.github/workflows/ios-test.yml).

**Drafts** run app-hosted XCTest on the standard simulator. An optional [UI checkpoint](.github/workflows/ios-ui-checkpoint.yml) can collect screenshots and results for a specific draft revision. Both provide early feedback. Only full validation can satisfy the merge checks.

For a focused check of the four-step guide, enter `HomeTourUITests` in the UI checkpoint’s `ui_suite` field. Full validation includes this suite in `remaining` on both simulators.

These tests leave the day introduction through Skip, follow the guide on an empty profile and check that it stays closed after relaunch. They also verify that a profile with recorded sleep goes straight from the introduction to Home.

The new profile test in `PrivacyUITests` captures the usual times, day introduction and first Home tour step. It also checks that reopening the app restores the saved profile and skips both guides.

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

<details>
<summary>Reading a run and retrying a job</summary>

- **Queue delays** — Check whether GitHub assigned a runner. If capacity prevented a job from starting and the revision is unchanged, rerun that job and its dependent checks. Successful groups retain their results.
- **Build products** — Each shared archive belongs to one workflow run and simulator. The [restore script](https://github.com/busrayildiiz/SleepCoach.AI/blob/b7e4f3b598b6b76f1ffa5594abd229887e187a1e/.github/scripts/ios-products.sh) checks the revision, architecture, simulator class, Xcode version, and test plan. Products expire after seven days. Rebuild the affected device and its dependent groups if the archive has expired.
- **Test failures** — Inspect the failing case and its screenshot or `.xcresult` bundle. Compact can retry a recognized Accessibility initialization failure once before any suite starts. Assertion failures require investigation.
- **Timing** — Read the slowest UI cases in each job summary. Separate queue time, compilation, product transfer, and test execution when comparing runs. Logs, results, and screenshots are retained for 30 days.

</details>

Follow [iOS CI](https://github.com/busrayildiiz/SleepCoach.AI/actions/workflows/ios-ci.yml) and [CodeQL](https://github.com/busrayildiiz/SleepCoach.AI/actions/workflows/codeql.yml) on GitHub. The [CI guide](docs/CI.md) covers local checks, test selection, and artifact access.

---

## Challenges

- **A night spans two calendar dates.** Sleep Day ownership and a rolling window answer different questions. Both must subtract awake intervals without counting overlapping sleep twice.
- **A morning wake can arrive late.** The workflow must distinguish yesterday's correction from the evening session a parent just started.
- **The record may be incomplete.** A missing entry cannot prove that the baby skipped a nap. Planning must identify which times came from the routine.
- **A baby's rhythm changes.** Age-based guidance provides a starting point. A handful of unusual days can look like a lasting change in sleep needs, especially when the record is sparse.
- **A forecast can change while an explanation is loading.** The response must match the current snapshot, vault generation, and consent before it can be shown.
- **The interface needs room for uncertainty.** Compact devices, larger text, and both appearances must leave confirmation, correction, and save actions reachable.

---

## Roadmap

```mermaid
timeline
    title SleepCoach.AI Roadmap
    Phase 1 : Sleep logging
            : Day naps and nights
            : Wake periods and morning wakes
    Phase 2 : Home dashboard
            : Next nap and bedtime
            : Daily totals and timeline
    Phase 3 : AI Coach
            : Rule-based predictions
            : Optional LLM interpretation
            : Reasoning and plan history
    Phase 4 : Data quality
            : Observation provenance
            : Coverage review
            : Eligibility evaluator
    Phase 5 : Personalization
            : Verified evidence provider
            : First assessment
            : Adaptive guidance
    Phase 6 : Production readiness
            : Accounts and family sync
            : Cloud AI and purchases
            : Device and release testing
```

The roadmap groups work by capability. The [personalization status](#personalization-status) section distinguishes implemented components from planned integration.

---

## Future Improvements

- Connect the verified evidence provider to learning eligibility, then deliver the first personalized assessment.
  The local summary already reads verified records. The remaining work includes preserving the original letter and tracking one-time access across devices.
- Evaluate adaptive wake windows and longer-term changes against observed outcomes. Keep clinical decisions subject to expert review.
- Complete production AI, account verification, family synchronization, and the Premium entitlement lifecycle.
- Evaluate reminder timing, exportable pediatric sleep reports, and longer-term comparisons.
- Revisit the original SwiftData, Core Data, and iCloud options against the vault's privacy guarantees, migration safety, and family access requirements. These remain design alternatives.
- Expand agent regression coverage, verify encrypted backup restoration on physical devices, and refine onboarding and Settings before release.

### Project documentation

- [Security and data handling](docs/SECURITY.md)
- [CI workflows and validation](docs/CI.md)
- [Product decisions](docs/PRODUCT_DECISIONS.md)
- [Architecture map](docs/ARCHITECTURE.md)
- [Local migration preview](https://github.com/busrayildiiz/SleepCoach.AI/blob/540fdab640be7600f02a2871dc6db21cfadb854f/docs/BULUT_GECISI.md) and [cloud data contract](https://github.com/busrayildiiz/SleepCoach.AI/blob/540fdab640be7600f02a2871dc6db21cfadb854f/docs/BULUT_VERI_SOZLESMESI.md) (Turkish)
- [Dashboard extraction notes](docs/architecture/sleep-list-view-refactor.md)
- [Repository contribution instructions](AGENTS.md)

Some detailed documents preserve implementation snapshots from earlier revisions. Their dated status sections should be read alongside the current source.

---

## Author

**Büşra Kalay**

iOS Developer | Swift | SwiftUI | MVVM | AI-assisted mobile products

[LinkedIn](https://www.linkedin.com/in/busrakalay/) · [GitHub](https://github.com/busrayildiiz)

---

## Note

This project is actively evolving as a native iOS sleep tracking and AI coaching experience. Sleep estimates depend on the available records and should be interpreted in that context.
