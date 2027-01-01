import { BSON, EJSON } from "bson"
import { createJSONEditor } from "vanilla-jsoneditor"
import themeDark from "vanilla-jsoneditor/themes/jse-theme-dark.css"
import { bytes, dark, fail, name, root, style, text } from "./page.js"
function read() {
  if (/\.bson$/i.test(name)) { // a dump is documents one after another, each beginning with its length
    const all = []
    for (let at = 0; at + 4 < bytes.length; ) { const size = new DataView(bytes.buffer, at, 4).getInt32(0, true); if (size < 5 || at + size > bytes.length) break; all.push(EJSON.serialize(BSON.deserialize(bytes.subarray(at, at + size)))); at += size }
    return all.length === 1 ? all[0] : all
  }
  return /\.(jsonl|ndjson)$/i.test(name) ? text().split("\n").filter((l) => l.trim()).map((l) => JSON.parse(l)) : JSON.parse(text())
}
try { if (dark) { style(themeDark); root.classList.add("jse-theme-dark") } createJSONEditor({ target: root, props: { content: { json: read() }, readOnly: true, mode: "tree" } }) } catch (error) { fail(error) }
