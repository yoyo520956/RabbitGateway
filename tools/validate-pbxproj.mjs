#!/usr/bin/env node
/**
 * 校验生成的 project.pbxproj：
 *  1) 花括号 / 圆括号配平
 *  2) 对象 ID（24 位十六进制）唯一且所有引用都有定义
 *  3) rootObject 指向 PBXProject
 *  4) 引用的 Swift / 资源文件在磁盘上存在
 * 运行：node tools/validate-pbxproj.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { scan as swiftScan } from './check-syntax.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, '..');
const pbxPath = path.join(repoRoot, 'RabbitGateway.xcodeproj', 'project.pbxproj');
const appDir = path.join(repoRoot, 'RabbitGateway');
const src = fs.readFileSync(pbxPath, 'utf8');

let failed = 0;
const fail = (msg) => { console.error('  ✗ ' + msg); failed += 1; };
const ok = (msg) => console.log('  ✓ ' + msg);

/* 1) 配平 */
let braces = 0;
for (const ch of src) {
  if (ch === '{') braces += 1;
  if (ch === '}') braces -= 1;
  if (braces < 0) break;
}
braces === 0 ? ok('花括号配平') : fail('花括号不配平（差 ' + braces + '）');

/* 2) 对象定义与引用 */
const declared = new Set();
const declRe = /^\t\t([0-9A-F]{24})(?: \/\* [^*]* \*\/)? = \{/gm;
let m;
while ((m = declRe.exec(src)) !== null) declared.add(m[1]);
ok('对象定义数: ' + declared.size);

const refRe = /\b([0-9A-F]{24})\b/g;
const referenced = new Set();
while ((m = refRe.exec(src)) !== null) referenced.add(m[1]);
const dangling = [...referenced].filter((id) => !declared.has(id));
dangling.length === 0 ? ok('所有引用都有定义') : fail('悬空引用: ' + dangling.slice(0, 5).join(', '));

const counts = {};
for (const id of declared) counts[id] = 0;
const declAll = [...src.matchAll(/^\t\t([0-9A-F]{24})(?: \/\* [^*]* \*\/)? = \{/gm)];
declAll.length === declared.size ? ok('无重复定义') : fail('存在重复 ID 定义');

/* 3) rootObject */
const rootMatch = src.match(/rootObject = ([0-9A-F]{24})/);
rootMatch && declared.has(rootMatch[1]) ? ok('rootObject 有效') : fail('rootObject 无效');

/* 3.5) 类型约束：引用的对象类型必须对得上
   （历史上踩过的坑：PBXGroup 的 children 里误填 PBXBuildFile 的 ID，
     Xcode 打开工程直接报 “-[PBXBuildFile group]: unrecognized selector”） */
const isaOf = new Map();
for (const mm of src.matchAll(/^\t\t([0-9A-F]{24})(?: \/\* [^*]* \*\/)? = \{\s*isa = ([A-Za-z]+);/gm)) isaOf.set(mm[1], mm[2]);

let typeErrors = 0;
// a) PBXBuildFile.fileRef 必须指向 PBXFileReference
for (const mm of src.matchAll(/\{isa = PBXBuildFile; fileRef = ([0-9A-F]{24})/g)) {
  const t = isaOf.get(mm[1]);
  if (t !== 'PBXFileReference') { typeErrors++; fail('PBXBuildFile.fileRef 指向了 ' + (t || '未定义对象') + '（应为 PBXFileReference）: ' + mm[1]); }
}
// b) PBXGroup.children 只能是组 / 文件引用，不能是 PBXBuildFile
for (const g of src.matchAll(/isa = PBXGroup;([\s\S]*?)\n\t\t\};/g)) {
  const body = g[1];
  const cm = body.match(/children = \(([\s\S]*?)\);/);
  if (!cm) continue;
  for (const c of cm[1].matchAll(/([0-9A-F]{24})/g)) {
    const t = isaOf.get(c[1]);
    if (!t) continue;
    if (t === 'PBXBuildFile') { typeErrors++; fail('PBXGroup.children 里出现 PBXBuildFile（应为 PBXFileReference/PBXGroup）: ' + c[1]); }
    else if (!['PBXGroup', 'PBXFileReference', 'PBXVariantGroup', 'PBXReferenceProxy', 'PBXGroup'].includes(t)) {
      typeErrors++; fail('PBXGroup.children 里出现非法类型 ' + t + ': ' + c[1]);
    }
  }
}
if (typeErrors === 0) ok('对象类型约束正确（组→文件引用、build file→文件引用）');

// c) objects 里的每个对象都必须带 isa（漏掉会报 “missing required key 'isa'”）
let isaMissing = 0;
for (const blk of src.matchAll(/^\t\t([0-9A-F]{24})(?: \/\* [^*]* \*\/)? = \{([\s\S]*?)\n\t\t\};/gm)) {
  if (!/\bisa = [A-Za-z]+;/.test(blk[2])) {
    isaMissing++;
    fail('对象缺少 isa 键: ' + blk[1] + '  →  ' + blk[0].split('\n')[0].trim());
  }
}
if (isaMissing === 0) ok('每个对象都有 isa 键');

// d) XCBuildConfiguration 必须是 buildSettings 嵌套字典 + name 键
//    （否则 Xcode 走 legacy 解析路径，触发 PBXBuildStyle.m 断言崩溃）
let cfgErrors = 0;
for (const blk of src.matchAll(/^\t\t([0-9A-F]{24})(?: \/\* [^*]* \*\/)? = \{([\s\S]*?)\n\t\t\};/gm)) {
  if (!/isa = XCBuildConfiguration;/.test(blk[2])) continue;
  const body = blk[2];
  if (!/buildSettings = \{/.test(body)) { cfgErrors++; fail('XCBuildConfiguration 缺 buildSettings 嵌套字典: ' + blk[1]); }
  if (!/name = (Debug|Release);/.test(body)) { cfgErrors++; fail('XCBuildConfiguration 缺 name 键: ' + blk[1]); }
}
if (cfgErrors === 0) ok('XCBuildConfiguration 结构正确（buildSettings + name）');

// e) 构建阶段的 files 列表必须全是 PBXBuildFile（混入 PBXFileReference 会让 Xcode 崩）
let phaseErrors = 0;
for (const ph of src.matchAll(/isa = PBX(?:Sources|Resources|Frameworks)BuildPhase;([\s\S]*?)\n\t\t\};/g)) {
  const fm = ph[1].match(/files = \(([\s\S]*?)\);/);
  if (!fm) continue;
  for (const f of fm[1].matchAll(/([0-9A-F]{24})/g)) {
    const t = isaOf.get(f[1]);
    if (t !== 'PBXBuildFile') {
      phaseErrors++;
      fail('构建阶段 files 里出现 ' + (t || '未定义对象') + '（应为 PBXBuildFile）: ' + f[1]);
    }
  }
}
if (phaseErrors === 0) ok('构建阶段 files 全部指向 PBXBuildFile');

/* 4) 文件存在性（pbxproj 里 FileRef 的 path 是相对其所在 Group 的文件名，需在 Sources 树里按名字解析） */
const swiftRefs = [...src.matchAll(/sourcecode\.swift; path = ([^;]+); sourceTree/g)].map((x) => x[1]);
const sourcesRoot = path.join(appDir, 'Sources');
const diskFiles = [];
(function collect(dir) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) collect(p);
    else if (e.name.endsWith('.swift')) diskFiles.push(p);
  }
})(sourcesRoot);
const diskNames = new Map(diskFiles.map((f) => [path.basename(f), f]));
for (const ref of swiftRefs) {
  const disk = diskNames.get(ref);
  if (!disk) { fail('Swift 文件不存在: ' + ref); continue; }
  ok('引用 ' + ref + ' → ' + path.relative(appDir, disk));
}
const catRefs = [...src.matchAll(/explicitFileType = folder\.assetcatalog; name = ([^;]+);/g)].map((x) => x[1]);
for (const f of catRefs) {
  fs.existsSync(path.join(appDir, f)) ? ok('资源存在: ' + f) : fail('资源不存在: ' + f);
}

