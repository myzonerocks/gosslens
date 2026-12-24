$input v_texcoord0

#include <bgfx_shader.sh>

SAMPLER2D(s_texColor, 0);
SAMPLER2D(s_texDepth, 1);
uniform vec4 u_retouch; // mode, amount, line depth, line angle in turns
uniform vec4 u_retouchSkin; // .x how much skin texture an age retouch carries

// One color tap weighted by how close its luma is to the center's, so a wide
// average evens flat skin while a real edge (a lid, a brow) keeps its own tone.
// Returns the weighted color in rgb and the weight in w, summed by the caller.
vec4 skinTap(vec2 uv, float clum)
{
	vec3 s = texture2D(s_texColor, uv).rgb;
	float dl = dot(s, vec3(0.299, 0.587, 0.114)) - clum;
	float w = exp(-dl * dl * 48.0);
	return vec4(s * w, w);
}

// A selective skin retouch on unit 0 masked by unit 1. mode 0 (blemish) is a
// wider edge-aware average that evens small spots yet keeps texture and edges;
// mode 1 (shine) pulls pixels brighter than the local mean back toward it, a
// T-zone matte. amount and the mask scale it, so a zero mask leaves the frame.
void main()
{
	vec2 uv = v_texcoord0;
	vec4 color = texture2D(s_texColor, uv);
	float m = texture2D(s_texDepth, uv).r;
	float amount = m * u_retouch.y;
	vec3 lw = vec3(0.299, 0.587, 0.114);
	float off = 0.005;

	// mode 2 (age) lifts what is already creased: a high pass of the frame
	// added back deepens a fold, with a touch of desaturation. mode 3
	// (youth) is a stronger even than blemish, lifted a little.
	if (u_retouch.x > 1.5) {
		vec3 sum = color.rgb;
		sum += texture2D(s_texColor, uv + vec2(off, 0.0)).rgb;
		sum += texture2D(s_texColor, uv + vec2(-off, 0.0)).rgb;
		sum += texture2D(s_texColor, uv + vec2(0.0, off)).rgb;
		sum += texture2D(s_texColor, uv + vec2(0.0, -off)).rgb;
		sum += texture2D(s_texColor, uv + vec2(2.0 * off, 0.0)).rgb;
		sum += texture2D(s_texColor, uv + vec2(-2.0 * off, 0.0)).rgb;
		sum += texture2D(s_texColor, uv + vec2(0.0, 2.0 * off)).rgb;
		sum += texture2D(s_texColor, uv + vec2(0.0, -2.0 * off)).rgb;
		vec3 mean = sum / 9.0;
		if (u_retouch.x > 2.5) {
			vec3 evened = mix(color.rgb, mean, 0.85);
			vec3 lifted = clamp(evened * 1.04, 0.0, 1.0);
			gl_FragColor = vec4(mix(color.rgb, lifted, amount), color.a);
		} else {
			vec3 high = color.rgb - mean;
			vec3 creased = clamp(color.rgb + high * 2.6, 0.0, 1.0);
			if (u_retouchSkin.x > 0.0) {
				// The fine grain skin gains with age, drawn from the pixel's
				// own place so it holds still rather than crawling.
				float grain = fract(sin(dot(uv, vec2(91.7, 47.3))) * 24631.7);
				float pore = fract(sin(dot(uv, vec2(31.1, 73.9))) * 11827.3);
				float skin = (grain * 0.65 + pore * 0.35 - 0.5) * u_retouchSkin.x * m;
				creased = clamp(creased + vec3_splat(skin * 0.22), 0.0, 1.0);
			}
			if (u_retouch.z > 0.0) {
				// The lines a face creases into, running the way the named
				// region's own lines run and deepest where the mask is whole.
				float turn = u_retouch.w * 6.28318;
				float along = uv.x * sin(turn) + uv.y * cos(turn);
				float ridge = sin(along * 420.0) * 0.5 + 0.5;
				float deep = pow(ridge, 3.0) * u_retouch.z * m;
				creased = clamp(creased * (1.0 - deep * 0.55), 0.0, 1.0);
			}
			float grey = dot(creased, lw);
			vec3 aged = mix(creased, vec3_splat(grey), 0.22) * 0.96;
			gl_FragColor = vec4(mix(color.rgb, aged, amount), color.a);
		}
	} else if (u_retouch.x < 0.5) {
		float clum = dot(color.rgb, lw);
		vec4 acc = vec4(color.rgb, 1.0);
		acc += skinTap(uv + vec2(off, 0.0), clum);
		acc += skinTap(uv + vec2(-off, 0.0), clum);
		acc += skinTap(uv + vec2(0.0, off), clum);
		acc += skinTap(uv + vec2(0.0, -off), clum);
		acc += skinTap(uv + vec2(off, off), clum);
		acc += skinTap(uv + vec2(-off, off), clum);
		acc += skinTap(uv + vec2(off, -off), clum);
		acc += skinTap(uv + vec2(-off, -off), clum);
		acc += skinTap(uv + vec2(2.0 * off, 0.0), clum);
		acc += skinTap(uv + vec2(-2.0 * off, 0.0), clum);
		acc += skinTap(uv + vec2(0.0, 2.0 * off), clum);
		acc += skinTap(uv + vec2(0.0, -2.0 * off), clum);
		vec3 evened = acc.rgb / acc.w;
		gl_FragColor = vec4(mix(color.rgb, evened, amount), color.a);
	} else {
		vec3 sum = color.rgb;
		sum += texture2D(s_texColor, uv + vec2(off, 0.0)).rgb;
		sum += texture2D(s_texColor, uv + vec2(-off, 0.0)).rgb;
		sum += texture2D(s_texColor, uv + vec2(0.0, off)).rgb;
		sum += texture2D(s_texColor, uv + vec2(0.0, -off)).rgb;
		sum += texture2D(s_texColor, uv + vec2(off, off)).rgb;
		sum += texture2D(s_texColor, uv + vec2(-off, off)).rgb;
		sum += texture2D(s_texColor, uv + vec2(off, -off)).rgb;
		sum += texture2D(s_texColor, uv + vec2(-off, -off)).rgb;
		vec3 mean = sum / 9.0;
		float lum = dot(color.rgb, lw);
		float mlum = dot(mean, lw);
		float excess = max(lum - mlum, 0.0);
		vec3 outc = color.rgb - vec3_splat(excess * amount);
		gl_FragColor = vec4(clamp(outc, 0.0, 1.0), color.a);
	}
}
