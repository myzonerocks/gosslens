// Name: Fade
// Author: gosslens
// License: Apache-2.0
//
// The reference import: a plain dissolve written in the upstream contract, so
// the rewrite and the compile are exercised on a file shaped like the library
// this engine imports from rather than on one shaped like its own shaders.
uniform float softness; // = 0.0

vec4 transition(vec2 uv) {
  vec4 from = getFromColor(uv);
  vec4 to = getToColor(uv);
  return mix(from, to, smoothstep(0.0, 1.0, clamp(progress + softness, 0.0, 1.0)));
}
