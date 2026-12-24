// Author: upstream contributor
// License: MIT
// Defines its own helper, which travels with the body.
float ease(float x) {
  return x * x;
}

vec4 transition(vec2 uv) {
  return mix(getFromColor(uv), getToColor(uv), ease(progress));
}
