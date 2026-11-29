#!/usr/bin/env node
/**
 * 校验模型参数库：统计条目数、按规范名查重（first-wins 由 lookup 保证，重复仅提示）。
 * 运行：node tools/check-catalog.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const file = path.resolve(here, '../RabbitGateway/Sources/Data/ModelCatalog.swift');
if (!fs.existsSync(file)) {
  console.log('ModelCatalog.swift 尚未落盘');
  process.exit(0);
}
const src = fs.readFileSync(file, 'utf8');
const names = [...src.matchAll(/model:\s*"([^"]+)"/g)].map((m) => m[1]);
const seen = new Map();
const dup = [];
for (const n of names) {
  const key = n.toLowerCase().trim();
  if (seen.has(key)) dup.push(n); else seen.set(key, n);
}
console.log('条目数:', names.length, '· 去重后:', seen.size, '· 重复:', dup.length);
if (dup.length) console.log('重复项:', dup.slice(0, 20).join(', '));
process.exit(dup.length ? 1 : 0);
