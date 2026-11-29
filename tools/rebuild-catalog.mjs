#!/usr/bin/env node
/**
 * 参数库重建：从当前（部分损坏的）ModelCatalog.swift 中提取幸存的
 *   - head：文件头 + spec() 助手 + 归一化逻辑
 *   - 厂商数组：anthropic … ollama（原样保留）
 * 再从 tools/catalog-staging/*.frag 重新生成
 *   - openAI（取自 us-eu 片段的 OpenAI 区段）
 *   - china / openSource / usEu
 * 并补回公开 API：all / specs / lookup / autoRate。
 * 去重：主库（官网核实）优先；片段之间全局 first-wins。
 * 运行：node tools/rebuild-catalog.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, '..');
const file = path.join(repoRoot, 'RabbitGateway/Sources/Data/ModelCatalog.swift');
const stagingDir = path.join(here, 'catalog-staging');

const src = fs.readFileSync(file, 'utf8');

// ---------- 提取幸存部分 ----------
const headEnd = src.indexOf('    /// 内置全量库（每厂商一个分区，按需拼接）');
if (headEnd < 0) { console.error('找不到 head 锚点'); process.exit(1); }
let head = src.slice(0, headEnd);

const arraysStart = src.indexOf('    private static let anthropic: [ModelSpec] = [');
if (arraysStart < 0) { console.error('找不到数组锚点'); process.exit(1); }
let arraysSection = src.slice(arraysStart);
// 去掉文件最后的 enum 收尾 "}"
arraysSection = arraysSection.replace(/\n\}\s*$/, '\n');

// ---------- 条目拆分（保留 ModelSpec 前缀） ----------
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
function fragEntries(name) {
  const p = path.join(stagingDir, name);
  if (!fs.existsSync(p)) return [];
  const body = fs.readFileSync(p, 'utf8').trim();
  return splitEntries(body).map((e) => e.startsWith('ModelSpec') ? e : 'ModelSpec' + e);
}
function entryName(e) {
  const m = e.match(/model:\s*"([^"]+)"/);
  return m ? m[1] : null;
}

// 主库模型名（spec(...) 形式）
const mainNames = new Set();
for (const m of arraysSection.matchAll(/\bspec\(\s*"([^"]+)"/g)) mainNames.add(m[1].toLowerCase());

// 全局去重集合
const seen = new Set(mainNames);
function takeNew(entries, label) {
  const kept = [];
  let skipped = 0;
  for (const e of entries) {
    const n = entryName(e);
    if (!n) continue;
    const key = n.toLowerCase();
    if (seen.has(key)) { skipped++; continue; }
    seen.add(key);
    kept.push(e);
  }
  console.log(`${label}: 保留 ${kept.length}，去重 ${skipped}`);
  return kept;
}

const openSource = takeNew(fragEntries('open-source.frag'), 'open-source');
const usEuAll = fragEntries('us-eu.frag');
// OpenAI 区段 = us-eu 中 vendor 为 "OpenAI" 的条目
const openAIEntries = usEuAll.filter((e) => /vendor:\s*"OpenAI"/.test(e));
const openAI = takeNew(openAIEntries, 'openAI');
const usEu = takeNew(usEuAll.filter((e) => !/vendor:\s*"OpenAI"/.test(e)), 'us-eu');
const china = takeNew(fragEntries('china.frag'), 'china');

function arrayBlock(varName, entries, title) {
  return `    // MARK: - ${title}\n    private static let ${varName}: [ModelSpec] = [\n${entries.map((e) => '        ' + e).join(',\n')}\n    ]\n\n`;
}

// ---------- 组装 ----------
const api = `    // ========================================================================
    // MARK: - 公开 API
    // ========================================================================

    /// 内置全量库（官网核实版本优先，后接片段补充条目）
    static let all: [ModelSpec] =
        anthropic + google + deepSeek + zhipu + qwen + doubao + hunyuan
        + moonshot + miniMax + stepFun + lingyi + baichuan + spark + baidu
        + xai + meta + mistral + cohere + siliconFlow + groq + together + novita
        + amazon + ollama
        + openAI + china + openSource + usEu

    /// 按厂商名过滤（spec.vendor）。先精确（忽略大小写）再包含匹配；空字符串返回全量。
    static func specs(vendor: String) -> [ModelSpec] {
        let v = vendor.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty { return all }
        let lower = v.lowercased()
        let exact = all.filter { $0.vendor.lowercased() == lower }
        if !exact.isEmpty { return exact }
        return all.filter { $0.vendor.lowercased().contains(lower) }
    }

    /// 查找模型：规范名精确 → 别名精确 → 包含/前缀模糊（含 vendorHint 同厂商优先）
    static func lookup(model: String, vendorHint: String? = nil) -> ModelSpec? {
        let raw = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let hint = vendorHint ?? ""
        let key = normalizedKey(raw)
        guard !key.isEmpty else { return nil }

        if let indices = canonicalIndex[key], let hit = pick(indices, hint: hint) {
            return hit
        }
        if let indices = aliasIndex[key], let hit = pick(indices, hint: hint) {
            return hit
        }
        // 模糊匹配：短名不做模糊，避免误伤
        guard key.count >= 3 else { return nil }
        var hits: [Int] = []
        for (i, ck) in keyCache.enumerated() {
            guard ck.count >= 3 else { continue }
            if ck.contains(key) || key.contains(ck) { hits.append(i) }
        }
        if hits.isEmpty { return nil }
        if !hint.isEmpty, let hit = hits.first(where: { vendorMatches(all[$0].vendor, hint: hint) }) {
            return all[hit]
        }
        let shortest = hits.min { keyCache[$0].count < keyCache[$1].count }
        return shortest.map { all[$0] }
    }

    /// 建议倍率：one-api 语义下 rate 1 ≈ $2 / 1M tokens。
    /// 免费或未标价模型返回 0.01（占位，不影响实际计费）。
    static func autoRate(_ spec: ModelSpec, completionRatio: Double = 1.33) -> Double {
        if spec.inputPrice <= 0 && spec.outputPrice <= 0 { return 0.01 }
        let value = (spec.inputPrice + spec.outputPrice * completionRatio) / 4
        return max(0.01, value)
    }
}
`;

const out =
  head +
  arrayBlock('openAI', openAI, 'OpenAI（Azure Retail Prices 交叉核验 2026-11）') +
  arrayBlock('china', china, '中国厂商（官方定价页抓取，汇率 7.2）') +
  arrayBlock('openSource', openSource, '开源权重 / 本地模型（OpenRouter、SiliconFlow、Replicate 等公开价）') +
  arrayBlock('usEu', usEu, '美欧厂商（Anthropic 官网核验 + Azure 快照）') +
  arraysSection +
  api;

fs.writeFileSync(file, out);
console.log('ModelCatalog.swift 已重建');

// 复检
const t = fs.readFileSync(file, 'utf8');
const count = (ch) => [...t].filter((c) => c === ch).length;
console.log('配平 {}', count('{'), count('}'), '()', count('('), count(')'), '[]', count('['), count(']'));
console.log('引号', (t.match(/"/g) || []).length % 2 === 0 ? '偶数 ✓' : '奇数 ✗');
const names = [...t.matchAll(/model:\s*"([^"]+)"/g)].map((m) => m[1].toLowerCase());
for (const m of t.matchAll(/\bspec\(\s*"([^"]+)"/g)) names.push(m[1].toLowerCase());
const counts = {};
for (const n of names) counts[n] = (counts[n] || 0) + 1;
const dups = Object.entries(counts).filter(([, c]) => c > 1);
console.log('条目总数', names.length, '· 唯一', Object.keys(counts).length, '· 重复', dups.length);
if (dups.length) console.log('重复:', dups.map(([n]) => n).join(', '));
