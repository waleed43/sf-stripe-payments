// Fails if any metadata XML file under force-app is not well-formed.
const fs = require('fs');
const path = require('path');
const { XMLValidator } = require('fast-xml-parser');

const files = [];
(function walk(dir) {
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
        const p = path.join(dir, e.name);
        if (e.isDirectory()) walk(p);
        else if (/\.(xml|page|component)$/.test(e.name)) files.push(p);
    }
})('force-app');

let bad = 0;
for (const f of files) {
    if (!f.endsWith('.xml')) continue;
    const res = XMLValidator.validate(fs.readFileSync(f, 'utf8'));
    if (res !== true) {
        bad++;
        console.error(`✗ ${f}: ${res.err.msg} (line ${res.err.line})`);
    }
}
console.log(`${files.length - bad}/${files.length} metadata files well-formed`);
process.exit(bad ? 1 : 0);
