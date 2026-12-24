// Author: upstream contributor
// License: MIT
// Reads two maps, which is more texture than this engine binds.
uniform sampler2D luma;
uniform sampler2D grain;

vec4 transition(vec2 uv) {
  return mix(getFromColor(uv), getToColor(uv), progress);
}
