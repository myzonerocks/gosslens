$input v_texcoord0

#include <bgfx_shader.sh>

SAMPLER2D(s_texColor, 0);
uniform vec4 u_flare;

vec3 flareBright(vec2 uv, float threshold)
{
	vec3 c = texture2D(s_texColor, clamp(uv, 0.0, 1.0)).rgb;
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	return c * smoothstep(threshold, threshold + 0.1, l);
}

// A flare.pass node: ghosts of the frame's bright spots mirrored through the
// centre, each tinted and faded toward the edge, plus a horizontal streak, added
// at u_flare.y intensity. u_flare is (threshold, intensity, ghosts, streak); a
// frame with nothing over the threshold is untouched.
void main()
{
	vec2 uv = v_texcoord0;
	vec3 color = texture2D(s_texColor, uv).rgb;
	vec2 flipped = vec2(1.0, 1.0) - uv;
	vec2 ghostVec = (vec2(0.5, 0.5) - flipped) * 0.45;
	vec3 acc = vec3(0.0, 0.0, 0.0);
	for (int i = 0; i < 6; ++i) {
		float fi = float(i);
		if (fi < u_flare.z) {
			vec2 at = flipped + ghostVec * (fi + 1.0);
			float weight = 1.0 - clamp(length(vec2(0.5, 0.5) - at) / 0.75, 0.0, 1.0);
			vec3 tint = mix(vec3(1.0, 0.7, 0.4), vec3(0.4, 0.7, 1.0), fi / 5.0);
			acc += flareBright(at, u_flare.x) * tint * weight * weight;
		}
	}
	if (u_flare.w > 0.0) {
		vec3 streak = vec3(0.0, 0.0, 0.0);
		for (int k = 1; k <= 8; ++k) {
			float fk = float(k);
			float falloff = (1.0 - fk / 9.0);
			streak += (flareBright(uv + vec2(fk * 0.02, 0.0), u_flare.x) + flareBright(uv - vec2(fk * 0.02, 0.0), u_flare.x)) * falloff;
		}
		acc += streak * u_flare.w * 0.125;
	}
	gl_FragColor = vec4(clamp(color + acc * u_flare.y, 0.0, 1.0), 1.0);
}
