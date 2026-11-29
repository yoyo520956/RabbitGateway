/**
 * 兔子网关 RabbitGateway — App 图标生成器
 *
 * 为什么要有这个脚本：
 *   iOS 的 App 图标只需要一张 1024x1024、无透明通道的 PNG（Xcode 13+ 通用单尺寸）。
 *   这里不依赖任何第三方库：内置一个 SVG 子集渲染器（椭圆 / 三次贝塞尔 / 反向绕序挖孔 /
 *   线性渐变 / 3x3 超采样抗锯齿），把下面的 SVG 直接光栅化成 PNG。
 *
 * 运行：node make-icon.mjs
 * 输出：../RabbitGateway/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png
 */
import zlib from 'node:zlib';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const W = 1024;
const H = 1024;
const SS = 3; // 每像素 3x3 超采样

const here = path.dirname(fileURLToPath(import.meta.url));
const outDir = path.resolve(here, '../RabbitGateway/Assets.xcassets/AppIcon.appiconset');

/* ------------------------------------------------------------------ */
/* 几何：椭圆 / 三次贝塞尔                                             */
/* ------------------------------------------------------------------ */

const K = 0.5522847498307936; // 圆形→贝塞尔的魔术系数

function ellipsePoints(cx, cy, rx, ry, rotDeg, reverse = false) {
  const rot = (rotDeg * Math.PI) / 180;
  const cos = Math.cos(rot), sin = Math.sin(rot);
  const p = (x, y) => {
    const dx = x - cx, dy = y - cy;
    return { x: cx + dx * cos - dy * sin, y: cy + dx * sin + dy * cos };
  };
  // 四个锚点（从右侧开始，顺时针）
  const a = [p(cx + rx, cy), p(cx, cy + ry), p(cx - rx, cy), p(cx, cy - ry)];
  const pts = [];
  const seg = (from, to, kx, ky) => {
    const c1 = p(from.x + kx * rx, from.y + ky * ry);
    const c2 = p(to.x - kx * rx, to.y - ky * ry);
    // 三次贝塞尔离散化
    for (let i = 1; i <= 26; i++) {
      const t = i / 26;
      const u = 1 - t;
      pts.push({
        x: u * u * u * from.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * to.x,
        y: u * u * u * from.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * to.y,
      });
    }
  };
  seg(a[0], a[1], K, K);   // right → bottom
  seg(a[1], a[2], -K, K);  // bottom → left
  seg(a[2], a[3], -K, -K); // left → top
  seg(a[3], a[0], K, -K);  // top → right
  return reverse ? pts.reverse() : pts;
}

/** 圆环（外圆顺时针 + 内圆逆时针 = 中间被挖空） */
function ringPoints(cx, cy, rOuter, rInner, startDeg, endDeg) {
  const toXY = (r, deg) => {
    const t = (deg * Math.PI) / 180;
    return { x: cx + r * Math.cos(t), y: cy + r * Math.sin(t) };
  };
  const outer = [];
  const inner = [];
  const N = 128;
  for (let i = 0; i <= N; i++) {
    const t = startDeg + ((endDeg - startDeg) * i) / N;
    outer.push(toXY(rOuter, t));
    inner.push(toXY(rInner, endDeg + ((startDeg - endDeg) * i) / N));
  }
  return [...outer, ...inner];
}

/* ------------------------------------------------------------------ */
/* 调色板                                                             */
/* ------------------------------------------------------------------ */

const C = {
  bgTop: [109, 91, 246],
  bgMid: [59, 130, 246],
  bgBot: [34, 211, 238],
  white: [255, 255, 255],
  glass: [233, 241, 255],
  ink: [30, 27, 75],
  pink: [244, 168, 216],
  mint: [167, 243, 208],
  glow: [255, 255, 255],
};

/* ------------------------------------------------------------------ */
/* 图形定义：由若干形状按顺序合成                                        */
/* ------------------------------------------------------------------ */

const shapes = [];

// 1) 背景：整幅线性渐变（从左上到右下）
shapes.push({
  pointss: [
    [
      { x: 0, y: 0 }, { x: W, y: 0 }, { x: W, y: H }, { x: 0, y: H },
    ],
  ],
  rule: 'nonzero',
  paint: { type: 'linear', from: [0, 0], to: [W, H], stops: [[0, C.bgTop], [0.55, C.bgMid], [1, C.bgBot]] },
  alpha: 1,
});

