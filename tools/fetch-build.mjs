#!/usr/bin/env node
/**
 * 查看 GitHub Actions 云端编译状态并下载产物（IPA）。
 *
 * 用法：
 *   GITHUB_TOKEN=ghp_xxx node tools/fetch-build.mjs --repo RabbitGateway runs
 *   GITHUB_TOKEN=ghp_xxx node tools/fetch-build.mjs --repo RabbitGateway watch [--run <id>] [--timeout 3600]
 *   GITHUB_TOKEN=ghp_xxx node tools/fetch-build.mjs --repo RabbitGateway artifact --run <id> --name RabbitGateway-unsigned-ipa --out <目录>
 *
 * 产物会被解压到 --out 指定的目录（默认 ../_交付-导出/github-actions）。
 */
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';

const args = process.argv.slice(2);
const VALUE_OPTS = new Set(['repo', 'owner', 'name', 'out', 'run', 'timeout', 'token']);
const optMap = {};
let cmd = 'runs';
let cmdSet = false;
for (let i = 0; i < args.length; i++) {
  const a = args[i];
  if (a.startsWith('--')) {
    const k = a.slice(2);
    if (VALUE_OPTS.has(k) && args[i + 1] !== undefined) { optMap[k] = args[i + 1]; i++; }
    else optMap[k] = true;
  } else if (!cmdSet) { cmd = a; cmdSet = true; }
}
const opt = (name, dflt) => (optMap[name] === undefined || optMap[name] === true ? dflt : optMap[name]);

const TOKEN = process.env.GITHUB_TOKEN || opt('token', '');
const REPO = opt('repo', 'RabbitGateway');
const OWNER = opt('owner', '');
const API = 'https://api.github.com';
const H = {
  'Accept': 'application/vnd.github+json',
  'X-GitHub-Api-Version': '2022-11-28',
  'User-Agent': 'dsh-rabbitgateway-builder',
  'Authorization': 'Bearer ' + TOKEN,
};

async function api(method, url) {
  const res = await fetch(API + url, { method, headers: H });
  const text = await res.text();
  let data = null;
  try { data = text ? JSON.parse(text) : null; } catch { data = { raw: text }; }
  if (!res.ok) {
    const e = new Error(`${method} ${url} → ${res.status} ${data && data.message ? data.message : res.statusText}`);
    e.status = res.status;
    throw e;
  }
  return data;
}

/* ---------- 最小 ZIP 解包器（Actions 产物包） ---------- */
function unzip(buf, destDir) {
  let eocd = -1;
  for (let i = buf.length - 22; i >= 0 && i > buf.length - 22 - 65536; i--) {
    if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
  }
  if (eocd < 0) throw new Error('不是合法的 zip 文件');
  const count = buf.readUInt16LE(eocd + 10);
  let off = buf.readUInt32LE(eocd + 16);
  const written = [];
  for (let i = 0; i < count; i++) {
    if (buf.readUInt32LE(off) !== 0x02014b50) throw new Error('中央目录损坏');
    const method = buf.readUInt16LE(off + 10);
    const compSize = buf.readUInt32LE(off + 20);
    const nameLen = buf.readUInt16LE(off + 28);
    const extraLen = buf.readUInt16LE(off + 30);
    const commentLen = buf.readUInt16LE(off + 32);
    const extAttrs = buf.readUInt32LE(off + 38);
    const localOff = buf.readUInt32LE(off + 42);
    const name = buf.slice(off + 46, off + 46 + nameLen).toString('utf8');
    off += 46 + nameLen + extraLen + commentLen;

    const lNameLen = buf.readUInt16LE(localOff + 26);
    const lExtraLen = buf.readUInt16LE(localOff + 28);
    const dataStart = localOff + 30 + lNameLen + lExtraLen;
    const raw = buf.slice(dataStart, dataStart + compSize);
    const isDir = name.endsWith('/');
    const target = path.join(destDir, name);
    if (isDir) {
      fs.mkdirSync(target, { recursive: true });
      continue;
    }
    fs.mkdirSync(path.dirname(target), { recursive: true });
    const data = method === 0 ? raw : zlib.inflateRawSync(raw);
    fs.writeFileSync(target, data);
    const mode = (extAttrs >>> 16) & 0o777;
    if (mode) { try { fs.chmodSync(target, mode); } catch { /* ignore */ } }
    written.push({ name, size: data.length });
  }
  return written;
}

/* ---------- 子命令 ---------- */
async function resolveRepo() {
  if (OWNER) return `${OWNER}/${REPO}`;
  const me = await api('GET', '/user');
  return `${me.login}/${REPO}`;
}

async function listRuns(repo) {
  const data = await api('GET', `/repos/${repo}/actions/runs?per_page=10`);
  const runs = data.workflow_runs || [];
  if (!runs.length) { console.log('还没有任何构建记录'); return; }
  for (const r of runs) {
    console.log([
      r.id,
      (r.status + '/' + (r.conclusion || '-')).padEnd(22),
      r.name,
      r.head_branch,
      r.created_at,
      r.html_url,
    ].join('  '));
  }
}

