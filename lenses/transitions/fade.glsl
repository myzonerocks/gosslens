// Name: Fade
// Author: gosslens
// License: Apache-2.0

// The reference import: a dissolve in the upstream contract, so the importer
// is exercised on a file shaped like the library it reads from.
uniform float softness; // = 0.0

vec4 transition(vec2 uv) {
  vec4 from = getFromColor(uv);
  vec4 to = getToColor(uv);
  return mix(from, to, smoothstep(0.0, 1.0, clamp(progress + softness, 0.0, 1.0)));
}
