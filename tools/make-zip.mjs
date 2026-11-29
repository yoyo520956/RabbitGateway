#!/usr/bin/env node
/**
 * 打包 RabbitGateway 工程（zip，无依赖，store+deflate），
 * 输出到 DSH-Go 的交付目录，方便在 App 里导出 / 分享。
 * 运行：node tools/make-zip.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, '..');
// 首选 DSH-Go 交付目录（workspace/DSH-Go）；沙箱拒绝时回落到会话工作区内，保证交付不被卡住
const preferredDir = path.resolve(repoRoot, '../../DSH-Go');
const fallbackDir = path.resolve(repoRoot, '../_交付-导出');
let deliverDir = preferredDir;
let outFile = path.join(deliverDir, 'RabbitGateway.zip');
const EXCLUDE_DIRS = new Set(['node_modules', '.git', 'DerivedData', 'build', 'xcuserdata']);
const EXCLUDE_FILES = new Set(['.DS_Store']);

/* CRC32 */
const crcTable = (() => {
  const t = new Int32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c;
  }
  return t;
})();
function crc32(buf) {
  let c = ~0;
  for (let i = 0; i < buf.length; i++) c = crcTable[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  return ~c >>> 0;
}

/* 收集文件（相对 repoRoot 的路径） */
function collect(dir, base = dir, out = []) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
    const p = path.join(dir, e.name);
    if (EXCLUDE_DIRS.has(e.name)) continue;
    if (e.isDirectory()) collect(p, base, out);
    else if (!EXCLUDE_FILES.has(e.name)) out.push(path.relative(base, p).split(path.sep).join('/'));
  }
  return out;
}

const files = collect(repoRoot).map((rel) => ({ rel, abs: path.join(repoRoot, rel) }));
if (files.length === 0) {
  console.error('没有文件可打包');
  process.exit(1);
}

/* ZIP 写入（无 zip64，文件都很小）。ZIP 头全部小端：签名 / 长度 / CRC / 偏移都必须是 LE */
function u16(n) { const b = Buffer.alloc(2); b.writeUInt16LE(n & 0xffff, 0); return b; }
function u32(n) { const b = Buffer.alloc(4); b.writeUInt32LE(n >>> 0, 0); return b; }
function dosDateTime(d = new Date()) {
  const time = ((d.getHours() << 11) | (d.getMinutes() << 5) | (d.getSeconds() >> 1)) & 0xffff;
  const date = (((d.getFullYear() - 1980) << 9) | ((d.getMonth() + 1) << 5) | d.getDate()) & 0xffff;
  return { time, date };
}

const chunks = [];
const central = [];
let offset = 0;

for (const f of files) {
  const raw = fs.readFileSync(f.abs);
  const name = Buffer.from('RabbitGateway/' + f.rel, 'utf8');
  const compressed = zlib.deflateRawSync(raw, { level: 9 });
  const crc = crc32(raw);
  const { time, date } = dosDateTime(fs.statSync(f.abs).mtime);

  const local = Buffer.concat([
    u32(0x04034b50), u16(20), u16(0x0800), u16(8), u16(time), u16(date),
    u32(crc), u32(compressed.length), u32(raw.length), u16(name.length), u16(0), name,
  ]);
  chunks.push(local, compressed);

  central.push(Buffer.concat([
    u32(0x02014b50), u16(20), u16(20), u16(0x0800), u16(8), u16(time), u16(date),
    u32(crc), u32(compressed.length), u32(raw.length), u16(name.length), u16(0), u16(0),
    u16(0), u16(0), u32(0), u32(offset), name,
  ]));
  offset += local.length + compressed.length;
}

const centralBuf = Buffer.concat(central);
const eocd = Buffer.concat([
  u32(0x06054b50), u16(0), u16(0), u16(central.length), u16(central.length),
  u32(centralBuf.length), u32(offset), u16(0),
]);

const zipBuf = Buffer.concat([...chunks, centralBuf, eocd]);
try {
  fs.mkdirSync(deliverDir, { recursive: true });
  fs.writeFileSync(outFile, zipBuf);
} catch (err) {
  console.log('无法写入 ' + preferredDir + '（' + err.code + '），回落到会话工作区');
  deliverDir = fallbackDir;
  outFile = path.join(deliverDir, 'RabbitGateway.zip');
  fs.mkdirSync(deliverDir, { recursive: true });
  fs.writeFileSync(outFile, zipBuf);
}

const kb = (n) => (n / 1024).toFixed(1) + ' KB';
console.log('已打包', outFile);
console.log('文件数', files.length, '· 大小', kb(fs.statSync(outFile).size), '· 解压后', kb(files.reduce((s, f) => s + fs.statSync(f.abs).size, 0)));