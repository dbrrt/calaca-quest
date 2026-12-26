import { load, run } from "./zenity.js";

const canvas = document.getElementById("canvas");
const message = document.getElementById("message");
const show = (error) => {
  console.error(error);
  message.textContent = /WebGPU/.test(error.message)
    ? "This game needs WebGPU. Please try a current version of Chrome, Edge, Safari or Firefox."
    : `Something broke: ${error.message}`;
};
try {
  const app = await load(canvas, "calaca.wasm");
  app.onerror = show;
  message.textContent = "";
  canvas.focus();
  run(app);
} catch (error) {
  show(error);
}
