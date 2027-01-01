import * as THREE from "three"
import { OrbitControls } from "three/addons/controls/OrbitControls.js"
import { ThreeMFLoader } from "three/addons/loaders/3MFLoader.js"
import { STLLoader } from "three/addons/loaders/STLLoader.js"
import { bytes, dark, fail, name, root } from "./page.js"
try {
  const plain = new THREE.MeshStandardMaterial({ color: 0x5b9dee, roughness: 0.55, metalness: 0.05 })
  const model = /\.3mf$/i.test(name) ? new ThreeMFLoader().parse(bytes.buffer) : new THREE.Mesh(new STLLoader().parse(bytes.buffer), plain)
  const scene = new THREE.Scene(), view = new THREE.WebGLRenderer({ antialias: true, preserveDrawingBuffer: true })
  scene.background = new THREE.Color(dark ? 0x14161c : 0xf3f5f9); model.rotation.x = -Math.PI / 2; model.updateMatrixWorld(true)
  const box = new THREE.Box3().setFromObject(model), size = box.getSize(new THREE.Vector3()), far = Math.max(size.x, size.y, size.z) || 1
  model.position.sub(box.getCenter(new THREE.Vector3())); model.position.y += size.y / 2
  scene.add(model, new THREE.HemisphereLight(0xffffff, 0x8090a8, 2), new THREE.GridHelper(far * 2.4, 24, 0x7f8796, dark ? 0x2a2f3a : 0xd5dae3))
  const sun = new THREE.DirectionalLight(0xffffff, 2.4); sun.position.set(far, far * 2, far * 1.4); scene.add(sun)
  const camera = new THREE.PerspectiveCamera(40, 1, far / 500, far * 50); camera.position.set(far * 1.3, far * 1.2, far * 1.7)
  const turn = new OrbitControls(camera, view.domElement); turn.target.set(0, size.y / 2, 0); turn.update()
  const draw = () => view.render(scene, camera), fit = () => { view.setPixelRatio(devicePixelRatio); view.setSize(root.clientWidth, root.clientHeight); camera.aspect = root.clientWidth / root.clientHeight; camera.updateProjectionMatrix(); draw() }
  root.append(view.domElement, Object.assign(document.createElement("p"), { className: "note", textContent: `${[size.x, size.z, size.y].map((n) => n.toFixed(1)).join(" × ")} mm` }))
  turn.addEventListener("change", draw); addEventListener("resize", fit); fit()
} catch (error) { fail(error) }