async function latestRun(repo) {
  const data = await api('GET', `/repos/${repo}/actions/runs?per_page=10`);
  const runs = (data.workflow_runs || []).filter((r) => r.name.includes('iOS') || r.name.includes('Build') || true);
  if (!runs.length) throw new Error('没有找到构建记录');
  return runs[0];
}

async function watchRun(repo, runId, timeoutSec) {
  const deadline = Date.now() + timeoutSec * 1000;
  let last = '';
  while (Date.now() < deadline) {
    const run = await api('GET', `/repos/${repo}/actions/runs/${runId}`);
    const line = `${run.status}/${run.conclusion || '-'}`;
    if (line !== last) { console.log(new Date().toISOString(), line, run.html_url); last = line; }
    if (run.status === 'completed') {
      console.log(run.conclusion === 'success' ? '✅ 构建成功' : `❌ 构建结束：${run.conclusion}`);
      return run;
    }
    await new Promise((r) => setTimeout(r, 15000));
  }
  throw new Error('等待超时');
}

async function downloadArtifact(repo, runId, name, outDir) {
  const list = await api('GET', `/repos/${repo}/actions/artifacts?per_page=50`);
  let arts = list.artifacts || [];
  if (runId) arts = arts.filter((a) => String(a.workflow_run?.id) === String(runId) || String(a.run_id) === String(runId));
  if (name) arts = arts.filter((a) => a.name === name);
  if (!arts.length) throw new Error('没有找到产物（名字可能不对）');
  const art = arts[0];
  console.log('下载产物：' + art.name + ' · ' + art.size_in_bytes + ' bytes');
  const res = await fetch(`${API}/repos/${repo}/actions/artifacts/${art.id}/zip`, { headers: H });
  if (!res.ok) throw new Error('下载失败 ' + res.status);
  const buf = Buffer.from(await res.arrayBuffer());
  fs.mkdirSync(outDir, { recursive: true });
  const written = unzip(buf, outDir);
  for (const w of written) console.log('  解出：' + w.name + ' · ' + w.size + ' bytes');
  return written;
}

async function listJobs(repo, runId) {
  const data = await api('GET', `/repos/${repo}/actions/runs/${runId}/jobs?per_page=50`);
  for (const j of data.jobs || []) {
    console.log(`\n■ ${j.name}  [${j.status}/${j.conclusion}]  (${j.html_url})`);
    for (const s of j.steps || []) {
      console.log(`   ${(s.conclusion || s.status || '-').padEnd(10)} ${s.name}`);
    }
  }
  console.log('\n（失败的步骤可用网页查看完整日志：' + `https://github.com/${repo}/actions/runs/${runId}` + '）');
}

async function jobLog(repo, jobId, outFile) {
  const res = await fetch(`${API}/repos/${repo}/actions/jobs/${jobId}/logs`, { headers: H, redirect: 'follow' });
  if (!res.ok) throw new Error('取日志失败 ' + res.status);
  const text = await res.text();
  const dest = outFile || path.resolve(process.cwd(), '../_交付-导出/github-actions/joblog.txt');
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  fs.writeFileSync(dest, text);
  console.log('日志已保存：' + dest + '（' + text.length + ' 字符）');
  const hits = text.split('\n').filter((l) => /error|warning:|failed|BUILD |xcodebuild:|Exception/i.test(l));
  console.log('--- 关键行（前 60 条）---');
  console.log(hits.slice(0, 60).join('\n'));
}

async function main() {
  if (!TOKEN) {
    console.error('缺少访问令牌：请设置环境变量 GITHUB_TOKEN=ghp_xxx');
    process.exit(2);
  }
  const repo = await resolveRepo();
  console.log('仓库：' + repo);
  if (cmd === 'runs') await listRuns(repo);
  else if (cmd === 'jobs') {
    const run = opt('run', '') || (await latestRun(repo)).id;
    await listJobs(repo, run);
  } else if (cmd === 'joblog') {
    const job = opt('job', '');
    if (!job) {
      const run = opt('run', '') || (await latestRun(repo)).id;
      const data = await api('GET', `/repos/${repo}/actions/runs/${run}/jobs?per_page=50`);
      const failed = (data.jobs || []).find((j) => j.conclusion === 'failure') || (data.jobs || [])[0];
      if (!failed) throw new Error('没有找到 job');
      console.log('使用 job: ' + failed.name + ' (' + failed.id + ')');
      await jobLog(repo, failed.id, opt('out', ''));
    } else {
      await jobLog(repo, job, opt('out', ''));
    }
  } else if (cmd === 'watch') {
    const run = opt('run', '') || (await latestRun(repo)).id;
    await watchRun(repo, run, Number(opt('timeout', '3600')));
  } else if (cmd === 'artifact') {
    const run = opt('run', '');
    const out = opt('out', path.resolve(process.cwd(), '../_交付-导出/github-actions'));
    await downloadArtifact(repo, run, opt('name', ''), out);
  } else {
    console.error('未知子命令：' + cmd + '（可用：runs / watch / artifact）');
    process.exit(2);
  }
}

export { unzip };

if (process.argv[1] && import.meta.url.endsWith(path.basename(process.argv[1]))) {
  await main();
}
