// What every viewer page shares: the file's bytes, which the app writes into the page, and the theme.
export const name = document.title
export const bytes = Uint8Array.from(atob(document.getElementById("file").textContent.trim()), (c) => c.charCodeAt(0))
export const text = () => new TextDecoder().decode(bytes)
export const dark = matchMedia("(prefers-color-scheme: dark)").matches
export const root = document.getElementById("view")
export const style = (css) => document.head.append(Object.assign(document.createElement("style"), { textContent: css }))
export const fail = (error) => { root.textContent = `This file could not be shown: ${error.message ?? error}` }
