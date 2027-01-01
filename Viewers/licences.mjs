// Writes LICENCES.txt: the licence of every package that ended up inside dist.
import { readFileSync, readdirSync, writeFileSync } from "node:fs"
const inputs = Object.keys(JSON.parse(readFileSync("node_modules/meta.json", "utf8")).inputs)
const folders = new Set(inputs.map((p) => p.match(/^(.*node_modules\/(?:@[^/]+\/)?[^/]+)\//)?.[1]).filter(Boolean))
const parts = [...folders].sort().map((f) => {
  const p = JSON.parse(readFileSync(`${f}/package.json`, "utf8"))
  const file = readdirSync(f).find((n) => /^(licen[cs]e|copying)/i.test(n))
  const source = (p.repository?.url ?? p.repository ?? p.homepage ?? `https://www.npmjs.com/package/${p.name}`).replace(/^git\+/, "")
  if (!file) console.warn(`${p.name}: no licence file in the package, only "${p.license}"`)
  return `${p.name} ${p.version}\nLicence: ${p.license?.type ?? p.license}\nSource: ${source}\n\n${file ? readFileSync(`${f}/${file}`, "utf8").trim() : "(The package carries no licence text.)"}\n`
})
writeFileSync("LICENCES.txt", "Packages inside the files in dist.\n\n" + parts.join(`\n${"-".repeat(80)}\n\n`))
console.log(parts.length, "packages")
