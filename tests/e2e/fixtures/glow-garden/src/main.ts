import { createScene } from "./scene.ts";

const { renderer, scene, camera } = createScene(document.body);
renderer.setAnimationLoop(() => renderer.render(scene, camera));