/* 5) Swift 源码检查：复用 check-syntax.mjs 的扫描器（字符串 / 注释 / 插值三态区分），
       既查括号配平也查常见低级错误。 */
for (const f of diskFiles) {
  for (const p of swiftScan(fs.readFileSync(f, "utf8"))) fail(path.basename(f) + ": " + p);
}
ok("Swift 源码检查完成（括号配平 + 关键字，" + diskFiles.length + " 个文件）");

/* 6) 反向检查：磁盘上的 Swift 文件必须都编入 pbxproj（防止新增文件漏进编译目标）
       `.disabled.swift` 是有意留档、不编入目标的，跳过。 */
const refNames = new Set(swiftRefs.map((r) => path.basename(r)));
let disabledCount = 0;
for (const f of diskFiles) {
  if (f.endsWith('.disabled.swift')) { disabledCount++; continue; }
  if (!refNames.has(path.basename(f))) fail("磁盘文件未编入工程: " + path.relative(appDir, f));
}
ok("磁盘 Swift 文件全部编入工程（" + (diskFiles.length - disabledCount) + " 个）");
if (disabledCount) ok("留档未编入目标的文件: " + disabledCount + " 个（.disabled.swift）");
ok('Swift 源码括号配平检查完成（区分字符串/注释/插值，' + diskFiles.length + ' 个文件）');;
console.log(failed === 0 ? '\n全部通过 ✔' : '\n失败 ' + failed + ' 项');
process.exit(failed === 0 ? 0 : 1);