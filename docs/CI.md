# iOS CI and merge safety

## Execution policy

- Draft PR updates: complete app-hosted XCTest target on iPhone 16 Pro, without coverage instrumentation or automatic XCUITest. This applies to every update, including unknown/shared and documentation-only changes. Classification records deferred UI coverage in the job summary; it never approves that coverage or starts extra simulator jobs.
- Ready PRs: full shared scheme (XCTest and XCUITest) with coverage on both simulators after every update. No separate focused UI job runs alongside it.
- Merge queue, `v*` tags and manual dispatch always run full validation.
- PR lifecycle events include ready-for-review and conversion back to draft. Draft merge gates intentionally fail. Fast checks cannot approve a merge.
- Feature pushes trigger only through `pull_request`. Superseded PR and main push runs are cancelled within the same workflow and event. Release, manual and merge-group runs remain independent.

### After merging

GitHub sends a separate `push` for the resulting main commit. A squash can create a different commit ID with identical files. The PR gate records the Git tree of its checked-out integration commit as a successful step, including the PR number. The main classifier uses read-only GitHub API calls to verify all of the following before reusing the result.

- One same-repository PR merged to main at this SHA from the previous main revision.
- The latest iOS CI run for that PR head was a completed, successful `pull_request` run.
- Its successful `merge-validation` step identifies this PR and the exact main tree. All four groups on each device succeeded in the latest attempt, including any preserved successes.

The main summary links to the original run. Only this main push may satisfy the gate with a skipped simulator matrix. Direct pushes, force pushes, changed trees, missing proof, renamed jobs or API errors run full validation. PR and merge-queue gates still require fresh tests. CodeQL still analyzes main independently.

## Runner queues and branch updates

GitHub Actions queues one job per device and group across the repository. Fast and focused runs share the remaining group queue for their device. Standard uses macOS 15 ARM and compact uses macOS 15 Intel. Swift CodeQL uses a separate macOS 15 Intel queue with the same Xcode 16.4 path. Linux jobs run independently. Each group uses [queue: max](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency) for up to 100 waiting jobs. Order depends on arrival at each group, not PR number. A slot does not guarantee hosted capacity.

Keep work in draft during iteration. Mark ready once the branch is ready for both devices. A failed group blocks the merge while other groups finish and retain their results. A new PR revision supersedes the previous run. For a runner acquisition failure with unchanged code, retry the affected job and its dependents. Never retry assertion failures as capacity errors.

After a merge, check the next PR against current main before marking ready. Update a dependent branch from main once its prerequisite lands. Resolve conflicts before running the full matrix. The queues do not merge, rebase or update branches. Existing runs keep their original workflow. For deferred PRs, incorporate the workflow change before triggering checks and avoid skip markers on the triggering commit. Remove any branch-local serial matrix override when adopting these queues.

The pinned destinations are Xcode 16.4 (16F6), iOS 18.5, iPhone 16 Pro and iPhone SE (3rd generation). Missing or ambiguous devices fail validation. A runner-image change may require an explicit toolchain/device update.

Full validation builds the shared scheme once on each architecture with `build-for-testing`, Debug signing overrides and coverage enabled. Each device starts four independent test jobs as soon as its own build succeeds. Each runs its launch preflight and assigned tests with `test-without-building -xctestrun`. All eight groups must succeed.

| Group | Tests on each device |
| --- | --- |
| review | Daytime coverage review, privacy and the recorded awake-break scenario |
| navigation | Today sleep hero, Home dashboard and three plan navigation tests |
| plan | Seven long Today Plan cases and the active nap scenario |
| remaining | Unit tests, remaining recording and plan tests, and everything added outside the explicit filters |

The remaining group excludes exactly the other three selections from the shared scheme. The routing tests check for stale filters, gaps and overlap. Inspect all four result bundles per device for full coverage. Exclude repeated launch checks from test counts.

Each builder resolves locked packages once. The SwiftPM cache key includes OS, architecture, Xcode and the committed Package.resolved hash. The signed Build/Products tar preserves executables and symlinks. It is shared only within the same workflow run and simulator for seven days. A failed job can reuse it across attempts. After expiration rerun the build and its dependents. Restore checks the revision, architecture, simulator class, toolchain and unique test plan. Draft and focused jobs still build locally. Simulator boot overlaps artifact download or package resolution. Each job waits for the selected device to be ready before testing and disables simulator clones.

