'use strict';
// 静态扫描：找出「开 fd 不关」「JSON.parse 不在 try 里」「setInterval 不清理」等可证实的风险点。
// 只用正则 + 行范围启发式，输出候选清单供人工确认（不直接判定为缺陷）。
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
function walk(dir, out) {
  for (const name of fs.readdirSync(dir)) {
    const p = path.join(dir, name);
    const st = fs.statSync(p);
    if (st.isDirectory()) { walk(p, out); }
    else if (name.endsWith('.ets')) { out.push(p); }
  }
  return out;
}

const files = walk(root, []);
const report = [];

function lineOf(text, idx) {
  let n = 1;
  for (let i = 0; i < idx; i++) { if (text.charCodeAt(i) === 10) { n++; } }
  return n;
}

for (const file of files) {
  const src = fs.readFileSync(file, 'utf8');
  const rel = path.relative(root, file).replace(/\\/g, '/');
  const lines = src.split('\n');

  // 1) openSync 之后到函数结束都没有 closeSync
  const opens = [...src.matchAll(/fs\.openSync\(/g)];
  for (const m of opens) {
    const at = lineOf(src, m.index);
    // 取其后 80 行作为「同一个函数」的近似窗口
    const window = lines.slice(at - 1, at - 1 + 80).join('\n');
    if (!/closeSync\(/.test(window)) {
      report.push(`${rel}:${at} openSync 后 80 行内没有 closeSync`);
    }
  }

  // 2) JSON.parse 不在 try 块内（简单启发：向上 3 行内没有 try）
  for (const m of src.matchAll(/JSON\.parse\(/g)) {
    const at = lineOf(src, m.index);
    const before = lines.slice(Math.max(0, at - 6), at).join('\n');
    const line = lines[at - 1] || '';
    if (!/\btry\b/.test(before) && !/catch/.test(before) && !/^\s*(\/\/|\*)/.test(line)) {
      report.push(`${rel}:${at} JSON.parse 不在 try 内: ${line.trim().slice(0, 90)}`);
    }
  }

  // 3) setInterval 句柄是否被 clearInterval 清理（同文件内出现 clearInterval 即可）
  const intervals = [...src.matchAll(/setInterval\(/g)].length;
  const clears = [...src.matchAll(/clearInterval\(/g)].length;
  if (intervals > 0 && clears === 0) {
    report.push(`${rel} setInterval x${intervals} 但没有任何 clearInterval`);
  }

  // 4) 空 catch（完全吞掉异常，且没有注释说明）
  lines.forEach((line, i) => {
    if (/catch\s*\([^)]*\)\s*\{\s*\}/.test(line)) {
      report.push(`${rel}:${i + 1} 空 catch: ${line.trim().slice(0, 90)}`);
    }
  });

  // 5) 写盘后立即读回校验缺失的 rename（仅提示 tmp 残留）
  for (const m of src.matchAll(/renameSync\(/g)) {
    const at = lineOf(src, m.index);
    const window = lines.slice(at - 1, at + 6).join('\n');
    if (!/catch/.test(window)) {
      report.push(`${rel}:${at} renameSync 无 catch: ${lines[at - 1].trim().slice(0, 90)}`);
    }
  }
}

console.log(report.length === 0 ? 'no findings' : report.join('\n'));
console.log('\ntotal: ' + report.length);
