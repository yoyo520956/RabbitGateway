#!/usr/bin/env node
/**
 * 兔子网关 RabbitGateway — Xcode 工程生成器
 *
 * 为什么：手机上没有 Xcode，project.pbxproj 手写容易漏对象 / ID 撞车。
 * 这里扫描 RabbitGateway/Sources 目录树，确定性生成完整的 project.pbxproj：
 *   - 每个 Swift 文件：PBXFileReference + PBXBuildFile（进 Sources 阶段）
 *   - Assets.xcassets：进 Resources 阶段；Info.plist 只引用不进阶段
 *   - 目录自动变成 PBXGroup，与磁盘结构一致
 * 增删 Swift 文件后重跑一次：node tools/make-pbxproj.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, '..');
const appDir = path.join(repoRoot, 'RabbitGateway');
const outPath = path.join(repoRoot, 'RabbitGateway.xcodeproj', 'project.pbxproj');

/* ---------------- 稳定 ID ---------------- */
const idMap = new Map();
function objID(key) {
  if (!idMap.has(key)) {
    idMap.set(key, crypto.createHash('md5').update('rabbitgateway:' + key).digest('hex').slice(0, 24).toUpperCase());
  }
  return idMap.get(key);
}

/* ---------------- 扫描 ---------------- */
function walk(dir, base, out = []) {
  if (!fs.existsSync(dir)) return out;
  for (const e of fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) {
      if (e.name === 'xcuserdata') continue;
      walk(p, base, out);
    } else {
      out.push(path.relative(base, p).split(path.sep).join('/'));
    }
  }
  return out;
}
const sourcesRoot = path.join(appDir, 'Sources');
// `.disabled.swift` 结尾的文件不进编译目标（代码留档，等将来放进 Widget Extension 再启用）
const swiftFiles = walk(sourcesRoot, sourcesRoot).filter((f) => f.endsWith('.swift') && !f.endsWith('.disabled.swift'));
const disabledFiles = walk(sourcesRoot, sourcesRoot).filter((f) => f.endsWith('.disabled.swift'));
if (swiftFiles.length === 0) {
  console.error('没有找到任何 Swift 文件，检查目录：' + sourcesRoot);
  process.exit(1);
}

const resourcePaths = [];
if (fs.existsSync(path.join(appDir, 'Assets.xcassets'))) resourcePaths.push('Assets.xcassets');
const plainPaths = [];
if (fs.existsSync(path.join(appDir, 'Info.plist'))) plainPaths.push('Info.plist');

/* ---------------- 目录树 ---------------- */
function buildTree(files) {
  const root = { dirs: new Map(), files: [] };
  for (const f of files) {
    const parts = f.split('/');
    let node = root;
    for (let i = 0; i < parts.length - 1; i++) {
      const seg = parts[i];
      if (!node.dirs.has(seg)) node.dirs.set(seg, { dirs: new Map(), files: [] });
      node = node.dirs.get(seg);
    }
    node.files.push(parts[parts.length - 1]);
  }
  return root;
}
const tree = buildTree(swiftFiles);

/* ---------------- 对象收集 ---------------- */
const buildFileLines = [];
const fileRefLines = [];
const groupLines = [];

function fileRef(pathRel, kind) {
  // kind: swift | catalog | plist | product
  const id = objID('file:' + kind + ':' + pathRel);
  const name = pathRel.split('/').pop();
  if (kind === 'swift') {
    fileRefLines.push(
      `\t\t${id} /* ${name} */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = ${name}; sourceTree = "<group>"; };`
    );
  } else if (kind === 'catalog') {
    fileRefLines.push(
      `\t\t${id} /* ${name} */ = {isa = PBXFileReference; explicitFileType = folder.assetcatalog; name = ${name}; path = ${name}; sourceTree = "<group>"; };`
    );
  } else if (kind === 'plist') {
    fileRefLines.push(
      `\t\t${id} /* ${name} */ = {isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = ${name}; sourceTree = "<group>"; };`
    );
  }
  return id;
}

