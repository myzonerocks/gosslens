// Author: gosslens
// License: Apache-2.0
// Blocks of the frame slipped sideways and the channels pulled apart, both
// settling to nothing by the time the cut lands.
uniform float blocks; // = 18.0

float cellNoise(vec2 cell) {
  return fract(sin(dot(cell, vec2(12.9898, 78.233))) * 43758.5453);
}

vec4 transition(vec2 uv) {
  float shake = sin(progress * 3.14159265);
  float slip = (cellNoise(floor(uv * blocks)) - 0.5) * 0.12 * shake;
  float split = 0.02 * shake;
  float cut = step(0.5, progress);
  vec2 red = clamp(uv + vec2(slip + split, 0.0), 0.0, 1.0);
  vec2 green = clamp(uv + vec2(slip, 0.0), 0.0, 1.0);
  vec2 blue = clamp(uv + vec2(slip - split, 0.0), 0.0, 1.0);
  vec4 r = mix(getFromColor(red), getToColor(red), cut);
  vec4 g = mix(getFromColor(green), getToColor(green), cut);
  vec4 b = mix(getFromColor(blue), getToColor(blue), cut);
  return vec4(r.r, g.g, b.b, g.a);
}
