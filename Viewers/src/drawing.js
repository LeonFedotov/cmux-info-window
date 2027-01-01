import { DxfViewer } from "dxf-viewer"
import { Color } from "three"
import { bytes, dark, fail, root } from "./page.js"
const view = new DxfViewer(root, { autoResize: true, antialias: true, preserveDrawingBuffer: true, clearColor: new Color(dark ? 0x14161c : 0xffffff), colorCorrection: true })
view.Load({ url: URL.createObjectURL(new Blob([bytes])), fonts: null, workerFactory: null }).catch(fail)
