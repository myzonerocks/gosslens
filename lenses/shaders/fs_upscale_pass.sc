$input v_texcoord0

#include <bgfx_shader.sh>

SAMPLER2D(s_texColor, 0);
uniform vec4 u_upscale;

// The session's upscaler: the chain's frame resampled to a larger output with a
// 16-tap Catmull-Rom filter, then a contrast-adaptive sharpen that lifts the
// centre pixel against its cross neighbours by u_upscale.z, bounded by the
// local range so it never rings. u_upscale is (source texel w, texel h,
// sharpness, 0).
vec3 catmullRom(vec2 uv, vec2 texel)
{
	vec2 pos = uv / texel;
	vec2 center = floor(pos - 0.5) + 0.5;
	vec2 f = pos - center;
	vec2 f2 = f * f;
	vec2 f3 = f2 * f;
	vec2 w0 = f2 - 0.5 * (f3 + f);
	vec2 w1 = 1.5 * f3 - 2.5 * f2 + 1.0;
	vec2 w3 = 0.5 * (f3 - f2);
	vec2 w2 = 1.0 - w0 - w1 - w3;
	vec2 w12 = w1 + w2;
	vec2 off12 = w2 / w12;
	vec2 tc0 = (center - 1.0) * texel;
	vec2 tc3 = (center + 2.0) * texel;
	vec2 tc12 = (center + off12) * texel;
	vec3 result = vec3_splat(0.0);
	result += texture2D(s_texColor, vec2(tc0.x, tc0.y)).rgb * w0.x * w0.y;
	result += texture2D(s_texColor, vec2(tc12.x, tc0.y)).rgb * w12.x * w0.y;
	result += texture2D(s_texColor, vec2(tc3.x, tc0.y)).rgb * w3.x * w0.y;
	result += texture2D(s_texColor, vec2(tc0.x, tc12.y)).rgb * w0.x * w12.y;
	result += texture2D(s_texColor, vec2(tc12.x, tc12.y)).rgb * w12.x * w12.y;
	result += texture2D(s_texColor, vec2(tc3.x, tc12.y)).rgb * w3.x * w12.y;
	result += texture2D(s_texColor, vec2(tc0.x, tc3.y)).rgb * w0.x * w3.y;
	result += texture2D(s_texColor, vec2(tc12.x, tc3.y)).rgb * w12.x * w3.y;
	result += texture2D(s_texColor, vec2(tc3.x, tc3.y)).rgb * w3.x * w3.y;
	return result;
}

void main()
{
	vec2 uv = v_texcoord0;
	vec2 t = u_upscale.xy;
	vec3 c = catmullRom(uv, t);
	vec3 n = catmullRom(uv + vec2(0.0, -t.y), t);
	vec3 s = catmullRom(uv + vec2(0.0, t.y), t);
	vec3 w = catmullRom(uv + vec2(-t.x, 0.0), t);
	vec3 e = catmullRom(uv + vec2(t.x, 0.0), t);
	vec3 lo = min(c, min(min(n, s), min(w, e)));
	vec3 hi = max(c, max(max(n, s), max(w, e)));
	vec3 sharpened = c + (c * 4.0 - (n + s + w + e)) * u_upscale.z * 0.25;
	gl_FragColor = vec4(clamp(sharpened, lo, hi), 1.0);
}
