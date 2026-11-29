#!/usr/bin/env node
/**
 * 把本地 RabbitGateway 工程一键发布到 GitHub（REST API，无需本机 git 可执行文件）。
 *
 * 流程：建仓（不存在时）→ 逐个上传 blob → 建 tree → 建 commit → 更新 main 分支引用。
 * 推送完成后，仓库里的 .github/workflows/ios-build.yml 会自动触发 GitHub Actions 云端编译。
 *
 * 用法：
 *   GITHUB_TOKEN=ghp_xxx node tools/publish-github.mjs --repo RabbitGateway --visibility private
 *   GITHUB_TOKEN=ghp_xxx node tools/publish-github.mjs --repo RabbitGateway --visibility public --message "init"
 *
 * 参数：
 *   --repo <name>          仓库名（默认 RabbitGateway）
 *   --visibility private|public   默认 private
 *   --description <text>   仓库描述
 *   --branch <name>        目标分支（默认 main）
 *   --message <text>       提交信息（默认 "chore: 同步 RabbitGateway 工程"）
 *   --dry-run              只统计文件，不调用 API
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, '..');

const args = process.argv.slice(2);
const opt = (name, dflt) => {
  const i = args.indexOf('--' + name);
  return i >= 0 && args[i + 1] && !args[i + 1].startsWith('--') ? args[i + 1] : dflt;
};
const flag = (name) => args.includes('--' + name);

const TOKEN = process.env.GITHUB_TOKEN || opt('token', '');
const REPO = opt('repo', 'RabbitGateway');
const VISIBILITY = opt('visibility', 'private');
const DESCRIPTION = opt('description', '兔子网关 RabbitGateway · iPhone 本地 AI 网关（one-api 的 iOS 本地移植）');
const BRANCH = opt('branch', 'main');
const MESSAGE = opt('message', 'chore: 同步 RabbitGateway 工程');
const DRY = flag('dry-run');

if (!TOKEN && !DRY) {
  console.error('缺少访问令牌：请设置环境变量 GITHUB_TOKEN=ghp_xxx');
  process.exit(2);
}

const API = 'https://api.github.com';
const H = {
  'Accept': 'application/vnd.github+json',
  'X-GitHub-Api-Version': '2022-11-28',
  'User-Agent': 'dsh-rabbitgateway-publisher',
  ...(TOKEN ? { 'Authorization': 'Bearer ' + TOKEN } : {}),
};

async function api(method, url, body) {
  const res = await fetch(API + url, {
    method,
    headers: { ...H, ...(body ? { 'Content-Type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let data = null;
  try { data = text ? JSON.parse(text) : null; } catch { data = { raw: text }; }
  if (!res.ok) {
    const msg = data && data.message ? data.message : res.statusText;
    const e = new Error(`${method} ${url} → ${res.status} ${msg}`);
    e.status = res.status;
    e.data = data;
    throw e;
  }
  return data;
}

const EXCLUDE_DIRS = new Set(['.git', 'node_modules', 'build', 'DerivedData', 'xcuserdata', '.github-cache']);
const EXCLUDE_FILES = new Set(['.DS_Store', 'RabbitGateway.zip']);

function collect(dir, base = dir, out = []) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
    if (EXCLUDE_DIRS.has(e.name)) continue;
    const p = path.join(dir, e.name);
    if (e.isDirectory()) collect(p, base, out);
    else if (!EXCLUDE_FILES.has(e.name) && !p.endsWith('.ipa')) out.push(path.relative(base, p).split(path.sep).join('/'));
  }
  return out;
}

const files = collect(repoRoot);
let totalBytes = 0;
for (const rel of files) totalBytes += fs.statSync(path.join(repoRoot, rel)).size;
console.log(`待上传文件 ${files.length} 个 · ${(totalBytes / 1024).toFixed(1)} KB`);
if (DRY) {
  console.log(files.join('\n'));
  process.exit(0);
}

const user = await api('GET', '/user');
const owner = opt('owner', user.login);
console.log('登录账号：' + user.login);

let created = false;
let repoInfo = null;
const repoApi0 = `/repos/${owner}/${REPO}`;
try {
  repoInfo = await api('GET', repoApi0);
  console.log(`仓库已存在：${repoInfo.html_url}（${repoInfo.private ? '私有' : '公开'}），直接同步内容`);
} catch (e) {
  if (e.status !== 404) throw e;
  try {
    const repo = await api('POST', '/user/repos', {
      name: REPO,
      description: DESCRIPTION,
      private: VISIBILITY !== 'public',
      auto_init: false,
      has_issues: true,
    });
    console.log(`已创建仓库：${repo.html_url}（${repo.private ? '私有' : '公开'}）`);
    created = true;
  } catch (e2) {
    if (e2.status === 422) {
      console.log(`仓库 ${owner}/${REPO} 已存在，直接同步内容`);
    } else {
      console.error('创建仓库失败：' + e2.message);
      console.error('提示：fine-grained token 不能建仓库；请先在网页上建好同名仓库，或改用 classic token（repo + workflow 权限）。');
      throw e2;
    }
  }
}

const repoApi = `/repos/${owner}/${REPO}`;

// 空仓库不允许直接建 blob，先用 Contents API 落一个初始提交，把仓库“点亮”
const repoIsEmpty = !!repoInfo && (repoInfo.empty === true || !repoInfo.pushed_at || repoInfo.size === 0);
if (repoIsEmpty) {
  await api('PUT', `${repoApi}/contents/.gitkeep`, {
    message: 'chore: 初始化仓库',
    content: Buffer.from('# RabbitGateway\n').toString('base64'),
  });
  console.log('空仓库已通过 Contents API 初始化');
}

// 1) 上传 blob（文本与二进制统一走 base64，避免编码问题）
const CONCURRENCY = 6;
const shaByPath = new Map();
let done = 0;
const queue = [...files];
async function worker() {
  while (queue.length) {
    const rel = queue.shift();
    const buf = fs.readFileSync(path.join(repoRoot, rel));
    const blob = await api('POST', `${repoApi}/git/blobs`, {
      content: buf.toString('base64'),
      encoding: 'base64',
    });
    shaByPath.set(rel, blob.sha);
    done++;
    if (done % 15 === 0 || done === files.length) console.log(`  blob ${done}/${files.length}`);
  }
}
await Promise.all(Array.from({ length: Math.min(CONCURRENCY, files.length) }, worker));

// 2) 建 tree
const tree = await api('POST', `${repoApi}/git/trees`, {
  tree: files.map((rel) => ({ path: rel, mode: '100644', type: 'blob', sha: shaByPath.get(rel) })),
});
console.log('tree sha: ' + tree.sha);

// 3) 建 commit（父提交取当前分支尖端，没有则作为根提交）
let parent = null;
try {
  const ref = await api('GET', `${repoApi}/git/ref/heads/${BRANCH}`);
  parent = ref.object.sha;
} catch (e) {
  if (e.status !== 404) throw e;
}
const commit = await api('POST', `${repoApi}/git/commits`, {
  message: MESSAGE,
  tree: tree.sha,
  ...(parent ? { parents: [parent] } : {}),
});
console.log('commit sha: ' + commit.sha);

// 4) 更新 / 新建分支引用
try {
  await api('PATCH', `${repoApi}/git/refs/heads/${BRANCH}`, { sha: commit.sha, force: true });
  console.log(`已更新分支 ${BRANCH}`);
} catch (e) {
  if (e.status !== 422 && e.status !== 404) throw e;
  await api('POST', `${repoApi}/git/refs`, { ref: `refs/heads/${BRANCH}`, sha: commit.sha });
  console.log(`已创建分支 ${BRANCH}`);
}

const html = `https://github.com/${owner}/${REPO}`;
console.log('\n✅ 已推送完成');
console.log('仓库：' + html);
console.log('Actions：' + html + '/actions');
console.log('（若 Actions 没有自动触发，在 Actions 页面点 “I understand, run my workflows” 一下即可）');
