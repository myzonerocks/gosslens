$input v_texcoord0

#include <bgfx_shader.sh>

SAMPLER2D(s_texColor, 0);
uniform vec4 u_fxaa;

float fxaaLuma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

// An fxaa.pass node: a five-tap luma edge test skips flat pixels, then the edge
// direction picks the axis to blend along and the local contrast sets how far
// the pixel moves toward its neighbours. u_fxaa is (strength, threshold, texel w,
// texel h); strength 0 leaves the frame untouched.
void main()
{
	vec2 uv = v_texcoord0;
	vec2 t = u_fxaa.zw;
	vec3 cM = texture2D(s_texColor, uv).rgb;
	float lM = fxaaLuma(cM);
	float lN = fxaaLuma(texture2D(s_texColor, uv + vec2(0.0, -t.y)).rgb);
	float lS = fxaaLuma(texture2D(s_texColor, uv + vec2(0.0, t.y)).rgb);
	float lW = fxaaLuma(texture2D(s_texColor, uv + vec2(-t.x, 0.0)).rgb);
	float lE = fxaaLuma(texture2D(s_texColor, uv + vec2(t.x, 0.0)).rgb);
	float lMin = min(lM, min(min(lN, lS), min(lW, lE)));
	float lMax = max(lM, max(max(lN, lS), max(lW, lE)));
	float range = lMax - lMin;
	vec3 result = cM;
	if (range >= max(u_fxaa.y, lMax * 0.125)) {
		float gradV = abs(lN + lS - 2.0 * lM);
		float gradH = abs(lW + lE - 2.0 * lM);
		float horizontal = step(gradH, gradV);
		vec2 along = mix(vec2(t.x, 0.0), vec2(0.0, t.y), horizontal);
		float l1 = mix(lW, lN, horizontal);
		float l2 = mix(lE, lS, horizontal);
		float sgn = (abs(l1 - lM) >= abs(l2 - lM)) ? -1.0 : 1.0;
		vec3 c1 = texture2D(s_texColor, uv + along * sgn * 0.5).rgb;
		vec3 c2 = texture2D(s_texColor, uv + along * sgn).rgb;
		vec3 blended = (cM * 2.0 + c1 + c2) * 0.25;
		float blend = clamp(range / max(lMax, 1e-4), 0.0, 1.0) * u_fxaa.x;
		result = mix(cM, blended, blend);
	}
	gl_FragColor = vec4(result, 1.0);
}
