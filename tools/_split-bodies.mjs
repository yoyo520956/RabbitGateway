import fs from 'node:fs';
const R = 'RabbitGateway/Sources/';

// 把某个文件的 [a,b] 行区间抽成计算属性，body 内换成属性调用
function extract(file, ranges, propNames, insertBeforeMarker) {
  const p = R + file;
  let lines = fs.readFileSync(p, 'utf8').split('\n');
  const grab = (a, b) => lines.slice(a - 1, b);
  const dedent = (block) => block.map((l) => (l.startsWith('                ') ? '        ' + l.slice(16) : l));

  const props = [];
  for (let i = 0; i < ranges.length; i++) {
    const [a, b] = ranges[i];
    props.push('    private var ' + propNames[i] + ': some View {');
    props.push(...dedent(grab(a, b)));
    props.push('    }');
    props.push('');
  }

  // 从后往前替换
  for (let i = ranges.length - 1; i >= 0; i--) {
    const [a, b] = ranges[i];
    lines.splice(a - 1, b - a + 1, '                ' + propNames[i]);
  }

  const marker = lines.findIndex((l) => l.includes(insertBeforeMarker));
  if (marker < 0) throw new Error('找不到插入点: ' + file);
  lines.splice(marker, 0, ...props);
  fs.writeFileSync(p, lines.join('\n'));
  console.log('· ' + file + ' 拆出 ' + propNames.join(', '));
}

// TokensView：抽出令牌主列表 Section（173-235）
extract('UI/Tokens/TokensView.swift', [[173, 235]], ['tokenListSection'], '// MARK: 顶部统计卡');

// ModelSquareView：抽出筛选 Section（65-90）与模型列表 Section（92-101）
extract('UI/Models/ModelSquareView.swift', [[92, 101], [65, 90]], ['specsSection', 'filterSection'],
  'private func miniStat(');
