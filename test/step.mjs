// Prints the script of one step from deploy.yml, so that the tests run what GitHub runs.
//   node test/step.mjs JOB 'NAME OF THE STEP'
import { readFileSync } from 'node:fs';

const [job, name] = process.argv.slice(2);
const workflow = readFileSync(new URL('../.github/workflows/deploy.yml', import.meta.url), 'utf8');
const lines = workflow.split('\n');
const start = lines.indexOf(`  ${job}:`);
const step = lines.indexOf(`      - name: ${name}`, start);
const run = lines.indexOf('        run: |', step);
const next = lines.findIndex((line, index) => index > run && /^ {0,8}\S/.test(line));
if (start < 0 || step < 0 || run < 0) throw new Error(`deploy.yml has no step "${name}" in ${job}`);
console.log(lines.slice(run + 1, next < 0 ? undefined : next).map((line) => line.slice(10)).join('\n'));