Full builds have a 900-second compilation budget. Standard allows 4,500 seconds for the selected tests and Compact allows 7,200. Fast and focused jobs retain 2,040 seconds. These limits leave time for shutdown, logging and result export. Build logs, test logs, xcresult bundles, JSON summaries and UI screenshots have 30-day retention. Missing bundles, no passing tests, failed exports and missing UI screenshots fail validation. Failures still attempt upload. Force cancellation can prevent complete export.

The supervisor waits for natural log EOF within the existing shutdown grace period, while honoring cancellation deadlines. Process-group shutdown, log-capture completion and log exit status are reported separately; timeout, cancellation, unfinished log capture and nonzero exits remain failures. Evidence collection requires confirmed shutdown and retains the specific interruption diagnostic.

Compact can reboot once and retry its 600-second startup check only for known XCTest initialization failures before any suite or case starts. These include the AX notification timeout (XCTDaemonErrorDomain 18) and the [Accessibility loading timeout](https://github.com/busrayildiiz/SleepCoach.AI/actions/runs/52173151540/job/161332936211) (XCTFuture 1000). The first attempt remains in `startup/ax-failure`. Test failures are never retried automatically.

In [CI #238](https://github.com/busrayildiiz/SleepCoach.AI/actions/runs/51630236881), the standard build and test took 3,511 seconds. Compact reached the 3,540-second cutoff after 67 of 72 UI tests passed. The [Intel compact run](https://github.com/busrayildiiz/SleepCoach.AI/actions/runs/51665936473/job/159706513115) later reached 4,500 seconds during UI testing. The [PR #59 compact run](https://github.com/busrayildiiz/SleepCoach.AI/actions/runs/51827284517/job/160227959901) reached the subsequent 5,400-second cutoff during TodaySleepHeroUITests. The 120-minute limit applies only to full compact validation. Test selection and merge requirements are unchanged.

The previous 59-minute limit was based on [CI #147](https://github.com/busrayildiiz/SleepCoach.AI/actions/runs/47057499137), where main validation took 2,808 seconds on standard and 2,684 on compact, and [CI #148](https://github.com/busrayildiiz/SleepCoach.AI/actions/runs/47178743220), where compact reached the previous 2,940-second cutoff before the last UI case completed. The standard startup passed XCTest but reported a combined shutdown failure; its original status did not distinguish process-group shutdown from log EOF. A delayed-EOF regression reproduces a supervisor failure mode, not proof of which condition failed on that runner. Full native validation on the resulting PR revision remains required.

## Explicit draft UI checkpoints

Use **Actions → iOS UI checkpoint → Run workflow**, select the PR head branch, then supply the open draft PR number and its complete current 40-character head SHA. Choose `standard` (default) or `both` devices. Equivalent CLI:

```sh
gh workflow run ios-ui-checkpoint.yml --ref YOUR_PR_BRANCH \
  -f pr_number=YOUR_PR_NUMBER -f head_sha=YOUR_CURRENT_40_CHARACTER_SHA -f devices=standard
```

The new workflow becomes dispatchable once it exists on the default branch; its first live checkpoint run remains a rollout verification until then. Dispatch requires repository Actions write access. Cross-repository/fork PR checkpoints are rejected. The selected workflow revision must equal the requested PR head, and the PR must still be open and draft. These checks run before testing and again at completion, so a new push, closure or ready transition makes the result fail as stale. In-flight simulator work can still consume minutes after a push; it cannot approve the new revision. Repeating a checkpoint cancels its predecessor without cancelling normal iOS CI or CodeQL.

The run name, validation summaries and artifact `revision.txt` identify the exact SHA. `checkpoint-result` requires successful request validation, every selected device, and a final freshness check. Find screenshots, xcresult, JSON summaries and logs under that run's artifact links; retention is 30 days. This optional workflow has no merge-approval job and must not become a required check. Keep PRs draft during iteration; mark ready only when full validation is wanted.

Checkpoint mappings:

| Change | Deferred/requested UI coverage |
| --- | --- |
| `TodayPlanPresentation.swift`, `TodayPlanCard.swift` | `TodayPlanUITests` |
| Hero card/model | Home dashboard, Hero and Today's Plan |
| Current session card | Home dashboard and Hero |
| Recording forms/ring | `RecordingNavigationTests` |
| Existing UI test file | Its suite, including `TodayPlanUITests` |
| Shared navigation, services, dependencies, CI, unknown/new paths or failed diff | Entire UI target, including future suites |
| Docs and unit tests only | No UI recommendation; explicit empty checkpoints fail |

Selections combine across paths; one broad change expands the entire checkpoint to `ALL`. The reusable runner shares the classifier's allowlist and refuses empty/invalid filters. Routing tests check the discovered UI suite names against the allowlist. Final merge validation never uses these mappings or filters.

## Required GitHub configuration

Branch protection and ruleset REST reads returned Forbidden during implementation. The available GitHub connector does not expose those settings. No protection settings were changed.

Both existing status names, `build-and-test` and `build-and-test (compact)`, are retained as compatibility gates. On PRs and merge groups they succeed only after `merge-validation` confirms successful classification and successful full validation of both devices. Draft, skipped, failed and cancelled full runs cannot satisfy these gates. Fast/focused jobs cannot replace full validation.

Before merging this CI PR, an administrator must:

1. Inspect all main branch protections and applicable repository/organization rulesets. Preserve existing requirements and bypass restrictions.
2. Verify the new check's exact displayed context and GitHub Actions source application. Require `merge-validation` for main, alongside the existing checks during rollout. Keep existing checks until the new gate is verified.
3. Verify an actual successful full run on both simulators, artifact access, and a blocked merge for a failed/cancelled/skipped full run and for a draft PR.
4. Require the branch to be up to date with main, or use a merge queue. With a queue, confirm these checks run and succeed on the `merge_group` integration commit.
5. Restrict bypasses as appropriate. Do not require optional fast/focused statuses; they intentionally do not run on ready PRs.

GitHub can accept skipped required jobs, so the compatibility gates and merge-validation explicitly fail when required PR work did not succeed. Do not replace them with a conditional job that skips on drafts.

## CodeQL setup transition

`.github/workflows/codeql.yml` is the advanced setup: Swift uses a traced manual Xcode build, and Actions and Python use build mode `none`. All three use `security-extended` (the default security queries plus additional queries), without path exclusions. Analysis runs on main pushes, PRs to main, merge groups, manual dispatch and weekly on Monday at 04:23 UTC. Scheduled runs start after this workflow reaches the default branch.

GitHub rejects advanced SARIF processing while repository-level CodeQL default setup is enabled. This is a repository setting; changing workflow YAML alone cannot resolve it. An administrator must inspect the current default setup's languages/query suite, preserve any additional coverage, then switch the repository to advanced setup in Settings → Code security → CodeQL analysis. Keep the advanced workflow and every required check enabled. Do not disable uploads, ignore analysis errors, remove required checks, or treat a generated SARIF file as successful processing.

Re-run the complete CodeQL workflow after the setting transition, including the cancelled Swift job, and verify successful server-side processing for `/language:swift`, `/language:actions` and `/language:python` on the current PR revision. Verify iOS CI's full validation on both simulators and all merge gates independently. Before merging, account for any interval before the advanced workflow reaches main; after merging, verify its main-push analysis and weekly schedule. PR #25 is not to be merged automatically.

During this repair, the CLI default-setup/protection endpoints returned Forbidden and the available GitHub connector did not expose setup/protection settings. The browser could not navigate because its runtime returned “Browser Use could not read requirements”. The repository setting transition therefore remains unverified until an administrator completes it and real CodeQL runs process successfully.

## Release validation

A tag push validates the tagged commit, but does not itself prevent publishing. This repository currently has no release deployment job to attach a dependency to. Before publishing/distributing, manually dispatch iOS CI on the exact release candidate ref and require successful full validation of that SHA. Any future release publication workflow must depend on full validation of the same SHA. Protect release tags/rules and publishing permissions to enforce that process; do not interpret a post-tag run as an enforced pre-publication gate.

## Timing baseline and comparison

[PR #66, final revision](https://github.com/busrayildiiz/SleepCoach.AI/actions/runs/52173151540) took 120m55s including a retry. The last Standard job waited 52m57s for a runner. The first attempt finished after 74m13s. An Accessibility failure before the first Compact review test required a separate 44m36s job. Job durations use GitHub's start and completion times. Swift CodeQL ran concurrently for about 21 minutes.

| Before sharing products | Standard | Compact |
| --- | --- | --- |
| Successful group wall times, excluding queue | 20m29s–22m11s | 40m52s–59m38s |
| Sum of 73 successful UI cases across groups | 49m09s | 110m47s |
| Unit test suite, 1,089 cases including one device-only skip | 33s | 153s |
| Longest UI case, adding, deleting and restoring a night in both appearances | 3m15s | 7m01s |

Compact package setup and compilation consumed about 54 runner-minutes across four successful jobs. The groups overlap, so this sum cannot be subtracted from elapsed time. Compare subsequent runs by queue delay, build and product transfer, slowest group, retries and total elapsed time. Each full job reports its UI case time and three slowest tests separately from startup.

### Earlier measurements

Measured from retrieved runner logs on 2026-11-15. Job wall duration is first-to-last log timestamp, excluding queue time; these are not workflow end-to-end latency or total billed minutes. UI duration is reported XCTest UI-suite execution. Different revisions and suite counts prevent a controlled speedup claim.

| Pre-v2 run | State/result | Standard job | Compact job | UI execution standard / compact |
| --- | --- | --- | --- | --- |
| [#71 / 43745407835](https://github.com/busrayildiiz/SleepCoach.AI/actions/runs/43745407835) | Ready, successful, 451 unit + 28 UI tests per device | 26m46s | 28m47s | 18m32s / 20m08s |
| [#74 / 43745654036](https://github.com/busrayildiiz/SleepCoach.AI/actions/runs/43745654036) | Ready, successful, older branch with 18 UI tests | 13m09s | 18m49s | 8m39s / 10m14s |
| [#72 / 43745460368](https://github.com/busrayildiiz/SleepCoach.AI/actions/runs/43745460368) | Draft, cancelled at ready transition | XCTest and standard UI jobs cancelled before usable logs | Focused job logged ~6s before cancellation | No completed UI execution; not a draft feedback benchmark |
| [#77 / 43750470682](https://github.com/busrayildiiz/SleepCoach.AI/actions/runs/43750470682) | Draft hotfix, cancelled while queued | No completed XCTest feedback | No completed focused UI feedback | No measurable completed draft duration |

Observed iOS workflow spans, from the classify job's first log to the final compatibility-gate logs, were approximately **29m06s for #71** (18:12:22–18:41:29 UTC) and **36m38s for #74** (18:18:07–18:54:44 UTC). These spans include time waiting between jobs but exclude any queue before classification and exclude the independent CodeQL workflow. #74's macOS jobs started around 18:35:41 UTC, over 17 minutes after classification began; queue delays can outweigh runner-time savings.

Evidence job IDs for #71: standard `132907524598`, compact `132907524613`; #74: `132909257548`, `132909257576`; #72 compact: `132907700199`. Failed/cancelled or queued runs are not treated as successful timings. No recent completed three-tier draft run was available in the inspected revisions; the prior 3–8 minute estimate was not a measurement.

## Local verification

Run `actionlint` and `python3 -m unittest discover -s .github/scripts -p 'test_*.py' -v` before changing routing or gates. Tests cover actual event-routing shell execution, feature/UI suite mappings, unknown/shared changes, invalid diff fallback, focused filter validation, initial/final checkpoint SHA validation (Node tests), and the fail-closed gate across 75 success/failure/cancelled/skipped/missing combinations. XCTest/XCUITest requires macOS/Xcode and must be validated by the PR run.

## First rollout failure and correction

Run 43532365270 exposed two issues: compact failed the existing Still Sleeping end-editor assertion after a center tap on a SwiftUI switch row at accessibility XXXL; standard passed all 15 UI tests but reached the 30-minute job limit after a long simulator startup delay. The compact log also reported a cloned unit-test app host launch failure (NSMachErrorDomain -308). Results and screenshot artifacts were successfully exported for both jobs, and all merge gates correctly remained non-successful.

The correction explicitly boots the destination, serializes test execution to avoid cloned test hosts, and separates the build/test budget from artifact cleanup. It does not retry failed tests or remove coverage. The recording test now taps the trailing switch control, asserts its initial and final values, waits for the end-editor visibility transition, and retains every existing persistence/navigation assertion and screenshot scenario. Build/test timing summaries now include failed command exit codes too. These changes require confirmation from the next macOS run; Linux checks cannot establish simulator success.
