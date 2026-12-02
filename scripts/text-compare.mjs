// Localization audit: verifies that non-ASCII string literals from old source file(s) are preserved verbatim in the translation file (ARB/JSON, flat key-value).
// Usage: git show <base>:<file> >> old.txt (for each changed file), then: node text-compare.mjs old.txt lib/l10n/app_local.arb
import fs from 'node:fs';

const [oldFile, arbFile] = process.argv.slice(2);
const old = fs.readFileSync(oldFile, 'utf8');
const arb = JSON.parse(fs.readFileSync(arbFile, 'utf8'));
const vals = Object.entries(arb).filter(([k]) => !k.startsWith('@')).map(([, v]) => String(v));
const lits = [...old.matchAll(/'((?:[^'\\\n]|\\.)*)'|"((?:[^"\\\n]|\\.)*)"/g)].map((m) => m[1] ?? m[2])
  .filter((s) => /[\u00e7\u011f\u0131\u015f\u00f6\u00fc\u00c7\u011e\u0130\u015e\u00d6\u00dc]/.test(s) && !s.includes('$'));
const uniq = [...new Set(lits)];
const norm = (s) => s.replace(/\\'/g, "'").replace(/\\n/g, '\n').trim();
const miss = uniq.filter((s) => !vals.some((v) => v === norm(s)));
// Parts of multi-line concatenated literals: accept if contained in some ARB value.
const partial = miss.filter((s) => vals.some((v) => v.includes(norm(s))));
const real = miss.filter((s) => !partial.includes(s));
console.log(`old literals: ${uniq.length}, missing exact: ${miss.length} (partial match: ${partial.length}, missing completely: ${real.length})`);
for (const m of real.slice(0, 30)) console.log('  - ' + m.slice(0, 90));
