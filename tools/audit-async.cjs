'use strict';
// 扫描「async 函数被调用但没有 await / catch」的位置 —— 这类调用一旦抛错就是未处理的 Promise 拒绝，
// 在 VPN 扩展进程里会直接崩掉整个隧道。只看被声明为 async 或返回 Promise 的本文件方法。
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
function walk(dir, out) {
  for (const name of fs.readdirSync(dir)) {
    const p = path.join(dir, name);
    if (fs.statSync(p).isDirectory()) { walk(p, out); }
    else if (name.endsWith('.ets')) { out.push(p); }
  }
  return out;
}

const report = [];
for (const file of walk(root, [])) {
  const src = fs.readFileSync(file, 'utf8');
  const rel = path.relative(root, file).replace(/\\/g, '/');
  const lines = src.split('\n');

  const asyncMethods = new Set();
  for (const m of src.matchAll(/\basync\s+(\w+)\s*\(/g)) { asyncMethods.add(m[1]); }
  for (const m of src.matchAll(/\b(\w+)\s*\([^)]*\)\s*:\s*Promise\b/g)) { asyncMethods.add(m[1]); }

  lines.forEach((line, i) => {
    const text = line.trim();
    if (text.startsWith('//') || text.startsWith('*') || text.startsWith('/*')) { return; }
    // 声明行本身跳过
    if (/\basync\s+\w+\s*\(/.test(line)) { return; }
    for (const name of asyncMethods) {
      if (!new RegExp('\\.' + name + '\\s*\\(').test(line) && !new RegExp('(^|[^.\\w])' + name + '\\s*\\(').test(line)) { continue; }
      if (/\bawait\b|\breturn\b|\.then\s*\(|\.catch\s*\(|Promise\.(all|race|resolve|reject|any)/.test(line)) { continue; }
      // 形如 `foo(): Promise<void> {` 的定义行
      if (new RegExp(name + '\\s*\\([^)]*\\)\\s*:\\s*Promise').test(line)) { continue; }
      report.push(`${rel}:${i + 1} 调用 async ${name}() 未 await/catch → ${text.slice(0, 100)}`);
    }
  });
}
const uniq = [...new Set(report)];
console.log(uniq.length === 0 ? 'no findings' : uniq.join('\n'));
console.log('\ntotal: ' + uniq.length);
