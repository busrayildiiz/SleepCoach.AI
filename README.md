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

[Features](#features) · [How coaching works](#how-coaching-works) · [Architecture](#architecture) · [Family sync](#offline-first-family-sync) · [Quick start](#quick-start) · [Testing](#testing-and-ci)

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

**A parent corrects a wake from 06:30 to 07:00.** The save summary keeps both times and shows any change to the linked night. The app recalculates the day’s plan. If the next nap would fall outside the usual nap window, Coach can explain why it disappeared from the plan instead of simply moving it 30 minutes later.

Three decisions make that explanation possible.

1. **Count sleep once.** A night belongs to the Sleep Day on which it began. History can also show sleep since midnight without splitting the record. The calculator merges overlapping intervals and subtracts awake breaks.
2. **Keep observations and estimates separate.** A saved routine can anchor an estimate when a wake is missing. It never creates a recorded wake. Check-in answers add context without changing sleep totals.
3. **Calculate on the device.** The [coach orchestrator](BabySleepTracker/Services/SleepCoachOrchestrator.swift) combines age, recorded patterns, and timing rules. Saved plan comparisons preserve the reasoning. In Debug builds, parents can opt into Gemini for additional wording. The local rules determine the schedule.

The [learning evaluator](BabySleepTracker/Services/LearningEligibilityEvaluator.swift) checks for at least seven recent days with sufficiently reliable observations. Those days can be nonconsecutive. The live Coach still uses a separate [14-day readiness model](BabySleepTracker/Agents/Implements/PhaseAgent.swift). Meeting the seven-day threshold alone does not activate personalized predictions.

> Sleep estimates support daily planning. They do not replace pediatric advice.

## Architecture

SwiftUI views coordinate recording and review. Domain services handle time calculations, record corrections, and plan generation. The main app and the family sync demo use separate encrypted storage.

```mermaid
flowchart TD
    subgraph App["On-device tracking"]
        UI["Home and History"] --> Flow["Recording and review"]
        Flow --> Vault["Encrypted app vault"]
        Vault --> Calc["Sleep totals and observation quality"]
        Calc --> Coach["Rule-based coaching"]
        Coach --> Plan["Today's plan and explanations"]
    end
    subgraph Dev["Debug · synthetic family data"]
        Family["Family settings"] --> TestVault["Isolated test vault"]
        TestVault <--> Queue["OfflineSync"]
        Queue <--> API["Supabase Auth and PostgreSQL"]
    end
```

| Layer | Technologies and implementation |
| --- | --- |
| Interface | SwiftUI, Swift concurrency, and focused view models for recording and review |
| Sleep analysis | Foundation calendars, [sleep accounting](BabySleepTracker/Services/SleepOverviewCalculator.swift), and [observation provenance](BabySleepTracker/Services/ObservationProvenance.swift) |
| Storage | CryptoKit AES-GCM, Keychain, atomic file writes, and iOS file protection |
| Family sync | Swift Package Manager, an encrypted operation queue, Supabase Auth, and PostgreSQL functions |
| Quality | XCTest, XCUITest, GitHub Actions, and CodeQL |

[Architecture map](docs/ARCHITECTURE.md) · [Product decisions](docs/PRODUCT_DECISIONS.md)

## Offline-first family sync

**Debug builds use synthetic accounts and an isolated vault.** The regular app keeps family sleep records on the device. The sync demo lets two parents share a sample nap, switch profiles, and resolve edits made while offline.

- **Save locally.** Each account and baby profile has its own encrypted queue. The record and its pending operation are saved together.
- **Reconnect.** The active profile syncs in the foreground. Retries reuse the operation ID so an interrupted request can be repeated safely.
- **Resolve competing edits.** If two parents change a 30-minute nap to 45 and 60 minutes, the second device shows both durations. The parent can keep the server value or submit the local edit. The server checks the revision again before accepting it.
- **Manage access.** The owner can invite a second parent or revoke access. Revocation blocks future server requests. Previously downloaded encrypted files remain on that device.

[OfflineSync and account setup](https://github.com/busrayildiiz/SleepCoach.AI/blob/9434bde3de2e2b54cdac3a23d6e1994c0baf0cf0/Packages/OfflineSync/README.md) · [Supabase schema and access rules](https://github.com/busrayildiiz/SleepCoach.AI/blob/634358eb3f18933e92f04382bdb9f19f55f114dd/supabase/README.md) · Both guides are in Turkish.

## Privacy and security

The app encrypts profiles, sleep records, check-ins, and plan history. If the vault is locked or unreadable, the app reports that the data is unavailable. Parents can delete local data from Settings.

Optional Gemini requests require revocable consent. Prompts exclude names, exact birth dates, photos, check-in answers, and settling details. Remaining sleep information is still personal data. Consent for coaching does not authorize backup or family sync.

See [Security and data handling](docs/SECURITY.md) for storage guarantees and physical-device checks.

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

Use **Product → Test** in Xcode with the shared **BabySleepTracker** scheme. XCTest covers sleep accounting, corrections, and storage recovery. XCUITest exercises recording and review on standard and compact screens.

GitHub Actions runs app-hosted unit tests for draft pull requests and the full scheme on **iPhone 16 Pro** and **iPhone SE (3rd generation)** for ready pull requests. Each simulator has its own queue. Swift CodeQL runs separately.

[CI guide](docs/CI.md) · [iOS workflows](https://github.com/busrayildiiz/SleepCoach.AI/actions/workflows/ios-ci.yml) · [CodeQL](https://github.com/busrayildiiz/SleepCoach.AI/actions/workflows/codeql.yml)

## Roadmap

- Connect verified recording quality to the first personalized assessment.
- Review additional nap and bedtime adjustments with pediatric specialists.
- Validate consent, account deletion, and restoration before enabling family sync for real records.
- Verify device locking, encrypted backup recovery, and the full parent journey on physical devices.

## Author

**Büşra Kalay** · Software Engineer & iOS Developer

[LinkedIn](https://www.linkedin.com/in/busrakalay/) · [GitHub](https://github.com/busrayildiiz)
