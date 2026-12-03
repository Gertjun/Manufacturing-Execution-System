// #29: shadow-only impact inventory. Never grants permission to skip CI.
import { readFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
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


export function verifiedGitImpact(base, head, git = (...args) => execFileSync("git", args, {encoding:"utf8", maxBuffer:16*1024*1024})) {
  const unknown = reason => ({...selectImpact([]), reason, base, head, paths:[], verified:false, reuseAuthorized:false});
  if (!/^[a-f0-9]{40}$/.test(base??"") || !/^[a-f0-9]{40}$/.test(head??"")) return unknown("Invalid commit identity");
  try {
    if (git("rev-parse","HEAD").trim() !== head) return unknown("Checkout does not match head");
    if (git("merge-base",base,head).trim() !== base) return unknown("Base is not an ancestor");
    if (git("status","--porcelain","--untracked-files=no").trim()) return unknown("Tracked checkout changed");
    const tree = git("rev-parse",head+"^{tree}").trim();
    if (!/^[a-f0-9]{40}$/.test(tree)) return unknown("Invalid tree");
    const raw = git("diff","--name-only","--no-renames","-z",base,head);
    if (raw && !raw.endsWith("\0")) return unknown("Incomplete changed path list");
    const paths = raw.split("\0").filter(Boolean);
    return {...selectImpact(paths),base,head,tree,paths,verified:true,reuseAuthorized:false};
  } catch {
    return unknown("Git diff or identity could not be verified");
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const args=process.argv.slice(2);
  console.log(JSON.stringify(args[0]==="--git-diff" ? verifiedGitImpact(args[1],args[2]) : selectImpact(args), null, 2));
}
