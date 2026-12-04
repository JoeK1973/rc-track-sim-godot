// Generates data/setup_fields.json (setup sheet sections, field ranges, help
// text, handling advice and the baseline setup) from the web sim's
// components/drive/carSetup.ts, so the Godot setup sheet stays in step with it.
//   node tools/export_setup_fields.mjs [path/to/rc-track-sim]
// Uses the web repo's own TypeScript compiler; changes nothing there.
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import { createRequire } from "node:module";
import { pathToFileURL, fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const web = path.resolve(process.argv[2] ?? path.join(here, "..", "..", "rc-track-sim"));
const ts = createRequire(path.join(web, "package.json"))("typescript");
const source = fs.readFileSync(path.join(web, "components", "drive", "carSetup.ts"), "utf8");
const js = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.ES2020, target: ts.ScriptTarget.ES2020 } }).outputText;
const tmp = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "setup-fields-")), "carSetup.mjs");
fs.writeFileSync(tmp, js);
const m = await import(pathToFileURL(tmp).href);
const out = { sections: m.SETUP_SECTIONS, handlingHelp: m.HANDLING_HELP, defaultSetup: m.DEFAULT_SETUP };
const target = path.join(here, "..", "data", "setup_fields.json");
fs.writeFileSync(target, JSON.stringify(out, null, 2) + "\n");
fs.rmSync(path.dirname(tmp), { recursive: true, force: true });
console.log(`Wrote ${target}: ${out.sections.length} sections, ${out.sections.reduce((n, s) => n + s.fields.length, 0)} fields`);
