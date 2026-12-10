// 把 libentry.so 里 R_AARCH64_TLS_TPREL64 重定位改成 R_AARCH64_NONE。
// 原因：OpenHarmony 的 musl 动态加载器拒绝 dlopen 的模块里出现 initial-exec TLS 重定位，
// 而 Go 运行时会生成一条 TPREL64。若该槽位未被实际使用（Go 的 cgo 回调路径），置空即可。
const fs = require('fs');

const R_AARCH64_TLS_TPREL64 = 1030;

const file = process.argv[2];
const buf = fs.readFileSync(file);

if (buf.readUInt32LE(0) !== 0x464c457f) {
  throw new Error('not an ELF file');
}
const is64 = buf[4] === 2;
if (!is64) throw new Error('only ELF64 supported');

const eShoff = Number(buf.readBigUInt64LE(0x28));
const eShentsize = buf.readUInt16LE(0x3a);
const eShnum = buf.readUInt16LE(0x3c);

let patched = 0;
for (let i = 0; i < eShnum; i++) {
  const off = eShoff + i * eShentsize;
  const shType = buf.readUInt32LE(off + 4);
  const shOffset = Number(buf.readBigUInt64LE(off + 0x18));
  const shSize = Number(buf.readBigUInt64LE(off + 0x20));
  // SHT_RELA = 4
  if (shType !== 4) continue;
  const count = Math.floor(shSize / 24);
  for (let j = 0; j < count; j++) {
    const ro = shOffset + j * 24;
    const rInfo = Number(buf.readBigUInt64LE(ro + 8));
    const type = rInfo % 4294967296;
    if (type === R_AARCH64_TLS_TPREL64) {
      const sym = Math.floor(rInfo / 4294967296);
      buf.writeBigUInt64LE(0n, ro + 8); // type = R_AARCH64_NONE, sym = 0
      patched++;
      console.log(`patched rela at 0x${buf.readBigUInt64LE(ro).toString(16)} (sym=${sym})`);
    }
  }
}

if (patched > 0) {
  fs.writeFileSync(file, buf);
  console.log(`patched ${patched} TLS relocation(s) in ${file}`);
} else {
  console.log('no TLS relocation found, nothing to do');
}