// 2) 右上柔光（白色低透明度），制造液态玻璃的高光
shapes.push({
  pointss: [ellipsePoints(880, 140, 520, 420, 0)],
  rule: 'nonzero',
  paint: { type: 'linear', from: [400, -200], to: [1100, 500], stops: [[0, [255, 255, 255, 0.55]], [1, [255, 255, 255, 0]]] },
  alpha: 1,
});

// 3) 网关圆环：绕头部一圈，右上方断开，象征“汇聚 / 分发”
shapes.push({
  pointss: [ringPoints(512, 560, 330, 288, -150, 40)],
  rule: 'nonzero',
  paint: C.glass,
  alpha: 0.92,
});

// 4) 兔耳（两只，白色）
shapes.push({ pointss: [ellipsePoints(432, 372, 56, 168, -11)], rule: 'nonzero', paint: C.glass, alpha: 1 });
shapes.push({ pointss: [ellipsePoints(592, 372, 56, 168, 11)], rule: 'nonzero', paint: C.glass, alpha: 1 });

// 5) 兔头
shapes.push({ pointss: [ellipsePoints(512, 594, 150, 132, 0)], rule: 'nonzero', paint: C.glass, alpha: 1 });

// 6) 耳朵内侧（粉色）
shapes.push({ pointss: [ellipsePoints(433, 386, 30, 118, -11)], rule: 'nonzero', paint: C.pink, alpha: 1 });
shapes.push({ pointss: [ellipsePoints(591, 386, 30, 118, 11)], rule: 'nonzero', paint: C.pink, alpha: 1 });

// 7) 眼睛（深色小圆，做成“网关节点”的意象）
shapes.push({ pointss: [ellipsePoints(462, 570, 20, 26, 0)], rule: 'nonzero', paint: C.ink, alpha: 1 });
shapes.push({ pointss: [ellipsePoints(562, 570, 20, 26, 0)], rule: 'nonzero', paint: C.ink, alpha: 1 });

// 8) 鼻子
shapes.push({ pointss: [ellipsePoints(512, 622, 26, 17, 0)], rule: 'nonzero', paint: C.pink, alpha: 1 });

// 9) 圆环上的节点小圆点（连接到网关的多个设备）
const node = (deg, r, rad, color) => {
  const t = (deg * Math.PI) / 180;
  shapes.push({
    pointss: [ellipsePoints(512 + r * Math.cos(t), 560 + r * Math.sin(t), rad, rad, 0)],
    rule: 'nonzero', paint: color, alpha: 1,
  });
};
node(-140, 309, 34, C.mint);
node(-12, 309, 30, C.glow);
node(52, 309, 26, C.pink);

// 10) 底部一道浅色弧线，暗示“数据流”
shapes.push({
  pointss: [ringPoints(512, 620, 470, 452, 22, 158)],
  rule: 'nonzero',
  paint: C.glow, alpha: 0.18,
});

/* ------------------------------------------------------------------ */
/* 光栅化                                                             */
/* ------------------------------------------------------------------ */

function buildEdgeTable(pointss) {
  // 返回 [{yMin,yMax,xAtYMin,dir}]
  const edges = [];
  for (const pts of pointss) {
    for (let i = 0; i < pts.length; i++) {
      const a = pts[i];
      const b = pts[(i + 1) % pts.length];
      if (a.y === b.y) continue; // 水平边不参与扫描线
      const dir = b.y > a.y ? 1 : -1;
      edges.push({
        yMin: Math.min(a.y, b.y),
        yMax: Math.max(a.y, b.y),
        xMin: dir > 0 ? a.x : b.x,
        yMinRef: dir > 0 ? a.y : b.y,
        xMax: dir > 0 ? b.x : a.x,
        yMaxRef: dir > 0 ? b.y : a.y,
        dir,
      });
    }
  }
  return edges;
}

function rasterize(shape, out /* Uint8Array W*H，取值 0..SS*SS */) {
  const edges = buildEdgeTable(shape.pointss);
  if (!edges.length) return;
  const inv = 1 / (W * H);
  for (let py = 0; py < H; py++) {
    for (let sy = 0; sy < SS; sy++) {
      const y = py + (sy + 0.5) / SS;
      // 收集与 y 相交的边
      const xs = [];
      for (const e of edges) {
        if (y < e.yMin || y >= e.yMax) continue;
        const t = (y - e.yMinRef) / (e.yMaxRef - e.yMinRef);
        xs.push({ x: e.xMin + t * (e.xMax - e.xMin), dir: e.dir });
      }
      if (!xs.length) continue;
      xs.sort((a, b) => a.x - b.x);
      // 生成区间
      const spans = [];
      if (shape.rule === 'evenodd') {
        let inside = false, start = 0;
        for (const c of xs) {
          if (!inside) start = c.x;
          inside = !inside;
          if (!inside) spans.push([start, c.x]);
        }
      } else {
        let wind = 0, start = 0;
        for (const c of xs) {
          if (wind === 0) start = c.x;
          wind += c.dir;
          if (wind === 0) spans.push([start, c.x]);
        }
      }
      if (!spans.length) continue;
      let si = 0;
      for (let px = 0; px < W; px++) {
        const x = px + (sy + 0.5) / SS; // 用同一子像素步进即可（3x3 足够）
        let hit = 0;
        for (const [a, b] of spans) {
          if (x >= a && x < b) { hit = 1; break; }
        }
        if (hit) out[py * W + px] += 1;
      }
    }
  }
  void inv;
}

