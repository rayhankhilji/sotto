/**
 * SVG path data → absolute move / line / cubic / close, so one tiny interpreter (SwiftUI `Path`, canvas) can draw
 * any icon. Handles every command (M L H V C S Q T A Z, absolute and relative); arcs become cubics.
 */

export type Seg =
  | { op: "M"; x: number; y: number }
  | { op: "L"; x: number; y: number }
  | { op: "C"; x1: number; y1: number; x2: number; y2: number; x: number; y: number }
  | { op: "Z" };

const ARGS: Record<string, number> = { M: 2, L: 2, H: 1, V: 1, C: 6, S: 4, Q: 4, T: 2, A: 7, Z: 0 };

/** A cursor over path data: numbers, and arc flags as single characters ("a1 1 0 011 1" is legal). */
class Scanner {
  i = 0;
  constructor(readonly d: string) {}
  skip() {
    while (this.i < this.d.length && /[\s,]/.test(this.d[this.i] as string)) this.i++;
  }
  peekCommand(): string | null {
    this.skip();
    const c = this.d[this.i];
    return c && /[MLHVCSQTAZmlhvcsqtaz]/.test(c) ? c : null;
  }
  done() {
    this.skip();
    return this.i >= this.d.length;
  }
  number(): number {
    this.skip();
    const m = /^[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?/.exec(this.d.slice(this.i));
    if (!m) throw new Error(`number expected at ${this.i} in "${this.d.slice(this.i, this.i + 20)}"`);
    this.i += m[0].length;
    return Number(m[0]);
  }
  flag(): number {
    this.skip();
    const c = this.d[this.i];
    if (c !== "0" && c !== "1") throw new Error(`arc flag expected at ${this.i}`);
    this.i++;
    return Number(c);
  }
}

export function parse(d: string): Seg[] {
  const sc = new Scanner(d);
  const segs: Seg[] = [];
  let x = 0;
  let y = 0;
  let sx = 0;
  let sy = 0;
  let lastC: [number, number] | null = null; // reflected control for S
  let lastQ: [number, number] | null = null; // reflected control for T
  let op = "";
  const cubic = (x1: number, y1: number, x2: number, y2: number, ex: number, ey: number) => {
    segs.push({ op: "C", x1, y1, x2, y2, x: ex, y: ey });
    x = ex;
    y = ey;
  };
  while (!sc.done()) {
    const c = sc.peekCommand();
    if (c) {
      op = c;
      sc.i++;
      if (op === "Z" || op === "z") {
        segs.push({ op: "Z" });
        x = sx;
        y = sy;
        lastC = lastQ = null;
        continue;
      }
    } else if (!op || op === "Z" || op === "z") throw new Error("path data without a command");
    const rel = op === op.toLowerCase();
    const U = op.toUpperCase();
    if (ARGS[U] === undefined) throw new Error(`unknown command ${op}`);
    const ox = rel ? x : 0;
    const oy = rel ? y : 0;
    let nextC: [number, number] | null = null;
    let nextQ: [number, number] | null = null;
    switch (U) {
      case "M": {
        x = ox + sc.number();
        y = oy + sc.number();
        sx = x;
        sy = y;
        segs.push({ op: "M", x, y });
        op = rel ? "l" : "L"; // further pairs are lines
        break;
      }
      case "L": {
        x = ox + sc.number();
        y = oy + sc.number();
        segs.push({ op: "L", x, y });
        break;
      }
      case "H": {
        x = (rel ? x : 0) + sc.number();
        segs.push({ op: "L", x, y });
        break;
      }
      case "V": {
        y = (rel ? y : 0) + sc.number();
        segs.push({ op: "L", x, y });
        break;
      }
      case "C": {
        const x1 = ox + sc.number();
        const y1 = oy + sc.number();
        const x2 = ox + sc.number();
        const y2 = oy + sc.number();
        cubic(x1, y1, x2, y2, ox + sc.number(), oy + sc.number());
        nextC = [x2, y2];
        break;
      }
      case "S": {
        const [rx, ry] = lastC ? [2 * x - lastC[0], 2 * y - lastC[1]] : [x, y];
        const x2 = ox + sc.number();
        const y2 = oy + sc.number();
        cubic(rx, ry, x2, y2, ox + sc.number(), oy + sc.number());
        nextC = [x2, y2];
        break;
      }
      case "Q":
      case "T": {
        let qx: number;
        let qy: number;
        if (U === "Q") {
          qx = ox + sc.number();
          qy = oy + sc.number();
        } else [qx, qy] = lastQ ? [2 * x - lastQ[0], 2 * y - lastQ[1]] : [x, y];
        const ex = ox + sc.number();
        const ey = oy + sc.number();
        cubic(
          x + (2 / 3) * (qx - x),
          y + (2 / 3) * (qy - y),
          ex + (2 / 3) * (qx - ex),
          ey + (2 / 3) * (qy - ey),
          ex,
          ey,
        );
        nextQ = [qx, qy];
        break;
      }
      case "A": {
        const rx = sc.number();
        const ry = sc.number();
        const rot = sc.number();
        const large = sc.flag();
        const sweep = sc.flag();
        const ex = ox + sc.number();
        const ey = oy + sc.number();
        const x0 = x;
        const y0 = y;
        for (const c6 of arcToCubics(x0, y0, rx, ry, rot, large !== 0, sweep !== 0, ex, ey)) cubic(...c6);
        x = ex;
        y = ey;
        break;
      }
    }
    lastC = nextC;
    lastQ = nextQ;
  }
  return segs;
}

type C6 = [number, number, number, number, number, number];

/** SVG 1.1 F.6.5 endpoint → centre, then one cubic per quarter turn or less. */
export function arcToCubics(
  x1: number,
  y1: number,
  rxIn: number,
  ryIn: number,
  angle: number,
  large: boolean,
  sweep: boolean,
  x2: number,
  y2: number,
): C6[] {
  if (x1 === x2 && y1 === y2) return [];
  let rx = Math.abs(rxIn);
  let ry = Math.abs(ryIn);
  if (rx === 0 || ry === 0) return [[x1, y1, x2, y2, x2, y2]];
  const phi = (angle * Math.PI) / 180;
  const cos = Math.cos(phi);
  const sin = Math.sin(phi);
  const dx = (x1 - x2) / 2;
  const dy = (y1 - y2) / 2;
  const xp = cos * dx + sin * dy;
  const yp = -sin * dx + cos * dy;
  const lambda = (xp * xp) / (rx * rx) + (yp * yp) / (ry * ry);
  if (lambda > 1) {
    rx *= Math.sqrt(lambda);
    ry *= Math.sqrt(lambda);
  }
  const num = rx * rx * ry * ry - rx * rx * yp * yp - ry * ry * xp * xp;
  const den = rx * rx * yp * yp + ry * ry * xp * xp;
  let co = Math.sqrt(Math.max(0, num / den));
  if (large === sweep) co = -co;
  const cxp = (co * rx * yp) / ry;
  const cyp = (-co * ry * xp) / rx;
  const cx = cos * cxp - sin * cyp + (x1 + x2) / 2;
  const cy = sin * cxp + cos * cyp + (y1 + y2) / 2;
  const ang = (ux: number, uy: number, vx: number, vy: number) => {
    const a = Math.atan2(ux * vy - uy * vx, ux * vx + uy * vy);
    return a;
  };
  const t1 = ang(1, 0, (xp - cxp) / rx, (yp - cyp) / ry);
  let dt = ang((xp - cxp) / rx, (yp - cyp) / ry, (-xp - cxp) / rx, (-yp - cyp) / ry);
  if (!sweep && dt > 0) dt -= 2 * Math.PI;
  if (sweep && dt < 0) dt += 2 * Math.PI;
  const n = Math.max(1, Math.ceil(Math.abs(dt) / (Math.PI / 2) - 1e-9));
  const step = dt / n;
  const k = (4 / 3) * Math.tan(step / 4);
  const out: C6[] = [];
  const at = (t: number): [number, number] => [
    cx + rx * Math.cos(t) * cos - ry * Math.sin(t) * sin,
    cy + rx * Math.cos(t) * sin + ry * Math.sin(t) * cos,
  ];
  const d = (t: number): [number, number] => [
    -rx * Math.sin(t) * cos - ry * Math.cos(t) * sin,
    -rx * Math.sin(t) * sin + ry * Math.cos(t) * cos,
  ];
  for (let j = 0; j < n; j++) {
    const a = t1 + j * step;
    const b = a + step;
    const [ax, ay] = at(a);
    const [bx, by] = at(b);
    const [dax, day] = d(a);
    const [dbx, dby] = d(b);
    out.push([ax + k * dax, ay + k * day, bx - k * dbx, by - k * dby, bx, by]);
  }
  // land exactly on the end point
  const last = out[out.length - 1];
  if (last) {
    last[4] = x2;
    last[5] = y2;
  }
  return out;
}

const r = (n: number) => Math.round(n * 1000) / 1000;

/** Opcodes for the interpreters: 0 move x y, 1 line x y, 2 curve c1x c1y c2x c2y x y, 3 close. */
export function opcodes(segs: Seg[]): number[] {
  const o: number[] = [];
  for (const s of segs) {
    if (s.op === "M") o.push(0, r(s.x), r(s.y));
    else if (s.op === "L") o.push(1, r(s.x), r(s.y));
    else if (s.op === "C") o.push(2, r(s.x1), r(s.y1), r(s.x2), r(s.y2), r(s.x), r(s.y));
    else o.push(3);
  }
  return o;
}

/** Back to compact absolute path data (for checking the conversion against the original in a browser). */
export function toD(segs: Seg[]): string {
  return segs
    .map((s) =>
      s.op === "Z"
        ? "Z"
        : s.op === "C"
          ? `C${r(s.x1)} ${r(s.y1)} ${r(s.x2)} ${r(s.y2)} ${r(s.x)} ${r(s.y)}`
          : `${s.op}${r(s.x)} ${r(s.y)}`,
    )
    .join("");
}
