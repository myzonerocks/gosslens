// Author: upstream contributor
// A slide nobody licensed, so nobody may import it.
vec4 transition(vec2 uv) {
  return mix(getFromColor(uv), getToColor(uv), step(0.5, progress));
}
