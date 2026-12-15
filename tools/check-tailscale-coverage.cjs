#!/usr/bin/env node
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
// Floors retain current risk-focused protection, not an arbitrary global 100%.
const minimums = { 'network_model.go':95, 'network_monitor.go':85, 'tailscale.go':75,
 'tailscale_jobs.go':83, 'tailscale_paths.go':90, 'tailscale_remote.go':75 };
function checkGo(directory) {
 const stats = new Map();
 for (const line of fs.readFileSync(path.join(directory,'coverage.out'),'utf8').trim().split('\n').slice(1)) {
  const [location, statements, count] = line.split(/\s+/);
  const file = path.basename(location.split(':')[0]);
  const stat = stats.get(file) || { hit:0, total:0 };
  stat.total += Number(statements); if (Number(count)>0) stat.hit += Number(statements);
  stats.set(file,stat);
 }
 for (const [file, minimum] of Object.entries(minimums)) {
  const stat = stats.get(file);
  assert(stat && stat.total>0, 'Missing coverage: '+file);
  const percent = 100*stat.hit/stat.total;
  assert(percent>=minimum, `${file}: ${percent.toFixed(2)}% < ${minimum}%`);
  console.log(`PASS coverage: ${file} ${percent.toFixed(2)}% (minimum ${minimum}%)`);
 }
 const functions = fs.readFileSync(path.join(directory,'functions.txt'),'utf8');
 for (const [file, name, minimum] of [['tailscale.go','serve',100], ['tailscale_jobs.go','uploadChunk',100], ['tailscale_jobs.go','handleJob',95]]) {
  const entry = functions.split('\n').find(line=>line.includes('/'+file+':') && line.trim().split(/\s+/)[1]===name);
  assert(entry, 'Missing function coverage: '+name);
  assert(parseFloat(entry.trim().split(/\s+/)[2])>=minimum, 'Coverage regression: '+name);
 }
}
function checkArkTS(file) {
 const records = fs.readFileSync(file,'utf8').split('end_of_record');
 for (const name of ['ConfigFiles','TailscaleNotificationPreferences','TailscaleTerminal']) {
  const record = records.find(record=>record.includes('/'+name+'.generated.cjs\n'));
  assert(record, 'Missing module coverage: '+name);
  for (const [found,hit] of [['LF','LH'],['BRF','BRH'],['FNF','FNH']]) {
   const number = key=>Number(new RegExp('^'+key+':(\\d+)$','m').exec(record)?.[1]);
   assert(number(found)>0 && number(found)===number(hit), `${name}: incomplete ${found}/${hit}`);
  }
 }
 console.log('PASS coverage: 3 complete ArkTS pure modules, 100% lines/branches/functions');
}
if (require.main===module) {
 const [kind, file] = process.argv.slice(2);
 if (kind==='--go') checkGo(file);
 else if (kind==='--arkts') checkArkTS(file);
 else throw Error('Usage: check-tailscale-coverage.cjs --go DIR | --arkts LCOV');
}
module.exports = { checkGo, checkArkTS };
