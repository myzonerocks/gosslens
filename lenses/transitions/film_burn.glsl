// Author: gosslens
// License: Apache-2.0
// The frame burning through from its centre, with the hot ring film leaves at
// the edge of the burn.
uniform float heat; // = 0.12

vec4 transition(vec2 uv) {
  float reach = distance(uv, vec2(0.5, 0.5)) / 0.75;
  float burn = progress * (1.0 + heat * 2.0) - heat;
  float open = step(reach, burn);
  float ring = clamp(1.0 - abs(reach - burn) / max(heat, 0.001), 0.0, 1.0);
  float inside = step(0.001, progress) * step(progress, 0.999);
  vec4 ember = vec4(1.0, 0.62, 0.18, 1.0);
  vec4 joined = mix(getFromColor(uv), getToColor(uv), open);
  return mix(joined, ember, ring * 0.9 * inside);
}
