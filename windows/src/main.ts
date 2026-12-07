// The bag window: draws the bag, swings it as the window moves, and only
// takes the pointer where the bag actually is.

import * as THREE from "three";
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { BagScene } from "./bag";
import { Physics } from "./physics";
import type { Catalog, Settings } from "./catalog";

interface Frame {
  cursor: [number, number] | null;
  origin: [number, number];
  scale: number;
}

const inTauri = "__TAURI_INTERNALS__" in window;

if (import.meta.env.DEV) {
  const report = (m: unknown) => fetch("/__log", { method: "POST", body: String(m) });
  window.addEventListener("error", (e) => report(`${e.message} @ ${e.filename}:${e.lineno}`));
  window.addEventListener("unhandledrejection", (e) => report(e.reason?.stack ?? e.reason));
  const original = console.error;
  console.error = (...a: unknown[]) => (report(a.join(" ")), original(...a));
}

async function start() {
  const catalog: Catalog = await fetch("catalog.json").then((r) => r.json());
  const canvas = document.createElement("canvas");
  document.body.appendChild(canvas);
  const bag = new BagScene(canvas, catalog);
  const physics = new Physics(catalog.restYaw);

  // Outside the app (vite in a browser) settings come from the address bar,
  // which is handy for checking a look.
  const query = new URLSearchParams(location.search);
  let settings: Settings = inTauri
    ? (await invoke<{ settings: Settings }>("get_state")).settings
    : {
        style: query.get("style") ?? "birkin30",
        leather: query.get("leather") ?? catalog.defaultLeather,
        texture: query.get("texture") ?? "togo",
        hardware: query.get("hardware") ?? "gold",
        alwaysOnTop: false,
        idleFloat: query.get("float") !== "0",
      };

  let dirty = true;
  bag.onChange = () => (dirty = true);
  const fit = () => {
    bag.resize(window.innerWidth, window.innerHeight, window.devicePixelRatio);
    dirty = true;
  };
  window.addEventListener("resize", fit);
  fit();

  const show = async (next: Settings) => {
    settings = next;
    await bag.setStyle(next.style);
    await bag.apply(next);
    dirty = true;
  };
  await show(settings);

  // Pointer, drag and click-through

  let frame: Frame | null = null;
  let polling = false;
  let passthrough = true;
  let dropHover = false;
  let down: { x: number; y: number } | null = null;
  let lastMove = 0;

  const poll = () => {
    if (!inTauri || polling) return;
    polling = true;
    invoke<Frame>("frame")
      .then((f) => {
        if (frame && (f.origin[0] !== frame.origin[0] || f.origin[1] !== frame.origin[1])) lastMove = performance.now();
        frame = f;
      })
      .finally(() => (polling = false));
  };

  const updateHover = () => {
    let over = false;
    if (frame?.cursor) {
      const [x, y] = frame.cursor;
      over = bag.covers(x / frame.scale, y / frame.scale);
    }
    physics.hovering = over || dropHover;
    // Holding the button keeps the window ours until the drag is done.
    const ignore = !over && !dropHover && !down && !physics.dragging;
    if (inTauri && ignore !== passthrough) {
      passthrough = ignore;
      invoke("set_passthrough", { ignore });
    }
  };

  canvas.addEventListener("pointerdown", (e) => {
    if (e.button !== 0) return;
    down = { x: e.screenX, y: e.screenY };
  });
  canvas.addEventListener("pointermove", (e) => {
    if (!down || !(e.buttons & 1)) return;
    if (Math.hypot(e.screenX - down.x, e.screenY - down.y) > 4) {
      // The system moves the window; the bag swings from how it moves.
      down = null;
      physics.dragging = true;
      lastMove = performance.now();
      if (inTauri) invoke("start_drag");
    }
  });
  window.addEventListener("pointerup", (e) => {
    if (down && e.button === 0) {
      physics.tap();
      if (e.detail === 2 && inTauri) invoke("open_bag");
    }
    down = null;
    physics.dragging = false;
  });
  canvas.addEventListener("contextmenu", (e) => {
    e.preventDefault();
    if (inTauri) invoke("show_menu");
  });
  canvas.addEventListener(
    "wheel",
    (e) => {
      e.preventDefault();
      physics.spin(-(e.deltaX || e.deltaY) * 0.004);
    },
    { passive: false },
  );

  if (inTauri) {
    await listen<{ settings: Settings }>("state", (e) => show(e.payload.settings));
    await listen<boolean>("drag-hover", (e) => (dropHover = e.payload));
    await listen<number>("dropped", (e) => {
      if (e.payload > 0) physics.jiggle(1.2);
    });
    await listen("tap", () => physics.tap());
  }

  // Frame loop: full rate while moving, a gentle 24 fps while floating,
  // and only pointer checks once everything is still.

  const roll = new THREE.Quaternion();
  const tilt = new THREE.Quaternion();
  const turn = new THREE.Quaternion();
  const Z = new THREE.Vector3(0, 0, 1);
  const X = new THREE.Vector3(1, 0, 0);
  const Y = new THREE.Vector3(0, 1, 0);
  let last = performance.now();
  let lastDraw = 0;
  let shown = false;

  const loop = (now: number) => {
    requestAnimationFrame(loop);
    const dt = Math.min(1 / 20, Math.max(1 / 240, (now - last) / 1000));
    last = now;
    if (physics.dragging && now - lastMove > 250 && !down) physics.dragging = false;
    const active = physics.moving || now - lastMove < 300;
    const floating = settings.idleFloat;
    const interval = active || dirty ? 0 : floating ? 1000 / 24 : Infinity;

    // The pointer is checked often enough to feel instant either way.
    if (active || now - lastDraw > 50) poll();

    if (now - lastDraw >= interval) {
      // Window position in points, y up (as the physics expects). Until the
      // first position arrives (or outside the app) the bag just hangs still.
      if (frame || !inTauri) {
        const origin: [number, number] = frame ? [frame.origin[0] / frame.scale, -frame.origin[1] / frame.scale] : [0, 0];
        physics.step(Math.min(1 / 20, Math.max(dt, (now - lastDraw) / 1000)), origin);
      }
      pose(physics.time, floating);
      bag.render();
      dirty = false;
      lastDraw = now;
      if (!shown && inTauri) {
        shown = true;
        invoke("ready");
      }
    }
    updateHover();
  };

  const pose = (t: number, float: boolean) => {
    const bob = float ? Math.sin(t * 1.15) * 0.018 : 0;
    const sway = float ? Math.sin(t * 0.8 + 1) * 0.014 : 0;
    const drift = float ? Math.sin(t * 0.37) * 0.06 : 0;
    bag.pivot.position.y = bob + physics.hop.x * 0.12;
    roll.setFromAxisAngle(Z, physics.swing.angle + sway);
    tilt.setFromAxisAngle(X, physics.pitch.x);
    turn.setFromAxisAngle(Y, physics.yaw.x + drift);
    bag.pivot.quaternion.copy(roll).multiply(tilt).multiply(turn);
    const squash = physics.squash.x * 0.06;
    const grow = 1 + physics.hover.x * 0.03;
    bag.body.scale.set(grow * (1 + squash * 0.5), grow * (1 - squash), grow * (1 + squash * 0.5));
  };

  requestAnimationFrame(loop);
}

start();
