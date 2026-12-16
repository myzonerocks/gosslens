// Author: gosslens
// License: Apache-2.0
// A torn paper edge crossing the frame, with the fibre the tear leaves behind
// warmed to the paper's own colour.
uniform float fibre; // = 0.035

float tear(float y) {
  return sin(y * 24.0) * 0.5 + sin(y * 61.0) * 0.3 + sin(y * 113.0) * 0.2;
}

vec4 transition(vec2 uv) {
  float edge = progress * (1.0 + fibre * 4.0) - fibre * 2.0;
  float seam = edge + tear(uv.y) * fibre;
  float torn = step(uv.x, seam);
  float fringe = clamp(1.0 - abs(uv.x - seam) / max(fibre, 0.001), 0.0, 1.0);
  float inside = step(0.001, progress) * step(progress, 0.999);
  vec4 paper = vec4(0.96, 0.91, 0.82, 1.0);
  vec4 joined = mix(getFromColor(uv), getToColor(uv), torn);
  return mix(joined, paper, fringe * 0.85 * inside);
}
