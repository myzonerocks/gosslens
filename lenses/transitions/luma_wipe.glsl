// Author: gosslens
// License: Apache-2.0
// A wipe whose edge follows a map the host binds, which is the one texture
// beyond the two frames an imported shader may name.
uniform sampler2D map;

vec4 transition(vec2 uv) {
  float gate = texture2D(map, uv).r;
  float edge = progress * 1.4 - 0.2;
  float wiped = smoothstep(edge - 0.08, edge + 0.08, gate);
  return mix(getToColor(uv), getFromColor(uv), wiped);
}