function emitGroup(name, groupPath, node) {
  const id = objID('group:' + (groupPath || name));
  const children = [];
  for (const [dirName, child] of [...node.dirs.entries()].sort((a, b) => a[0].localeCompare(b[0]))) {
    // 子组路径相对于 Sources 根（顶层 "Sources" 组本身不加前缀）
    const childPath = groupPath === 'Sources' ? dirName : (groupPath ? groupPath + '/' + dirName : dirName);
    children.push(emitGroup(dirName, childPath, child));
  }
  for (const f of [...node.files].sort()) {
    const rel = groupPath ? groupPath + '/' + f : f;
    const refID = fileRef(rel, 'swift');
    const phaseID = objID('build:' + rel);
    buildFileLines.push(`\t\t${phaseID} /* ${f} in Sources */ = {isa = PBXBuildFile; fileRef = ${refID} /* ${f} */; };`);
    // 注意：组的 children 必须引用 PBXFileReference（refID），不能引用 PBXBuildFile（phaseID），
    // 否则 Xcode 打开工程会报 “-[PBXBuildFile group]: unrecognized selector”。
    children.push(`${refID} /* ${f} */`);
  }
  const pathLine = groupPath ? `\t\t\t path = ${name};\n` : '';
  const nameLine = name ? `\t\t\t name = ${name};\n` : '';
  groupLines.push(
    `\t\t${id} /* ${name} */ = {\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n` +
      children.map((c) => `\t\t\t\t${c},`).join('\n') +
      `\n\t\t\t);\n${nameLine}${pathLine}\t\t\tsourceTree = "<group>";\n\t\t};`
  );
  return id;
}

/* ---------------- 顶层对象 ID ---------------- */
const sourcesPhaseID = objID('phase:sources');
const frameworksPhaseID = objID('phase:frameworks');
const resourcesPhaseID = objID('phase:resources');
const projectID = objID('project');
const targetID = objID('target');
const mainGroupID = objID('group:main');
const sourcesGroupID = emitGroup('Sources', 'Sources', tree);
const appGroupID = objID('group:app');
const frameworksGroupID = objID('group:frameworks');
const productsGroupID = objID('group:products');
const appFileRefID = objID('file:product:app');
const projCfgListID = objID('cfglist:project');
const targetCfgListID = objID('cfglist:target');
const projDebugID = objID('cfg:project:debug');
const projReleaseID = objID('cfg:project:release');
const targetDebugID = objID('cfg:target:debug');
const targetReleaseID = objID('cfg:target:release');

