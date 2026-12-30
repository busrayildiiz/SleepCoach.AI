// Match the tree tested on GitHub's synthetic merge to the later main commit.
async function validatedRun({github, context, tree}) {
  if (context.eventName !== 'push' || context.ref !== 'refs/heads/main' ||
      context.payload.forced !== false || !/^[0-9a-f]{40}$/.test(tree)) return;

  const repo = context.repo;
  const name = repo.owner + '/' + repo.repo;
  const {data: prs} = await github.rest.repos.listPullRequestsAssociatedWithCommit({
    ...repo, commit_sha: context.sha,
  });
  if (prs.length !== 1) return;
  const pr = prs[0];
  if (!pr.merged_at || pr.merge_commit_sha !== context.sha || pr.base.ref !== 'main' ||
      pr.base.sha !== context.payload.before || pr.base.repo?.full_name !== name ||
      pr.head.repo?.full_name !== name || !/^[0-9a-f]{40}$/.test(pr.head.sha)) return;

  // Do not filter for success. A newer failure must invalidate an older success.
  const {data: runs} = await github.rest.actions.listWorkflowRuns({
    ...repo, workflow_id: 'ios-ci.yml', event: 'pull_request', head_sha: pr.head.sha, per_page: 1,
  });
  const run = runs.workflow_runs[0];
  if (run?.status !== 'completed' || run.conclusion !== 'success' || run.event !== 'pull_request' ||
      run.path !== '.github/workflows/ios-ci.yml' || run.head_sha !== pr.head.sha ||
      run.head_repository?.full_name !== name) return;

  const {data: {jobs}} = await github.rest.actions.listJobsForWorkflowRun({
    ...repo, run_id: run.id, filter: 'latest', per_page: 100,
  });
  const gate = jobs.find(job => job.name === 'merge-validation' && job.conclusion === 'success');
  if (!gate?.steps?.some(step => step.name === `Record PR #${pr.number} tree ${tree}` &&
      step.conclusion === 'success')) return;
  for (const device of ['standard', 'compact']) {
    for (const shard of ['review', 'navigation', 'plan', 'remaining']) {
      const expected = `full-validation (${device}) / test (${shard})`;
      if (!jobs.some(job => job.name === expected && job.conclusion === 'success')) return;
    }
  }
  return run.id;
}

async function run({github, context, core, tree}) {
  let id;
  try {
    id = await validatedRun({github, context, tree});
  } catch (error) {
    core.warning(`Could not verify PR validation (${error.status || 'API error'}). Running full iOS CI.`);
  }
  if (Number.isSafeInteger(id) && id > 0) {
    const url = `${context.serverUrl}/${context.repo.owner}/${context.repo.repo}/actions/runs/${id}`;
    await core.summary.addRaw(`Identical tree ${tree}. Reusing [full validation on both devices](${url}).\n`).write();
    core.setOutput('run_id', String(id));
  } else {
    core.info('No matching full PR validation. Running both simulators.');
  }
}
module.exports = {validatedRun, run};
