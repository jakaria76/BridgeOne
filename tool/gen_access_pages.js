// Writes lib/access/access_pages.dart: the pages of the ERP's permission registry
// (frontend/src/lib/permissions/registry.ts). Run again when the ERP gets new pages:
//   node tool/gen_access_pages.js <ERP frontend folder>
const fs = require('fs');
const os = require('os');
const path = require('path');

const erp = path.resolve(process.argv[2] || '../Bridge_One_Erp/Bridge-one-erp/frontend');
const esbuild = require(path.join(erp, 'node_modules/esbuild'));
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'access-'));
const out = path.join(dir, 'registry.cjs');
esbuild.buildSync({ entryPoints: [path.join(erp, 'src/lib/permissions/registry.ts')], bundle: true, platform: 'node', format: 'cjs', outfile: out, alias: { '@': path.join(erp, 'src') }, jsx: 'automatic', nodePaths: [path.join(erp, 'node_modules')], logLevel: 'error' });
const { permissionModules } = require(out);
fs.rmSync(dir, { recursive: true });

const q = (s) => (s == null ? 'null' : `'${String(s).replace(/\\/g, '\\\\').replace(/'/g, "\\'").replace(/\$/g, '\\$')}'`);
const lines = [
  "// Generated from the ERP's permission registry by tool/gen_access_pages.js; do not edit.",
  '',
  '/// A page whose use can be given or taken: [key] as the ERP stores it ("/sales/orders"),',
  '/// [card] the menu card it sits in.',
  'typedef AccessPage = ({String key, String label, String? card});',
  '',
  '/// A module of the ERP with its pages, in menu order.',
  'typedef AccessModule = ({String id, String label, List<AccessPage> pages});',
  '',
  'const accessModules = <AccessModule>[',
];
let n = 0;
for (const m of permissionModules()) {
  lines.push(`  (id: ${q(m.id)}, label: ${q(m.label)}, pages: [`);
  for (const f of m.features) {
    n++;
    lines.push(`    (key: ${q(f.key)}, label: ${q(f.label)}, card: ${q(f.submodule)}),`);
  }
  lines.push('  ]),');
}
lines.push('];', '');
fs.mkdirSync('lib/access', { recursive: true });
fs.writeFileSync('lib/access/access_pages.dart', lines.join('\n'));
console.log(`${permissionModules().length} modules, ${n} pages`);
