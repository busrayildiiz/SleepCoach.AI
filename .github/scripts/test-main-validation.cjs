const {test} = require('node:test');
const assert = require('node:assert/strict');
const {validatedRun, run} = require('./check-main-validation.js');

function request() {
  const repo = {full_name: 'owner/app'};
  const tree = 'b'.repeat(40);
  const context = {
    repo: {owner: 'owner', repo: 'app'}, sha: 'c'.repeat(40),
    eventName: 'push', ref: 'refs/heads/main', payload: {before: 'a'.repeat(40), forced: false},
  };
  const pr = {
    number: 66, merged_at: '2026-12-27T23:21:19Z', merge_commit_sha: context.sha,
    base: {repo, ref: 'main', sha: context.payload.before}, head: {repo, sha: 'd'.repeat(40)},
  };
  // The API can return no pull_requests on a successful run once the PR has merged.
  const run = {id: 100, head_sha: pr.head.sha, head_repository: repo, event: 'pull_request',
    path: '.github/workflows/ios-ci.yml', status: 'completed', conclusion: 'success', pull_requests: []};
  const step = {name: 'Record PR #66 tree ' + tree, conclusion: 'success'};
  const jobs = [{name: 'merge-validation', conclusion: 'success', steps: [step]}];
  for (const device of ['compact', 'standard']) {
    for (const shard of ['review', 'navigation', 'plan', 'remaining']) {
      jobs.push({name: 'full-validation (' + device + ') / test (' + shard + ')', conclusion: 'success'});
    }
  }
  const github = {rest: {
    repos: {listPullRequestsAssociatedWithCommit: async () => ({data: [pr]})},
    actions: {
      listWorkflowRuns: async () => ({data: {workflow_runs: [run]}}),
      listJobsForWorkflowRun: async () => ({data: {jobs}}),
    },
  }};
  return {context, github, tree, run, pr, jobs, step};
}

test('a successful PR with the exact tested tree can cover its squash merge', async () => {
  const input = request();
  assert.notEqual(input.context.sha, input.pr.head.sha);
  assert.equal(await validatedRun(input), 100);
});

test('the classifier publishes a run ID only after successful verification', async () => {
  const input = request();
  const outputs = {};
  const core = {
    setOutput(key, value) { outputs[key] = value; },
    summary: {addRaw() { return this; }, async write() {}},
    info() {}, warning() {},
  };
  await run({...input, core});
  assert.deepEqual(outputs, {run_id: '100'});
  delete outputs.run_id;
  input.github.rest.actions.listJobsForWorkflowRun = async () => { throw new Error('API unavailable'); };
  await run({...input, core});
  assert.deepEqual(outputs, {});
});

test('all ambiguous or stale merges fall back to full validation', async () => {
  for (const change of [
    x => x.context.eventName = 'pull_request',
    x => x.context.ref = 'refs/tags/v1',
    x => x.context.payload.forced = true,
    x => x.context.payload.before = 'e'.repeat(40),
    x => x.github.rest.repos.listPullRequestsAssociatedWithCommit = async () => ({data: []}),
    x => x.github.rest.repos.listPullRequestsAssociatedWithCommit = async () => ({data: [x.pr, x.pr]}),
    x => x.pr.merged_at = null, x => x.pr.merge_commit_sha = 'e'.repeat(40),
    x => x.pr.base.ref = 'other', x => x.pr.head.repo = {full_name: 'fork/app'},
    x => x.run.head_sha = 'e'.repeat(40), x => x.run.head_repository = null,
    x => x.run.event = 'workflow_dispatch', x => x.run.path = '.github/workflows/ios-ui-checkpoint.yml',
    x => x.run.conclusion = 'failure', x => x.run.status = 'in_progress',
    x => x.tree = 'e'.repeat(40), x => x.pr.number = 67,
    x => x.step.conclusion = 'skipped', x => x.jobs[0].conclusion = 'failure',
    x => x.jobs.pop(), x => x.jobs[1].conclusion = 'cancelled',
    x => x.jobs[2].name = x.jobs[3].name,
  ]) {
    const input = request();
    change(input);
    assert.equal(await validatedRun(input), undefined, change.toString());
  }
});