/* 线性渐变求色 */
function lerpColor(a, b, t) {
  return [
    a[0] + (b[0] - a[0]) * t,
    a[1] + (b[1] - a[1]) * t,
    a[2] + (b[2] - a[2]) * t,
  ];
}
function sampleGradient(paint) {
  const [x1, y1] = paint.from, [x2, y2] = paint.to;
  const dx = x2 - x1, dy = y2 - y1;
  const len2 = Math.max(1e-6, dx * dx + dy * dy);
  return (cx, cy) => {
    let t = ((cx - x1) * dx + (cy - y1) * dy) / len2;
    t = Math.max(0, Math.min(1, t));
    const stops = paint.stops;
    for (let i = 0; i < stops.length - 1; i++) {
      const [p0, c0] = stops[i], [p1, c1] = stops[i + 1];
      if (t >= p0 && t <= p1) {
        const u = (p1 - p0) < 1e-6 ? 0 : (t - p0) / (p1 - p0);
        return lerpColor(c0, c1, u);
      }
    }
    return stops[stops.length - 1][1];
  };
}

/* 合成 */
const mask = new Uint8Array(W * H);
const rgb = new Float32Array(W * H * 3);
// 预置深色底，避免透明边出现黑块
rgb.fill(0);

for (const shape of shapes) {
  mask.fill(0);
  rasterize(shape, mask);
  const grad = shape.paint && shape.paint.type === 'linear' ? sampleGradient(shape.paint) : null;
  const solid = shape.paint && shape.paint.type !== 'linear' ? shape.paint : null;
  const alpha = shape.alpha ?? 1;
  for (let i = 0, p = 0; i < W * H; i++, p += 3) {
    const cov = mask[i] / (SS * SS);
    if (cov === 0) continue;
    const px = i % W, py = (i / W) | 0;
    const c = grad ? grad(px, py) : solid;
    const ca = ((c.length > 3 ? c[3] : 1) * alpha * cov);
    for (let k = 0; k < 3; k++) {
      rgb[p + k] = c[k] * ca + rgb[p + k] * (1 - ca);
    }
  }
}

/* ------------------------------------------------------------------ */
/* PNG 编码（无依赖）                                                  */
/* ------------------------------------------------------------------ */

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
function chunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length, 0);
  const tb = Buffer.from(type, 'ascii');
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(Buffer.concat([tb, data])), 0);
  return Buffer.concat([len, tb, data, crc]);
}

const raw = Buffer.alloc(H * (W * 4 + 1));
for (let y = 0; y < H; y++) {
  raw[y * (W * 4 + 1)] = 0; // filter: none
  for (let x = 0; x < W; x++) {
    const p = (y * W + x) * 3;
    const o = y * (W * 4 + 1) + 1 + x * 4;
    raw[o] = Math.max(0, Math.min(255, Math.round(rgb[p])));
    raw[o + 1] = Math.max(0, Math.min(255, Math.round(rgb[p + 1])));
    raw[o + 2] = Math.max(0, Math.min(255, Math.round(rgb[p + 2])));
    raw[o + 3] = 255; // 不透明
  }
}

const ihdr = Buffer.alloc(13);
ihdr.writeUInt32BE(W, 0);
ihdr.writeUInt32BE(H, 4);
ihdr[8] = 8;  // bit depth
ihdr[9] = 6;  // RGBA
const png = Buffer.concat([
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
  chunk('IHDR', ihdr),
  chunk('IDAT', zlib.deflateRawSync(raw, { level: 9 })),
  chunk('IEND', Buffer.alloc(0)),
]);

fs.mkdirSync(outDir, { recursive: true });
const pngPath = path.join(outDir, 'AppIcon-1024.png');
fs.writeFileSync(pngPath, png);
console.log('written', pngPath, png.length, 'bytes');