// Validate OHOS loader compatibility. Runtime overlays must remove IE TLS
// at source; never turn an unresolved TLS relocation into an offset of zero.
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

let unsupported = 0;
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
      unsupported++;
      console.error(`unsupported initial-exec TLS at 0x${buf.readBigUInt64LE(ro).toString(16)}`);
    }
  }
}

if (unsupported > 0) {
  throw new Error(`Found ${unsupported} initial-exec TLS relocations; rebuild with the OHOS Go runtime overlay`);
}
console.log('OHOS dynamic TLS check passed: ' + file);
