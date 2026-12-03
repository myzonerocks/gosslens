$input v_texcoord0

#include <bgfx_shader.sh>

SAMPLER2D(s_texColor, 0);
uniform vec4 u_volume;
uniform vec4 u_volumeB;
uniform vec4 u_volumeC;

float volHash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, vec3(p3.y, p3.z, p3.x) + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float volNoise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = volHash(i);
	float b = volHash(i + vec2(1.0, 0.0));
	float c = volHash(i + vec2(0.0, 1.0));
	float d = volHash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float volFbm(vec2 p)
{
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 4; ++i) {
		v += amp * volNoise(p);
		p = p * 2.03 + vec2(1.7, 9.2);
		amp *= 0.5;
	}
	return v;
}

// A volume.pass node: a procedural volumetric layer inside its rect (u_volume
// is x, y, w, h), a fractal noise field drifting upward at u_volumeB.y and
// shaped by mode u_volumeB.w (0 smoke, 1 fire, 2 fog), composited at density
// u_volumeB.x in the colour u_volumeC. Time u_volumeB.z is the lens clock.
void main()
{
	vec2 uv = v_texcoord0;
	vec3 color = texture2D(s_texColor, uv).rgb;
	vec2 local = (uv - u_volume.xy) / max(u_volume.zw, vec2(1e-4, 1e-4));
	float inside = step(0.0, local.x) * step(local.x, 1.0) * step(0.0, local.y) * step(local.y, 1.0);
	float t = u_volumeB.z * u_volumeB.y;
	float mode = u_volumeB.w;
	vec2 p = local * vec2(4.0, 6.0) + vec2(0.0, t * 2.0);
	float n = volFbm(p);
	float edge = smoothstep(0.0, 0.25, local.x) * smoothstep(0.0, 0.25, 1.0 - local.x);
	float rise = 1.0 - local.y;
	float smokeA = smoothstep(0.35, 0.8, n) * edge * mix(1.0, 0.3, rise);
	float fireA = smoothstep(0.3 + 0.5 * rise, 1.0, n + 0.3) * edge * (1.0 - rise * 0.6);
	float fogA = (0.5 + 0.5 * n) * edge;
	float alpha = mode < 0.5 ? smokeA : (mode < 1.5 ? fireA : fogA);
	alpha = clamp(alpha * u_volumeB.x, 0.0, 1.0) * inside;
	vec3 fireColor = mix(vec3(1.0, 0.25, 0.0), vec3(1.0, 0.9, 0.3), clamp(n * 1.5 - rise * 0.5, 0.0, 1.0));
	vec3 vol = mode < 0.5 ? u_volumeC.rgb * (0.6 + 0.4 * n) : (mode < 1.5 ? fireColor : u_volumeC.rgb);
	gl_FragColor = vec4(mix(color, vol, alpha), 1.0);
}
