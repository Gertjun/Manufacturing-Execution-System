// #29: shadow-only impact inventory. Never grants permission to skip CI.
import { readFileSync } from "node:fs";
import { pathToFileURL } from "node:url";
export const manifest = JSON.parse(readFileSync(new URL("./test-groups.json", import.meta.url), "utf8"));

export function validateManifest(m) {
  if (m.version !== 1 || m.status !== "shadow" || m.fallback !== "all" ||
      !m.groups || !Object.keys(m.groups).length || !Array.isArray(m.rules)) {
    throw new Error("Invalid shadow manifest");
  }
  const known = id => Object.hasOwn(m.groups, id);
  for (const [id, g] of Object.entries(m.groups)) {
    if (!Array.isArray(g.commands) || !g.commands.length || !g.commands.every(x => typeof x === "string" && x.length) ||
        !Array.isArray(g.requires) || !g.requires.every(known)) throw new Error("Invalid group: " + id);
  }
  const visiting = new Set(), done = new Set();
  function visit(id) {
    if (visiting.has(id)) throw new Error("Cyclic group dependency: " + id);
    if (done.has(id)) return;
    visiting.add(id);
    m.groups[id].requires.forEach(visit);
    visiting.delete(id);
    done.add(id);
  }
  Object.keys(m.groups).forEach(visit);
  for (const r of m.rules) {
    const validList = xs => Array.isArray(xs) && xs.length > 0 && xs.every(x => typeof x === "string" && x.length > 0);
    if ((!validList(r.exact) && !validList(r.prefix)) ||
        (r.exact !== undefined && !validList(r.exact)) ||
        (r.prefix !== undefined && !validList(r.prefix)) ||
        (r.suffix !== undefined && (typeof r.suffix !== "string" || !r.suffix)) ||
        !validList(r.groups) || !r.groups.every(known)) throw new Error("Invalid rule");
  }
  return m;
}

export function selectImpact(paths, m = manifest) {
  validateManifest(m);
  const all = Object.keys(m.groups).sort();
  const fallback = reason => ({ mode: "shadow", groups: all, fallback: true, reason });
  if (!Array.isArray(paths) || !paths.length) return fallback("No verified changed paths");
  const selected = new Set();
  for (const path of paths) {
    if (typeof path !== "string" || !path || path.startsWith("/") || path.includes("\\") ||
        path.split("/").some(part => !part || part === "." || part === "..") || /[\x00-\x1f\x7f]/.test(path))
      return fallback("Invalid path");
    const matches = m.rules.filter(r => (r.exact?.includes(path) || r.prefix?.some(p => path.startsWith(p))) &&
       (!r.suffix || path.endsWith(r.suffix)));
    if (!matches.length) return fallback("Unclassified path: " + path);
    matches.forEach(r => r.groups.forEach(g => selected.add(g)));
  }
  function include(id) {
    for (const dep of m.groups[id].requires) {
      if (!selected.has(dep)) { selected.add(dep); include(dep); }
    }
  }
  [...selected].forEach(include);
  return { mode: "shadow", groups: [...selected].sort(), fallback: false, reason: "Classified paths; CI unchanged" };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  console.log(JSON.stringify(selectImpact(process.argv.slice(2)), null, 2));
}
