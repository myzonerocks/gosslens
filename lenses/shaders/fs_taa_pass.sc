$input v_texcoord0

#include <bgfx_shader.sh>

SAMPLER2D(s_texColor, 0);
SAMPLER2D(s_texBackground, 1);
uniform vec4 u_taa;

// A taa.pass node: the frame on unit 0, the node's history on unit 1. The
// history is clamped to the current pixel's 3x3 neighbourhood colour range
// so a moved edge cannot ghost, then blended in by u_taa.x. u_taa is (blend,
// clamp on, texel w, texel h). The result is the next frame's history.
void main()
{
	vec2 uv = v_texcoord0;
	vec2 t = u_taa.zw;
	vec3 cur = texture2D(s_texColor, uv).rgb;
	vec3 hist = texture2D(s_texBackground, uv).rgb;
	if (u_taa.y > 0.5) {
		vec3 lo = cur;
		vec3 hi = cur;
		for (int dy = -1; dy <= 1; ++dy) {
			for (int dx = -1; dx <= 1; ++dx) {
				vec3 c = texture2D(s_texColor, uv + vec2(float(dx), float(dy)) * t).rgb;
				lo = min(lo, c);
				hi = max(hi, c);
			}
		}
		hist = clamp(hist, lo, hi);
	}
	gl_FragColor = vec4(mix(cur, hist, u_taa.x), 1.0);
}
