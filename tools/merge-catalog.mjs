#!/usr/bin/env node
/**
 * 把 staging/*.frag（Swift 数组字面量）合并进 ModelCatalog.swift。
 * 去重规则：主库已有同名 model 的条目优先保留（主库是官网核实过的版本），
 *           片段中的同名字段被跳过；片段内部同名也只留第一条。
 * 运行：node tools/merge-catalog.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, '..');
const catalogFile = path.join(repoRoot, 'RabbitGateway/Sources/Data/ModelCatalog.swift');
const stagingDir = path.join(here, 'catalog-staging');

let src = fs.readFileSync(catalogFile, 'utf8');
const frags = fs.existsSync(stagingDir)
  ? fs.readdirSync(stagingDir).filter((f) => f.endsWith('.frag')).sort()
  : [];

// 拆分数组字面量为单条 ModelSpec(...) 条目
function splitEntries(body) {
  const entries = [];
  let depth = 0, start = -1, inStr = false, esc = false;
  for (let i = 0; i < body.length; i++) {
    const c = body[i];
    if (inStr) {
      if (esc) esc = false;
      else if (c === '\\') esc = true;
      else if (c === '"') inStr = false;
      continue;
    }
    if (c === '"') { inStr = true; continue; }
    if (c === '(') { if (depth === 0) start = i; depth++; continue; }
    if (c === ')') {
      depth--;
      if (depth === 0 && start >= 0) {
        entries.push(body.slice(start, i + 1));
        start = -1;
      }
    }
  }
  return entries;
}

const existing = new Set([...src.matchAll(/model:\s*"([^"]+)"/g)].map((m) => m[1].toLowerCase()));
console.log('主库现有条目:', existing.size);

let totalAdded = 0;
for (const frag of frags) {
  const name = frag.replace(/\.frag$/, '').replace(/[^a-zA-Z0-9]/g, '');
  if (src.includes(`static let ${name}: [ModelSpec]`)) {
    console.log('跳过（已合并）:', frag);
    continue;
  }
  const body = fs.readFileSync(path.join(stagingDir, frag), 'utf8').trim();
  const entries = splitEntries(body);
  const kept = [];
  const localSeen = new Set();
  let skipped = 0;
  for (const e of entries) {
    const m = e.match(/model:\s*"([^"]+)"/);
    if (!m) continue;
    const key = m[1].toLowerCase();
    if (existing.has(key) || localSeen.has(key)) { skipped++; continue; }
    localSeen.add(key);
    kept.push(e);
  }
  if (kept.length === 0) {
    console.log(`跳过 ${frag}：${skipped} 条全部重复`);
    continue;
  }
  const arrayBody = `[\n${kept.map((e) => '    ' + e).join(',\n')}\n]`;
  const segment = `    private static let ${name}: [ModelSpec] = ${arrayBody}\n\n`;
  const anchor = '    static let all: [ModelSpec] =';
  if (!src.includes(anchor)) { console.error('找不到 all 锚点'); process.exit(1); }
  src = src.replace(anchor, segment + anchor);
  src = src.replace(/(\n\s*\+ amazon \+ ollama)/, `$1 + ${name}`);
  totalAdded += kept.length;
  console.log(`已合并 ${frag}：新增 ${kept.length} 条，跳过重复 ${skipped} 条`);
}

if (totalAdded > 0) {
  fs.writeFileSync(catalogFile, src);
  console.log('ModelCatalog.swift 已更新，新增', totalAdded, '条');
}
