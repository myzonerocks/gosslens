// Author: upstream contributor
// License: MIT
// A wipe along an author's own direction, with the softness they chose.
uniform vec2 direction; // = vec2(1.0, -1.0)
uniform float smoothness; // = 0.5

vec4 transition(vec2 uv) {
  vec2 p = uv + vec2(0.5, 0.5);
  float m = smoothstep(-smoothness, 0.0, dot(normalize(direction), p) - (progress * 2.0 - 1.0));
  return mix(getToColor(uv), getFromColor(uv), m);
}
