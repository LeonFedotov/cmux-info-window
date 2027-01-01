import Papa from "papaparse"
import { TabulatorFull } from "tabulator-tables"
import light from "tabulator-tables/dist/css/tabulator_simple.min.css"
import night from "tabulator-tables/dist/css/tabulator_midnight.min.css"
import { dark, fail, root, style, text } from "./page.js"
style(dark ? night : light)
const { data, errors } = Papa.parse(text(), { skipEmptyLines: true })
if (!data.length) fail(errors[0] ?? "it is empty")
else {
  const [head, ...rows] = data
  new TabulatorFull(root, { height: "100%", layout: "fitDataStretch", movableColumns: true, data: rows.map((r) => Object.fromEntries(r.map((v, i) => [`c${i}`, v]))), columns: head.map((title, i) => ({ title: title || `Column ${i + 1}`, field: `c${i}`, headerFilter: "input", sorter: "alphanum" })) })
}
