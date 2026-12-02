$input v_texcoord0

#include <bgfx_shader.sh>

SAMPLER2D(s_texColor, 0);
uniform vec4 u_grain;

float grainHash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, vec3(p3.y, p3.z, p3.x) + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// A grain.pass node: film grain from a hash over pixel cells of u_grain.y
// pixels, seeded by u_grain.z (the lens seed plus the frame when animated), at
// u_grain.x amplitude, weighted toward the midtones the way silver grain reads
// strongest. Deterministic for the same seed; amount 0 is untouched.
void main()
{
	vec3 color = texture2D(s_texColor, v_texcoord0).rgb;
	vec2 cell = floor(gl_FragCoord.xy / max(u_grain.y, 1.0));
	float n = grainHash(cell + vec2(u_grain.z, u_grain.z * 0.37)) - 0.5;
	float l = dot(color, vec3(0.299, 0.587, 0.114));
	float midtone = 1.0 - abs(2.0 * l - 1.0) * 0.5;
	gl_FragColor = vec4(clamp(color + n * u_grain.x * midtone, 0.0, 1.0), 1.0);
}
