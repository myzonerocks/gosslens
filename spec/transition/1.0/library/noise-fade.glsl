// Author: upstream contributor
// License: MIT
// Calls a hash this engine has no definition for.
vec4 transition(vec2 uv) {
  return mix(getFromColor(uv), getToColor(uv), rand(uv) * progress);
}
