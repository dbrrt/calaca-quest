import { load } from "./zenity.js";

const canvas = document.getElementById("canvas");
const message = document.getElementById("message");
const show = (error) => {
  console.error(error);
  message.textContent = /WebGPU/.test(error.message)
    ? "This game needs WebGPU. Please try a current version of Chrome, Edge, Safari or Firefox."
    : `Something broke: ${error.message}`;
};

/** Draws continuously, with fewer pixels on computers that cannot keep up. */
function run(app) {
  let sharpness = 1;
  let last = 0;
  let slow = 0;
  const step = (ms) => {
    const passed = ms - last;
    last = ms;
    // Long pauses come from hidden pages, not from drawing.
    if (passed < 200) slow = Math.max(0, slow + (passed > 21 ? 1 : -0.5));
    if (slow > 40 && sharpness > 0.5) {
      sharpness = Math.max(0.5, sharpness - 0.125);
      slow = 0;
    }
    const scale = Math.min(devicePixelRatio, 2) * sharpness;
    const width = Math.max(1, Math.round(canvas.clientWidth * scale));
    const height = Math.max(1, Math.round(canvas.clientHeight * scale));
    if (canvas.width !== width) canvas.width = width;
    if (canvas.height !== height) canvas.height = height;
    app.frame(ms / 1000);
    requestAnimationFrame(step);
  };
  requestAnimationFrame(step);
}

try {
  const app = await load(canvas, "calaca.wasm");
  app.onerror = show;
  message.textContent = "";
  canvas.focus();
  canvas.addEventListener("contextmenu", (event) => event.preventDefault());
  // For a look inside from the console.
  globalThis.calaca = app;
  run(app);
} catch (error) {
  show(error);
}
