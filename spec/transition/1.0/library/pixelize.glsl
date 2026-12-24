// Author: upstream contributor
// License: MIT
// Walks its own square grid, which this engine does not compile.
uniform int steps; // = 50

vec4 transition(vec2 uv) {
  vec2 size = vec2(1.0);
  for (int i = 0; i < 8; i++) {
    size = size * 0.5;
  }
  return mix(getFromColor(floor(uv / size) * size), getToColor(uv), progress);
}
