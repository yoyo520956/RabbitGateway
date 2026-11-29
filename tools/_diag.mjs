const TOKEN = process.env.GITHUB_TOKEN;
const H = {
  'Accept': 'application/vnd.github+json',
  'X-GitHub-Api-Version': '2022-11-28',
  'User-Agent': 'dsh-diag',
  'Authorization': 'Bearer ' + TOKEN,
};
const repo = 'yoyo520956/RabbitGateway';
async function get(url) {
  const r = await fetch('https://api.github.com' + url, { headers: H });
  const t = await r.text();
  try { return { status: r.status, data: JSON.parse(t) }; } catch { return { status: r.status, data: t }; }
}
const run = await get(`/repos/${repo}/actions/runs/46281740134`);
console.log('=== run ===');
console.log(JSON.stringify({
  status: run.data.status, conclusion: run.data.conclusion,
  path: run.data.path, event: run.data.event, head_sha: run.data.head_sha,
  run_attempt: run.data.run_attempt,
}, null, 2));
console.log('run url:', run.data.html_url);

const checks = await get(`/repos/${repo}/commits/${run.data.head_sha}/check-runs`);
console.log('\n=== check-runs ===');
for (const c of checks.data.check_runs || []) {
  console.log(`${c.name} :: ${c.conclusion} :: ${c.html_url}`);
  console.log('  output.title:', c.output && c.output.title);
  console.log('  output.summary:', (c.output && c.output.summary || '').slice(0, 800));
  console.log('  output.text:', (c.output && c.output.text || '').slice(0, 800));
}
const suites = await get(`/repos/${repo}/commits/${run.data.head_sha}/check-suites`);
console.log('\n=== check-suites ===');
for (const s of suites.data.check_suites || []) {
  console.log(s.conclusion, '::', s.app && s.app.name, '::', s.html_url);
}
const wf = await get(`/repos/${repo}/actions/workflows`);
console.log('\n=== workflows ===');
console.log(JSON.stringify((wf.data.workflows || []).map((w) => ({ name: w.name, path: w.path, state: w.state, id: w.id })), null, 2));
