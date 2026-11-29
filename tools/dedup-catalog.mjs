#!/usr/bin/env node
/**
 * 参数库去重：主库（官网核实过的 spec(...) 形式）优先，
 * 片段里的同模型条目被剔除；同时检测片段内部重名。
 * 运行：node tools/dedup-catalog.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, '..');
const file = path.join(repoRoot, 'RabbitGateway/Sources/Data/ModelCatalog.swift');
let src = fs.readFileSync(file, 'utf8');

// 1) 收集主库（片段之外）的模型名：spec("name", ...) 形式
const mainPart = src.replace(/private static let (china|openSource|usEu): \[ModelSpec\] = \[[\s\S]*?\n    \]\n/g, '');
const mainNames = new Set();
for (const m of mainPart.matchAll(/\bspec\(\s*"([^"]+)"/g)) mainNames.add(m[1].toLowerCase());
for (const m of mainPart.matchAll(/ModelSpec\(model:\s*"([^"]+)"/g)) mainNames.add(m[1].toLowerCase());
console.log('主库（官网核实）条目:', mainNames.size);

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
      if (depth === 0 && start >= 0) { entries.push(body.slice(start, i + 1)); start = -1; }
    }
  }
  return entries;
}

let removed = 0;
// 全局 first-wins：片段按 china → openSource → usEu 顺序处理，
// 同一 model 只保留首次出现者（主库官网核实版本永远优先）
const globalSeen = new Set(mainNames);
src = src.replace(/private static let (china|openSource|usEu): \[ModelSpec\] = \[([\s\S]*?)\n    \]/g, (whole, varName, body) => {
  const entries = splitEntries(body);
  const kept = [];
  for (const e of entries) {
    const m = e.match(/model:\s*"([^"]+)"/);
    if (!m) continue;
    const key = m[1].toLowerCase();
    if (globalSeen.has(key)) { removed++; console.log('  剔除重复:', m[1]); continue; }
    globalSeen.add(key);
    kept.push(e);
  }
  return `private static let ${varName}: [ModelSpec] = [\n${kept.map((e) => '    ' + e).join(',\n')}\n    ]`;
});

fs.writeFileSync(file, src);
console.log('剔除重复条目:', removed);

// 复检
const all = [...src.matchAll(/model:\s*"([^"]+)"/g)].map((m) => m[1].toLowerCase());
for (const m of src.matchAll(/\bspec\(\s*"([^"]+)"/g)) all.push(m[1].toLowerCase());
const counts = {};
for (const n of all) counts[n] = (counts[n] || 0) + 1;
const dups = Object.entries(counts).filter(([, c]) => c > 1);
console.log('总条目:', all.length, '· 唯一:', Object.keys(counts).length, '· 重复:', dups.length);
if (dups.length) console.log('重复:', dups.map(([n]) => n).join(', '));
