import importlib.util
import itertools
import json
import os
import re
import tempfile
import textwrap
import pathlib
import subprocess
import sys
import unittest

ROOT = pathlib.Path(__file__).parent


def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / (name + '.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


classifier = load('classify-ios')
gate = load('check-merge-gate')
selection = load('ui-selection')
shards = load('full-shards')
REPO = ROOT.parent.parent


class RunnerQueueTests(unittest.TestCase):
    def test_shared_device_and_swift_queues_keep_pending_jobs(self):
        workflows = REPO / '.github/workflows'
        for file, runner, suffix in [
            ('ios-test', "${{ inputs.simulator == 'compact' && 'macos-15-intel' || 'macos-15' }}",
             "${{ inputs.simulator }}-${{ inputs.tier == 'full' && matrix.shard || 'remaining' }}"),
            ('codeql', 'macos-15-intel', 'swift'),
        ]:
            with self.subTest(file=file):
                jobs = (workflows / (file + '.yml')).read_text().split('\njobs:\n', 1)[1]
                jobs = '\n'.join(line for line in jobs.split('\n') if not line.strip().startswith('#'))
                self.assertIn(f'runs-on: {runner}\n    concurrency:\n'
                              f'      group: sleepcoach-macos-{suffix}\n      queue: max\n', jobs)
                self.assertNotIn('cancel-in-progress:', jobs)

    def test_supersession_is_scoped_to_workflow_event_and_revision_source(self):
        for name in ['ios-ci', 'codeql']:
            workflow = (REPO / f'.github/workflows/{name}.yml').read_text()
            policy = workflow.split('\njobs:', 1)[0]
            self.assertIn('group: ${{ github.workflow }}-${{ github.event_name }}-'
                          '${{ github.event.pull_request.number || github.ref }}', policy)
            self.assertIn("cancel-in-progress: ${{ github.event_name == 'pull_request' || "
                          "(github.event_name == 'push' && github.ref == 'refs/heads/main') }}", policy)

    def test_full_matrix_keeps_sibling_results_when_a_group_fails(self):
        ci = (REPO / '.github/workflows/ios-ci.yml').read_text()
        matrix = ci.split('  full-validation:', 1)[1].split('  merge-validation:', 1)[0]
        self.assertNotIn('max-parallel: 1', matrix)
        self.assertIn('fail-fast: false', matrix)
        self.assertIn('simulator: [compact, standard]', matrix)


class RoutingTests(unittest.TestCase):
    def test_docs_and_unit_tests_do_not_schedule_ui(self):
        self.assertEqual(classifier.classify(['docs/ARCHITECTURE.md', 'BabySleepTrackerTests/AuthFlowTests.swift']), [])

    def test_home_selects_both_related_suites(self):
        self.assertEqual(set(classifier.classify(['BabySleepTracker/Views/Components/TodaySleepHeroCard.swift'])), classifier.HOME_HERO | classifier.PLAN)

    def test_plan_paths_and_each_ui_suite(self):
        for path in ['BabySleepTracker/Models/TodayPlanPresentation.swift',
                     'BabySleepTracker/Views/Components/TodayPlanCard.swift']:
            self.assertEqual(classifier.classify([path]), ['TodayPlanUITests'])
        for suite in classifier.ALL:
            self.assertEqual(classifier.classify(['BabySleepTrackerUITests/' + suite + '.swift']), [suite])
        actual = set()
        for path in (REPO / 'BabySleepTrackerUITests').glob('*.swift'):
            actual.update(re.findall(r'final class (\w+): XCTestCase', path.read_text()))
        self.assertEqual(actual, set(classifier.ALL), 'Update mappings for new UI suites')

    def test_selection_preserves_all_and_rejects_empty_or_invalid(self):
        self.assertEqual(selection.filters(['ALL']), ['-only-testing:BabySleepTrackerUITests'])
        self.assertEqual(selection.filters(['TodayPlanUITests']),
                         ['-only-testing:BabySleepTrackerUITests/TodayPlanUITests'])
        for invalid in [[], None, {}, 'ALL', ['NewSuite'], [None], [['ALL']]]:
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                selection.filters(invalid)

    def test_mixed_unknown_change_cannot_narrow_coverage(self):
        self.assertEqual(classifier.classify(['BabySleepTracker/Models/TodayPlanPresentation.swift',
                                              'unknown.swift']), ['ALL'])
        for path in classifier.SHARED:
            self.assertEqual(classifier.classify([path]), ['ALL'])

    def test_recording_selects_navigation(self):
        self.assertEqual(classifier.classify(['BabySleepTracker/Views/AddRecordView.swift']), ['RecordingNavigationTests'])

    def test_unknown_and_shared_changes_broaden_selection(self):
        for path in ['new-file.swift', '.github/workflows/ios-ci.yml', 'BabySleepTracker/Services/SleepStore.swift', 'BabySleepTracker/Views/SleepListView.swift', 'BabySleepTrackerUITests/NewTests.swift']:
            with self.subTest(path=path):
                self.assertEqual(classifier.classify([path]), ['ALL'])

    def test_invalid_diff_falls_back_to_all_ui(self):
        result = subprocess.run(['python3', str(ROOT / 'classify-ios.py'), 'invalid-ref', 'also-invalid'], capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(result.stdout), ['ALL'])
        self.assertIn('Classification failed', result.stderr)

    def test_only_successful_full_validation_opens_gate(self):
        outcomes = ['success', 'failure', 'cancelled', 'skipped', '']
        for classification, full_required, full_result in itertools.product(outcomes, ['true', 'false', ''], outcomes):
            with self.subTest(classification=classification, full_required=full_required, full_result=full_result):
                self.assertEqual(gate.approved(classification, full_required, full_result),
                                 classification == 'success' and full_required == 'true' and full_result == 'success')

    def test_pr_evidence_can_only_replace_the_duplicate_main_push(self):
        cases = [
            ('push', 'refs/heads/main', '52173151540', True),
            ('pull_request', 'refs/heads/main', '52173151540', False),
            ('merge_group', 'refs/heads/main', '52173151540', False),
            ('workflow_dispatch', 'refs/heads/main', '52173151540', False),
            ('push', 'refs/tags/v1', '52173151540', False),
            ('push', 'refs/heads/main', 'not-a-run', False),
            ('push', 'refs/heads/main', '', False),
        ]
        for event, ref, reused, expected in cases:
            with self.subTest(event=event, ref=ref, reused=reused):
                context = dict(event=event, ref=ref, reused=reused)
                self.assertEqual(gate.approved('success', 'true', 'skipped', **context), expected)
                self.assertFalse(gate.approved('success', 'false', 'skipped', **context))
                self.assertFalse(gate.approved('failure', 'true', 'skipped', **context))
                for result in ('failure', 'cancelled', ''):
                    self.assertFalse(gate.approved('success', 'true', result, **context))

    def test_matching_pr_required_for_reuse(self):
        subprocess.run(['node', '--test', str(ROOT / 'test-main-validation.cjs')], check=True)


class WorkflowTests(unittest.TestCase):
    def test_test_jobs_still_require_the_exact_simulator(self):
        workflow = (REPO / '.github/workflows/ios-test.yml').read_text()
        tests = workflow.split('\n  test:\n', 1)[1]
        selector = tests.split("python3 - <<'PY'\n", 1)[1].split('\n          PY', 1)[0]
        models = ['iPhone SE (3rd generation)', 'iPhone 16 Pro']
        devices = [{'name': model, 'isAvailable': True, 'udid': str(i), 'state': 'Shutdown'}
                   for i, model in enumerate(models)]
        with tempfile.TemporaryDirectory() as tmp:
            artifacts = pathlib.Path(tmp) / 'CIArtifacts'
            artifacts.mkdir()
            output = artifacts / 'output'
            for i, model in enumerate(models):
                self.assertIn(model, workflow)
                env = dict(os.environ, RUNNER_TEMP=tmp, SIMULATOR_MODEL=model, GITHUB_OUTPUT=str(output))
                for runtime in ('18-5', '18-4'):
                    output.write_text('')
                    data = {'devices': {'com.apple.CoreSimulator.SimRuntime.iOS-' + runtime: devices}}
                    (artifacts / 'devices.json').write_text(json.dumps(data))
                    result = subprocess.run([sys.executable, '-c', textwrap.dedent(selector)],
                                            env=env, capture_output=True, text=True)
                    if runtime == '18-5':
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertIn(f'udid={i}', output.read_text().splitlines())
                    else:
                        self.assertNotEqual(result.returncode, 0)
                        self.assertIn('Required unique', result.stderr)
                        self.assertEqual(output.read_text(), '')

    def test_startup_preflight_fails_without_narrowing_required_coverage(self):
        workflow = (REPO / '.github/workflows/ios-test.yml').read_text()

        def step(name):
            return workflow.split('      - name: ' + name + '\n', 1)[1].split('\n      - ', 1)[0]

        startup = step('Verify application startup')
        validation = step('Build and test selected coverage')
        self.assertIn("if: inputs.tier != 'fast'", startup)
        self.assertNotIn('continue-on-error', startup)
        self.assertNotIn('if: always()', validation)
        self.assertLess(workflow.index('name: Verify application startup'),
                        workflow.index('name: Build and test selected coverage'))
        self.assertLess(workflow.index('name: Export startup evidence'),
                        workflow.index('name: Build and test selected coverage'))
        self.assertIn("if: always() && steps.startup.outcome != 'skipped'", step('Export startup evidence'))
        self.assertIn("if: always() && steps.validation.outcome != 'skipped'", step('Export results and screenshots'))

        with tempfile.TemporaryDirectory() as tmp:
            temporary = pathlib.Path(tmp)
            recorder = temporary / 'python3'
            recorder.write_text(f'#!{sys.executable}\n' + textwrap.dedent('''\
                import json, os, pathlib, sys
                if sys.argv[1].endswith('ios-validation.py'):
                    pathlib.Path(os.environ['RECORDED_COMMAND']).write_text(json.dumps(sys.argv[1:]))
                    sys.exit(int(os.environ.get('FAKE_VALIDATION_EXIT', '0')))
                os.execv(sys.executable, [sys.executable, *sys.argv[1:]])
            '''))
            recorder.chmod(0o755)
            recorded = temporary / 'command.json'
            env = dict(os.environ, RUNNER_TEMP=tmp, SIMULATOR_UDID='pinned-simulator',
                       SIMULATOR_MODEL='iPhone SE (3rd generation)', XCTESTRUN=tmp + '/shared.xctestrun',
                       TIER='full', SHARD='', SIMULATOR_CLASS='compact', SUITES='["PrivacyUITests"]', BUILD_TEST_SECONDS='4500',
                       RECORDED_COMMAND=str(recorded), FAKE_VALIDATION_EXIT='65',
                       PATH=f'{tmp}{os.pathsep}{os.environ["PATH"]}')
            prebuild = step('Build shared test products')
            builder, tests = workflow.split('\n  test:\n')
            self.assertIn("if: inputs.tier == 'full'", builder)
            self.assertIn("needs.build.result == 'success'", tests)
            self.assertNotIn('build-for-testing', tests)
            self.assertLess(workflow.index('name: Build shared test products'),
                            workflow.index('name: Verify application startup'))
            result = subprocess.run(['bash', '-eu', '-c', textwrap.dedent(prebuild.split('        run: |\n', 1)[1])],
                                    cwd=REPO, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 65, result.stdout + result.stderr)
            build = json.loads(recorded.read_text())
            self.assertIn('build-for-testing', build)
            self.assertIn('-quiet', build)
            self.assertEqual(build[build.index('--timeout-seconds') + 1], '900')
            result = subprocess.run(['bash', '-eu', '-c', textwrap.dedent(startup.split('        run: |\n', 1)[1])],
                                    cwd=REPO, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 65, result.stdout + result.stderr)
            arguments = json.loads(recorded.read_text())
            self.assertEqual(arguments[arguments.index('--phase') + 1], 'startup')
            self.assertEqual(arguments[arguments.index('--timeout-seconds') + 1], '600')
            self.assertEqual(arguments[arguments.index('-enableCodeCoverage') + 1], 'YES')
            self.assertIn('test-without-building', arguments)
            self.assertEqual(build[build.index('-scheme') + 1], 'BabySleepTracker')
            self.assertEqual(build[build.index('-enableCodeCoverage') + 1], 'YES')
            self.assertEqual(build[build.index('-configuration') + 1], 'Debug')
            self.assertEqual(build[build.index('-destination') + 1], 'generic/platform=iOS Simulator')
            self.assertIn('ARCHS=' + os.uname().machine, build)
            self.assertEqual(arguments[arguments.index('-xctestrun') + 1], env['XCTESTRUN'])
            self.assertEqual(arguments[arguments.index('-destination') + 1], 'platform=iOS Simulator,id=pinned-simulator')
            startup_filters = [a for a in arguments if a.startswith('-only-testing:')]
            self.assertEqual(startup_filters, ['-only-testing:BabySleepTrackerUITests/PrivacyUITests/testLaunchShowsHome'])
            self.assertIn('func testLaunchShowsHome()', (REPO / 'BabySleepTrackerUITests/PrivacyUITests.swift').read_text())
            startup_bundle = arguments[arguments.index('-resultBundlePath') + 1]

            env['FAKE_VALIDATION_EXIT'] = '0'
            env['SIMULATOR_CLASS'] = 'standard'
            subprocess.run(['bash', '-eu', '-c', textwrap.dedent(startup.split('        run: |\n', 1)[1])],
                           cwd=REPO, env=env, check=True)
            self.assertIn('test-without-building', json.loads(recorded.read_text()))
            env['TIER'] = 'focused'
            subprocess.run(['bash', '-eu', '-c', textwrap.dedent(startup.split('        run: |\n', 1)[1])],
                           cwd=REPO, env=env, check=True)
            self.assertIn('test', json.loads(recorded.read_text()))
            for tier, expected_filters in [('full', []), ('fast', ['-only-testing:BabySleepTrackerTests']),
                                           ('focused', ['-only-testing:BabySleepTrackerUITests/PrivacyUITests'])]:
                with self.subTest(tier=tier):
                    env['TIER'] = tier
                    subprocess.run(['bash', '-eu', '-c', textwrap.dedent(validation.split('        run: |\n', 1)[1])],
                                   cwd=REPO, env=env, check=True)
                    arguments = json.loads(recorded.read_text())
                    self.assertEqual([a for a in arguments if a.startswith('-only-testing:')], expected_filters)
                    self.assertFalse(any(a.startswith('-skip-testing:') for a in arguments))
                    self.assertNotIn('--phase', arguments)
                    self.assertNotEqual(arguments[arguments.index('-resultBundlePath') + 1], startup_bundle)
                    self.assertEqual(arguments[arguments.index('-enableCodeCoverage') + 1], 'YES' if tier == 'full' else 'NO')

            env['TIER'] = 'full'
            for device, shard in itertools.product(['standard', 'compact'], [*shards.GROUPS, 'remaining']):
                env['SIMULATOR_CLASS'] = device
                with self.subTest(device=device, shard=shard):
                    env['SHARD'] = shard
                    subprocess.run(['bash', '-eu', '-c', textwrap.dedent(validation.split('        run: |\n', 1)[1])],
                                   cwd=REPO, env=env, check=True)
                    arguments = json.loads(recorded.read_text())
                    action = 'test-without-building'
                    self.assertEqual(arguments[arguments.index('-xctestrun') + 1], env['XCTESTRUN'])
                    self.assertNotIn('-scheme', arguments)
                    self.assertNotIn('-project', arguments)
                    self.assertEqual(arguments[arguments.index('-parallel-testing-enabled') + 1], 'NO')
                    self.assertEqual(arguments[arguments.index('xcodebuild') + 1], action)
                    self.assertNotIn('-quiet', arguments)
                    filters = [a for a in arguments if a.startswith(('-only-testing:', '-skip-testing:'))]
                    self.assertEqual(filters, shards.filters(shard))
                    self.assertEqual(arguments[arguments.index('-enableCodeCoverage') + 1], 'YES')

    def test_full_matrix_partitions_the_scheme_exactly_once_per_device(self):
        ci = (REPO / '.github/workflows/ios-ci.yml').read_text()
        job = ci.split('  full-validation:\n')[1].split('  merge-validation:')[0]
        self.assertIn('simulator: [compact, standard]', job)
        self.assertNotIn('shard:', job)
        runner = (REPO / '.github/workflows/ios-test.yml').read_text()
        tests = runner.split('\n  test:\n')[1]
        self.assertIn('fail-fast: false', tests)
        matrix = json.loads(re.search(r"shard: .*?&& '(\[.*?\])'", tests).group(1))
        self.assertCountEqual(matrix, [*shards.GROUPS, 'remaining'])
        self.assertIn('SHARD: ${{ matrix.shard }}', runner)
        self.assertRegex(runner, r'name: ios-.*inputs.simulator.*matrix.shard')
        with self.assertRaises(ValueError):
            shards.filters('typo')

        tests = set()
        for path in (REPO / 'BabySleepTrackerUITests').glob('*.swift'):
            for method in re.findall(r'func (test\w+)\(', path.read_text()):
                tests.add(f'BabySleepTrackerUITests/{path.stem}/{method}')
        tests.update(['BabySleepTrackerTests/UnitTests/testExample', 'BabySleepTrackerUITests/NewSuite/testNew'])
        counts = dict.fromkeys(tests, 0)
        for shard in matrix:
            include, exclude = set(), set()
            for flag in shards.filters(shard):
                kind, prefix = flag.split(':')
                matches = {case for case in tests if case == prefix or case.startswith(prefix + '/')}
                self.assertTrue(matches, f'Stale filter: {flag}')
                (include if kind == '-only-testing' else exclude).update(matches)
            for case in (include or tests) - exclude:
                counts[case] += 1
        self.assertEqual({case: n for case, n in counts.items() if n != 1}, {})

    def test_runner_budgets_leave_time_for_shutdown_and_evidence(self):
        workflow = (REPO / '.github/workflows/ios-test.yml').read_text()
        expression = (r"\$\{\{ inputs\.tier == 'full' && "
                      r"\(inputs\.simulator == 'compact' && (\d+) \|\| (\d+)\) \|\| (\d+) \}\}")
        timeouts = re.findall(r'timeout-minutes: ' + expression, workflow)
        self.assertEqual(len(timeouts), 2)
        budget = re.search(r'BUILD_TEST_SECONDS: ' + expression, workflow)
        self.assertIsNotNone(budget)
        limits = list(zip(*timeouts, budget.groups()))
        for tier, values, expected in zip(
            ('compact', 'standard', 'fast/focused'), limits,
            [(177, 121, 7200), (100, 76, 4500), (45, 35, 2040)]
        ):
            with self.subTest(tier=tier):
                job, step, seconds = map(int, values)
                self.assertEqual((job, step, seconds), expected)
                self.assertGreaterEqual(step * 60 - seconds, 60)
                self.assertGreaterEqual(job - step, 10 if tier == 'fast/focused' else 24)

    def test_actual_event_router_draft_fast_ready_and_other_events_full(self):
        workflow = (REPO / '.github/workflows/ios-ci.yml').read_text()
        block = workflow.split('      - id: select', 1)[1].split('        run: |\n', 1)[1].split('\n  fast-xctest:', 1)[0]
        shell = textwrap.dedent(block)
        for event, draft, expected in [('pull_request', 'true', 'false'),
                                        ('pull_request', 'false', 'true'),
                                        ('merge_group', '', 'true'), ('push', '', 'true'),
                                        ('workflow_dispatch', '', 'true')]:
            with self.subTest(event=event, draft=draft), tempfile.TemporaryDirectory() as tmp:
                output = pathlib.Path(tmp) / 'outputs'
                env = dict(os.environ, EVENT_NAME=event, DRAFT=draft, BASE_SHA='HEAD',
                           HEAD_SHA='HEAD', GITHUB_OUTPUT=str(output),
                           GITHUB_STEP_SUMMARY=str(pathlib.Path(tmp) / 'summary'))
                subprocess.run(['bash', '-eu', '-c', shell], cwd=REPO, env=env, check=True)
                self.assertIn('full=' + expected, output.read_text().splitlines())
        self.assertNotIn('  focused-ui:', workflow)
        self.assertIn("if: needs.classify.outputs.full == 'false'", workflow)
        self.assertIn('simulator: [compact, standard]', workflow)
        self.assertIn('if: always()\n    needs: [classify, full-validation]', workflow)

    def test_checkpoint_is_manual_pinned_and_rechecks_freshness(self):
        workflow = (REPO / '.github/workflows/ios-ui-checkpoint.yml').read_text()
        self.assertIn('  workflow_dispatch:', workflow)
        for event in ['pull_request:', 'pull_request_target:', 'issue_comment:', 'push:']:
            self.assertNotIn(event, workflow)
        self.assertEqual(workflow.count("check-ui-request.js').run"), 2)
        self.assertIn('checkout_sha: ${{ needs.validate-request.outputs.head }}', workflow)
        self.assertNotIn('merge-validation:', workflow)
        subprocess.run(['node', '--test', str(ROOT / 'test-ui-request.cjs')], check=True)


if __name__ == '__main__':
    unittest.main()