/* ---------------- 格式化 ---------------- */
function fmt(v) {
  if (typeof v === 'boolean') return v ? 'YES' : 'NO';
  if (typeof v === 'number') return String(v);
  if (Array.isArray(v)) return '(' + v.map((x) => fmt(x)).join(', ') + ')';
  return '"' + String(v).replace(/"/g, '\\"') + '"';
}
/* Xcode 的 XCBuildConfiguration 必须是这个形状：
     某ID = {
         isa = XCBuildConfiguration;
         buildSettings = {
             KEY = value;
         };
         name = Debug;
     };
   设置项必须嵌在 buildSettings 里、且必须有 name，
   否则 Xcode 打开工程会走进 legacy 解析路径并触发
   “ASSERTION FAILURE ... PBXBuildStyle.m” 断言崩溃。 */
function settingsBlock(id, name, obj) {
  const keys = Object.keys(obj).sort();
  const entries = keys.map((k) => `\t\t\t\t${k} = ${fmt(obj[k])};`).join('\n');
  return (
    `\t\t${id} /* ${name} */ = {\n` +
    `\t\t\tisa = XCBuildConfiguration;\n` +
    `\t\t\tbuildSettings = {\n${entries}\n\t\t\t};\n` +
    `\t\t\tname = ${name};\n` +
    `\t\t};`
  );
}

const projectSettingsCommon = {
  ALWAYS_SEARCH_USER_PATHS: false,
  CLANG_ANALYZER_NONNULL: true,
  CLANG_ENABLE_MODULES: true,
  CLANG_ENABLE_OBJC_ARC: true,
  COPY_PHASE_STRIP: false,
  ENABLE_STRICT_OBJC_MSGSEND: true,
  GCC_C_LANGUAGE_STANDARD: 'gnu11',
  IPHONEOS_DEPLOYMENT_TARGET: '17.0',
  SDKROOT: 'iphoneos',
  SWIFT_VERSION: '5.0',
  TARGETED_DEVICE_FAMILY: '1,2',
};
const projectDebug = { ...projectSettingsCommon, DEBUG_INFORMATION_FORMAT: 'dwarf', ENABLE_TESTABILITY: true, GCC_DYNAMIC_DUMP: true, GCC_NO_COMMON_BLOCKS_INLINE_FUNCTIONS: true, GCC_OPTIMIZATION_LEVEL: 0, GCC_PREPROCESSOR_DEFINITIONS: ['$(inherited)', 'DEBUG=1'], ONLY_ACTIVE_ARCH: true, SWIFT_ACTIVE_COMPILATION_CONDITIONS: 'DEBUG $(inherited)', SWIFT_OPTIMIZATION_LEVEL: '-Onone' };
const projectRelease = { ...projectSettingsCommon, DEBUG_INFORMATION_FORMAT: 'dwarf-with-dsym', ENABLE_NS_ASSERTIONS: false, GCC_NO_COMMON_BLOCKS_INLINE_FUNCTIONS: true, GCC_OPTIMIZATION_LEVEL: 's', SWIFT_OPTIMIZATION_LEVEL: '-O', VALIDATE_PRODUCT: true };

const targetSettingsCommon = {
  ASSETCATALOG_COMPILER_APPICON_NAME: 'AppIcon',
  ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME: 'AccentColor',
  CLANG_ENABLE_MODULES: true,
  CODE_SIGN_STYLE: 'Automatic',
  CURRENT_PROJECT_VERSION: 1,
  ENABLE_USER_SCRIPT_SANDBOXING: true,
  INFOPLIST_FILE: 'RabbitGateway/Info.plist',
  IPHONEOS_DEPLOYMENT_TARGET: '17.0',
  LD_RUNPATH_SEARCH_PATHS: ['$(inherited)', '@executable_path/Frameworks'],
  MARKETING_VERSION: '1.0',
  PRODUCT_BUNDLE_IDENTIFIER: 'com.rabbitgateway.app',
  PRODUCT_NAME: 'RabbitGateway',
  SWIFT_VERSION: '5.0',
  TARGETED_DEVICE_FAMILY: '1,2',
};
const targetDebug = { ...targetSettingsCommon, PRODUCT_BUNDLE_IDENTIFIER: 'com.rabbitgateway.app', SWIFT_ACTIVE_COMPILATION_CONDITIONS: 'DEBUG $(inherited)' };
const targetRelease = { ...targetSettingsCommon };

/* ---------------- 资源引用 ---------------- */
const resourceChildren = [];
const resourcePhaseFiles = [];
const resourceBuildFileLines = [];
for (const rel of resourcePaths) {
  const refID = fileRef(rel, 'catalog');
  const bfID = objID('build:resource:' + rel);
  resourceBuildFileLines.push(`\t\t${bfID} /* ${rel} in Resources */ = {isa = PBXBuildFile; fileRef = ${refID} /* ${rel} */; };`);
  // 组的 children 引用 PBXFileReference；构建阶段的 files 引用 PBXBuildFile，两者不能混用
  resourceChildren.push(`${refID} /* ${rel} */`);
  resourcePhaseFiles.push(`${bfID} /* ${rel} in Resources */`);
}
const plainChildren = resourcePaths.length || plainPaths.length ? [] : [];
for (const rel of plainPaths) {
  plainChildren.push(`${fileRef(rel, 'plist')} /* ${rel} */`);
}

/* ---------------- 组装 ---------------- */
const lines = [];
lines.push('// !$*UTF8*$!');
lines.push('{');
lines.push('\tarchiveVersion = 1;');
lines.push('\tclasses = {');
lines.push('\t};');
lines.push('\tobjectVersion = 54;');
lines.push('\tobjects = {');
lines.push('');

/* Begin PBXBuildFile section */
lines.push('/* Begin PBXBuildFile section */');
lines.push(...buildFileLines, ...resourceBuildFileLines);
lines.push('/* End PBXBuildFile section */');
lines.push('');

/* Begin PBXFileReference section */
lines.push('/* Begin PBXFileReference section */');
lines.push(...fileRefLines);
lines.push(`\t\t${appFileRefID} /* RabbitGateway.app */ = {isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = RabbitGateway.app; sourceTree = BUILT_PRODUCTS_DIR; };`);
lines.push('/* End PBXFileReference section */');
lines.push('');

/* Begin PBXFrameworksBuildPhase section */
lines.push('/* Begin PBXFrameworksBuildPhase section */');
lines.push(`\t\t${frameworksPhaseID} /* Frameworks */ = {\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};`);
lines.push('/* End PBXFrameworksBuildPhase section */');
lines.push('');

/* Begin PBXGroup section */
lines.push('/* Begin PBXGroup section */');
lines.push(...groupLines);
lines.push(`\t\t${appGroupID} /* RabbitGateway */ = {\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t\t${sourcesGroupID} /* Sources */,\n${resourceChildren.concat(plainChildren).map((c) => `\t\t\t\t${c},`).join('\n')}\n\t\t\t);\n\t\t\tpath = RabbitGateway;\n\t\t\tsourceTree = "<group>";\n\t\t};`);
lines.push(`\t\t${frameworksGroupID} /* Frameworks */ = {\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t);\n\t\t\tname = Frameworks;\n\t\t\tsourceTree = "<group>";\n\t\t};`);
lines.push(`\t\t${productsGroupID} /* Products */ = {\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t\t${appFileRefID} /* RabbitGateway.app */,\n\t\t\t);\n\t\t\tname = Products;\n\t\t\tsourceTree = "<group>";\n\t\t};`);
lines.push(`\t\t${mainGroupID} = {\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t\t${appGroupID} /* RabbitGateway */,\n\t\t\t\t${frameworksGroupID} /* Frameworks */,\n\t\t\t\t${productsGroupID} /* Products */,\n\t\t\t);\n\t\t\tsourceTree = "<group>";\n\t\t};`);
lines.push('/* End PBXGroup section */');
lines.push('');

/* Begin PBXNativeTarget section */
lines.push('/* Begin PBXNativeTarget section */');
lines.push(`\t\t${targetID} /* RabbitGateway */ = {\n\t\t\tisa = PBXNativeTarget;\n\t\t\tbuildConfigurationList = ${targetCfgListID} /* Build configuration list for PBXNativeTarget "RabbitGateway" */;\n\t\t\tbuildPhases = (\n\t\t\t\t${sourcesPhaseID} /* Sources */,\n\t\t\t\t${frameworksPhaseID} /* Frameworks */,\n\t\t\t\t${resourcesPhaseID} /* Resources */,\n\t\t\t);\n\t\t\tbuildRules = (\n\t\t\t);\n\t\t\tdependencies = (\n\t\t\t);\n\t\t\tname = RabbitGateway;\n\t\t\tproductName = RabbitGateway;\n\t\t\tproductReference = ${appFileRefID} /* RabbitGateway.app */;\n\t\t\tproductType = "com.apple.product-type.application";\n\t\t};`);
lines.push('/* End PBXNativeTarget section */');
lines.push('');

/* Begin PBXProject section */
lines.push('/* Begin PBXProject section */');
lines.push(`\t\t${projectID} /* Project object */ = {\n\t\t\tisa = PBXProject;\n\t\t\tattributes = {\n\t\t\t\tBuildIndependentTargetsInParallel = 1;\n\t\t\t\tLastSwiftUpdateCheck = 1500;\n\t\t\t\tLastUpgradeCheck = 1540;\n\t\t\t\tTargetAttributes = {\n\t\t\t\t\t${targetID} = {\n\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;\n\t\t\t\t\t};\n\t\t\t\t};\n\t\t\t};\n\t\t\tbuildConfigurationList = ${projCfgListID} /* Build configuration list for PBXProject "RabbitGateway" */;\n\t\t\tcompatibilityVersion = "Xcode 14.0";\n\t\t\tdevelopmentRegion = en;\n\t\t\thasScannedForEncodings = 0;\n\t\t\tknownRegions = (\n\t\t\t\ten,\n\t\t\t\tBase,\n\t\t\t\t"zh-Hans",\n\t\t\t);\n\t\t\tmainGroup = ${mainGroupID};\n\t\t\tproductRefGroup = ${productsGroupID} /* Products */;\n\t\t\tprojectDirPath = "";\n\t\t\tprojectRoot = "";\n\t\t\ttargets = (\n\t\t\t\t${targetID} /* RabbitGateway */,\n\t\t\t);\n\t\t};`);
lines.push('/* End PBXProject section */');
lines.push('');

/* Begin PBXResourcesBuildPhase section */
lines.push('/* Begin PBXResourcesBuildPhase section */');
lines.push(`\t\t${resourcesPhaseID} /* Resources */ = {\n\t\t\tisa = PBXResourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n${resourcePhaseFiles.map((c) => `\t\t\t\t${c},`).join('\n')}\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};`);
lines.push('/* End PBXResourcesBuildPhase section */');
lines.push('');

/* Begin PBXSourcesBuildPhase section */
lines.push('/* Begin PBXSourcesBuildPhase section */');
const sourcesChildren = swiftFiles.map((f) => `\t\t\t\t${objID('build:' + f)} /* ${f.split('/').pop()} in Sources */,`);
lines.push(`\t\t${sourcesPhaseID} /* Sources */ = {\n\t\t\tisa = PBXSourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n${sourcesChildren.join('\n')}\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};`);
lines.push('/* End PBXSourcesBuildPhase section */');
lines.push('');

/* Begin XCBuildConfiguration section */
lines.push('/* Begin XCBuildConfiguration section */');
lines.push(settingsBlock(projDebugID, 'Debug', projectDebug));
lines.push(settingsBlock(projReleaseID, 'Release', projectRelease));
lines.push(settingsBlock(targetDebugID, 'Debug', targetDebug));
lines.push(settingsBlock(targetReleaseID, 'Release', targetRelease));
lines.push('/* End XCBuildConfiguration section */');
lines.push('');

/* Begin XCConfigurationList section */
lines.push('/* Begin XCConfigurationList section */');
lines.push(`\t\t${projCfgListID} /* Build configuration list for PBXProject "RabbitGateway" */ = {\n\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n\t\t\t\t${projDebugID} /* Debug */,\n\t\t\t\t${projReleaseID} /* Release */,\n\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t};`);
lines.push(`\t\t${targetCfgListID} /* Build configuration list for PBXNativeTarget "RabbitGateway" */ = {\n\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n\t\t\t\t${targetDebugID} /* Debug */,\n\t\t\t\t${targetReleaseID} /* Release */,\n\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t};`);
lines.push('/* End XCConfigurationList section */');
lines.push('');

lines.push('\t};');
lines.push(`\trootObject = ${projectID} /* Project object */;`);
lines.push('}');
lines.push('');

fs.mkdirSync(path.dirname(outPath), { recursive: true });
fs.writeFileSync(outPath, lines.join('\n'));

console.log('written', path.relative(repoRoot, outPath));
console.log('Swift 文件:', swiftFiles.length, swiftFiles.map((f) => '\n  - ' + f).join(''));
if (disabledFiles.length) {
  console.log('未编入目标（.disabled.swift）:', disabledFiles.length, disabledFiles.map((f) => '\n  - ' + f).join(''));
}
console.log('资源:', resourcePaths.length, '· 其它引用:', plainPaths.length);