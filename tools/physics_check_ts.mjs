// Reference run for tools/physics_check.gd, using the web sim's own TypeScript.
// Transpile carPhysics/trackGeometry/carSetup/laneLine.ts (web repo tsc, --module es2020) to .mjs
// next to this file (relative imports ending in .mjs), then: node physics_check_ts.mjs tracks/sample.json
import fs from "node:fs";
import { buildTrack } from "./trackGeometry.mjs";
import { createCarState, stepCar } from "./carPhysics.mjs";
import { buildDistanceField, marshalPose } from "./laneLine.mjs";
const t = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const track = buildTrack(t.placedPieces, t.trackLength, t.trackWidth, t.directionArrow);
const out = [];
out.push(["start", track.start.x, track.start.y, track.start.heading]);
out.push(["line", track.startLine.a.x, track.startLine.a.y, track.startLine.b.x, track.startLine.b.y]);
const car = createCarState(track.start.x, track.start.y, track.start.heading);
const DT = 1 / 500;
for (let i = 1; i <= 6000; i += 1) {
  const s = i * DT;
  const input = { throttle: s < 4 ? 1 : s < 5 ? 0 : 0.7, brake: s >= 4 && s < 5 ? 0.6 : 0, steer: Math.sin(s * 1.3) * (s > 1.5 ? 1 : 0.2) };
  stepCar(car, input, "club", DT, track.segments, track.circles);
  if (i % 500 === 0) out.push(["step", i, car.x, car.y, car.heading, car.vx, car.vy, car.yawRate, car.roll, car.pitch]);
}
const car2 = createCarState(1.2, 5.25, 0);
for (let i = 1; i <= 8000; i += 1) {
  const s = i * DT;
  stepCar(car2, { throttle: 0.45 + 0.2 * Math.sin(s * 0.7), brake: s % 3 < 0.3 ? 0.4 : 0, steer: 0.3 * Math.sin(s * 0.9) }, "beginner", DT, track.segments, track.circles);
  if (i % 800 === 0) out.push(["step2", i, car2.x, car2.y, car2.heading, car2.vx, car2.vy, car2.yawRate, car2.roll, car2.pitch, car2.steer, car2.throttle]);
}
const field = buildDistanceField(track, t.trackLength, t.trackWidth);
for (const p of [[3, 3, 0.4], [6, 5.3, 2], [10.5, 4, -1], [car.x, car.y, car.heading]]) {
  const m = marshalPose(field, { x: p[0], y: p[1], heading: p[2] }, null);
  out.push(["marshal", m.x, m.y, m.heading, field.at(p[0], p[1])]);
}
console.log(out.map((r) => r.map((v) => (typeof v === "number" ? v.toPrecision(12) : v)).join(" ")).join("\n"));
