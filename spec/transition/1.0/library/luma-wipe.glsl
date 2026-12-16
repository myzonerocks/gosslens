// Author: upstream contributor
// License: MIT
// Reads a luma map this engine binds no texture for.
uniform sampler2D luma;

vec4 transition(vec2 uv) {
  return mix(getFromColor(uv), getToColor(uv), progress);
}
