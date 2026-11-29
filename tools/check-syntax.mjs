#!/usr/bin/env node
// Swift 源码括号配平 + 常见低级错误静态检查（无编译器环境的兜底手段）。
// 用法：node tools/check-syntax.mjs [文件或目录...]，无参时扫全部 Sources。
// 扫描器逐字符区分：代码 / 行注释 / 块注释 / 三引号串 / 普通串（含 #"…"）/ 串插值。
import { readFileSync, statSync, readdirSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));

/**
 * 返回该源码的括号配平问题列表（空数组 = 通过）。
 * @param {string} src
 */
export function scan(src) {
  const stack = [];
  const problems = [];
  const lineAt = (idx) => src.slice(0, idx).split('\n').length;
  let i = 0;
  const n = src.length;
  while (i < n) {
    const c = src[i];
    if (c === '\n') { i++; continue; }
    // 行注释（只有在字符串外才会走到这里）
    if (c === '/' && src[i + 1] === '/') {
      while (i < n && src[i] !== '\n') i++;
      continue;
    }
    // 块注释（支持嵌套）
    if (c === '/' && src[i + 1] === '*') {
      const openLine = lineAt(i);
      i += 2;
      let depth = 1;
      while (i < n && depth > 0) {
        if (src[i] === '/' && src[i + 1] === '*') { depth++; i += 2; continue; }
        if (src[i] === '*' && src[i + 1] === '/') { depth--; i += 2; continue; }
        i++;
      }
      if (depth > 0) problems.push(`第 ${openLine} 行块注释未闭合`);
      continue;
    }
    // 三引号多行字符串
    if (c === '"' && src[i + 1] === '"' && src[i + 2] === '"') {
      const openLine = lineAt(i);
      i += 3;
      let closed = false;
      while (i < n) {
        if (src[i] === '\\') { i += 2; continue; }
        if (src[i] === '"' && src[i + 1] === '"' && src[i + 2] === '"') { i += 3; closed = true; break; }
        i++;
      }
      if (!closed) problems.push(`第 ${openLine} 行三引号字符串未闭合`);
      continue;
    }
    // 普通字符串（含 #"…" 原样串）
    if (c === '"' || (c === '#' && src[i + 1] === '"')) {
      const openLine = lineAt(i);
      i += c === '#' ? 2 : 1;             // 跳过开引号（关键！）
      let closed = false;
      while (i < n) {
        const ch = src[i];
        if (ch === '\\') { i += 2; continue; }
        if (ch === '"') { i++; closed = true; break; }
        if (ch === '(' && src[i + 1] === '(') {
          // 插值整体跳过：括号自成一体，深度归零后再回到字符串扫描
          i += 2;
          let d = 1;
          while (i < n && d > 0) {
            if (src[i] === '(') d++;
            else if (src[i] === ')') d--;
            if (src[i] === '\\') { i += 2; continue; }
            i++;
          }
          continue;
        }
        i++;
      }
      if (!closed) problems.push(`第 ${openLine} 行字符串未闭合`);
      continue;
    }
    if (c === '{' || c === '(' || c === '[') { stack.push({ c, line: lineAt(i) }); i++; continue; }
    if (c === '}' || c === ')' || c === ']') {
      const want = c === '}' ? '{' : c === ')' ? '(' : '[';
      const top = stack.pop();
      if (!top) problems.push(`第 ${lineAt(i)} 行多余的「${c}」`);
      else if (top.c !== want) problems.push(`第 ${lineAt(i)} 行「${c}」与第 ${top.line} 行「${top.c}」不匹配`);
      i++;
      continue;
    }
    i++;
  }
  for (const s of stack) problems.push(`第 ${s.line} 行「${s.c}」未闭合`);
  return problems;
}

/** 常见的低级错误（宁可误报也不错过的几条） */
function lint(src) {
  const out = [];
  const rules = [
    [/\bcase\s+protocol\s*\(/, 'enum case 不能直接叫 protocol（Swift 关键字），需写 `protocol`'],
    [/\bcase\s+class\s*\(/, 'enum case 不能直接叫 class（Swift 关键字），需写 `class`'],
    [/\bvar\s+\w+\s*:\s*[A-Za-z]+<[^{]*>\s*\{[^}]*\}\s*=\s*/, '计算属性带类型后又赋值，疑似写错'],
  ];
  for (const [re, why] of rules) {
    const m = re.exec(src);
    if (m) out.push(`命中「${why}」：${JSON.stringify(m[0].slice(0, 60))}`);
  }
  return out;
}

/** @param {string} p */
function walk(p) {
  const out = [];
  for (const e of readdirSync(p)) {
    const full = p + '/' + e;
    if (statSync(full).isDirectory()) out.push(...walk(full));
    else if (e.endsWith('.swift')) out.push(full);
  }
  return out;
}

const root = resolve(here, '..');

/** 直接运行本文件时才做全量扫描；被别的脚本 import 时只提供函数，不退出进程 */
const invokedDirectly = process.argv[1] && process.argv[1].endsWith('check-syntax.mjs');
if (invokedDirectly) {
  const args = process.argv.slice(2);
  let targets = [];
  if (args.length) {
    for (const a of args) {
      const f = resolve(a);
      try {
        targets.push(f.endsWith('.swift') ? [f] : walk(f)).flat();
      } catch { /* 忽略不存在的路径 */ }
    }
  } else {
    targets = walk(resolve(root, 'RabbitGateway/Sources'));
  }

  let failed = 0;
  for (const f of targets.sort()) {
    const src = readFileSync(f, 'utf8');
    const problems = [...scan(src), ...lint(src)];
    const rel = f.slice(root.length + 1);
    if (problems.length) {
      failed++;
      console.log(`✗ ${rel}`);
      for (const p of problems) console.log(`   - ${p}`);
    } else {
      console.log(`✔ ${rel}`);
    }
  }
  console.log(failed === 0
    ? `\n全部通过 ✔（${targets.length} 个 Swift 文件，括号配平 + 关键字检查）`
    : `\n${failed} 个文件有问题 ✗`);
  process.exit(failed === 0 ? 0 : 1);
}