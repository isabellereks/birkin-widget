// The bag's motion, ported from the Mac app's BagPhysics.swift (the parts
// the Windows version uses). Units are screen points and seconds, y up.

export class Spring {
  constructor(public x = 0, public v = 0) {}
  step(target: number, k: number, c: number, dt: number) {
    this.v += (-k * (this.x - target) - c * this.v) * dt;
    this.x += this.v * dt;
  }
  resting(target: number, tolerance = 1e-3) {
    return Math.abs(this.x - target) < tolerance && Math.abs(this.v) < tolerance * 4;
  }
}

/** Hangs from a pivot that can accelerate; angle from straight down, counter-clockwise. */
export class Pendulum {
  angle = 0;
  velocity = 0;
  acceleration = 0;
  step(length: number, gravity: number, ax: number, ay: number, damping: number, drag: number, dt: number) {
    this.acceleration =
      -((gravity + ay) / length) * Math.sin(this.angle) -
      (ax / length) * Math.cos(this.angle) -
      damping * this.velocity -
      drag * this.velocity * Math.abs(this.velocity);
    this.velocity += this.acceleration * dt;
    this.angle += this.velocity * dt;
  }
  get resting() {
    return Math.abs(this.angle) < 1e-3 && Math.abs(this.velocity) < 4e-3;
  }
}

const GRAVITY = 3800;

export class Physics {
  swing = new Pendulum();
  yaw: Spring;
  yawHome: number;
  pitch = new Spring();
  squash = new Spring();
  hop = new Spring();
  hover = new Spring();
  hovering = false;
  dragging = false;
  scale = 1;
  time = 0;

  private origin: [number, number] | null = null;
  private filtered: [number, number] = [0, 0];
  private lastVelocity: [number, number] = [0, 0];
  private accel: [number, number] = [0, 0];
  private lastTurn = -10;

  constructor(readonly restYaw: number) {
    this.yaw = new Spring(restYaw);
    this.yawHome = restYaw;
  }

  /** True while anything is still visibly moving. */
  get moving() {
    return (
      this.dragging ||
      Math.hypot(...this.filtered) > 4 ||
      !this.swing.resting ||
      Math.abs(remainder(this.yaw.x - this.yawHome)) > 1e-3 ||
      Math.abs(this.yaw.v) > 4e-3 ||
      !this.squash.resting(0) ||
      !this.hop.resting(0) ||
      !this.hover.resting(this.hovering ? 1 : 0)
    );
  }

  /** - origin: where the window is now (points, y up). */
  step(dt: number, origin: [number, number]) {
    this.time += dt;
    const previous = this.origin ?? origin;
    this.origin = origin;

    // The window's velocity and acceleration, smoothed so jitter doesn't shake the bag.
    const raw: [number, number] = [(origin[0] - previous[0]) / dt, (origin[1] - previous[1]) / dt];
    const alpha = 1 - Math.exp(-dt / 0.04);
    this.filtered[0] += (raw[0] - this.filtered[0]) * alpha;
    this.filtered[1] += (raw[1] - this.filtered[1]) * alpha;
    let a: [number, number] = [
      (this.filtered[0] - this.lastVelocity[0]) / dt,
      (this.filtered[1] - this.lastVelocity[1]) / dt,
    ];
    this.lastVelocity = [...this.filtered];
    const limit = 26000 * this.scale;
    const mag = Math.hypot(...a);
    if (mag > limit) a = [(a[0] * limit) / mag, (a[1] * limit) / mag];
    const beta = 1 - Math.exp(-dt / 0.06);
    this.accel[0] += (a[0] - this.accel[0]) * beta;
    this.accel[1] += (a[1] - this.accel[1]) * beta;

    const substeps = Math.max(1, Math.ceil(dt / (1 / 240)));
    const h = dt / substeps;
    let swingAccel = 0;
    for (let i = 0; i < substeps; i++) {
      this.swing.step(115 * this.scale, GRAVITY, this.accel[0], this.accel[1], 1.6, 0.9, h);
      // Soft stop so a wild throw can't flip the bag over.
      if (Math.abs(this.swing.angle) > 0.85) {
        const over = this.swing.angle - Math.sign(this.swing.angle) * 0.85;
        this.swing.velocity -= (over * 90 + this.swing.velocity * 6) * h;
      }
      swingAccel += (this.swing.acceleration - swingAccel) * (1 - Math.exp(-h / 0.05));

      // Turns into the direction of travel a little while moved; spins
      // freely while being turned, then holds wherever it ends up.
      const lean = Math.max(-0.35, Math.min(0.35, -this.filtered[0] * 0.00012));
      const turning = this.time - this.lastTurn < 0.35 || Math.abs(this.yaw.v) > 0.8;
      this.yaw.v += 0.06 * swingAccel * h;
      if (turning) {
        this.yaw.v -= this.yaw.v * 2.2 * h;
        this.yawHome = this.yaw.x;
      } else {
        const offset = remainder(this.yaw.x - (this.yawHome + lean));
        this.yaw.v += (-16 * offset - 3.2 * this.yaw.v) * h;
      }
      this.yaw.x += this.yaw.v * h;
      this.pitch.step(0, 60, 11, h);
      this.squash.step(0, 340, 10, h);
      this.hop.step(0, 220, 9, h);
      this.hover.step(this.hovering ? 1 : 0, 210, 24, h);
    }
  }

  jiggle(strength = 1) {
    this.squash.v += 2.4 * strength;
  }

  tap() {
    this.hop.v += 2.2;
    this.jiggle(0.8);
  }

  spin(amount: number) {
    this.lastTurn = this.time;
    this.yaw.v += amount;
  }
}

/** Angle difference wrapped to -π…π. */
function remainder(x: number) {
  const t = 2 * Math.PI;
  return x - t * Math.round(x / t);
}
