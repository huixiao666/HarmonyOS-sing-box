const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'ohos-tls-'));
try {
  const file = path.join(directory, 'fixture.so');
  const elf = Buffer.alloc(64 + 2 * 64 + 24);
  elf.writeUInt32LE(0x464c457f); elf[4] = 2;
  elf.writeBigUInt64LE(64n, 0x28); elf.writeUInt16LE(64, 0x3a); elf.writeUInt16LE(2, 0x3c);
  elf.writeUInt32LE(4, 128 + 4); elf.writeBigUInt64LE(192n, 128 + 0x18); elf.writeBigUInt64LE(24n, 128 + 0x20);
  fs.writeFileSync(file, elf);
  const check = () => spawnSync(process.execPath, [path.join(__dirname, 'patch-tls.js'), file], { encoding: 'utf8' });
  assert.equal(check().status, 0);
  elf.writeBigUInt64LE(1030n, 192 + 8); fs.writeFileSync(file, elf);
  assert.notEqual(check().status, 0);
  assert.deepEqual(fs.readFileSync(file), elf, 'validator must never erase a TLS relocation');
  console.log('PASS: compatible ELF accepted, initial-exec TLS rejected without rewriting the ELF');
} finally { fs.rmSync(directory, { recursive: true, force: true }); }
