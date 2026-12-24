// Author: upstream contributor
// License: MIT
// Loops until a condition, which no shader compiler here can bound.
vec4 transition(vec2 uv) {
  float d = 0.0;
  while (d < progress) {
    d = d + 0.1;
  }
  return mix(getFromColor(uv), getToColor(uv), d);
}
