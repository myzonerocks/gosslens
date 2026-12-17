$input v_texcoord0

#include <bgfx_shader.sh>

SAMPLER2D(s_texColor, 0);
SAMPLER2D(s_texBackground, 1);
SAMPLER2D(s_texMask, 2);

uniform vec4 u_blendParams;

// The mask's red channel is the subject's confidence, and at a soft edge the
// camera pixel already mixes in whatever was behind it, so the subject's own
// colour is recovered first: C = a*F + (1-a)*B gives F = (C - (1-a)*B)/a, with
// B read outside the matte. u_blendParams.x scales the mask, .yz is one texel.
void main()
{
	vec4 frame = texture2D(s_texColor, v_texcoord0);
	vec4 background = texture2D(s_texBackground, v_texcoord0);
	float mask = texture2D(s_texMask, v_texcoord0).r * u_blendParams.x;

	vec3 subject = frame.rgb;
	if (mask > 0.02 && mask < 0.98) {
		vec2 texel = u_blendParams.yz;
		// Which way the matte falls away, which is where the old background is.
		float left = texture2D(s_texMask, v_texcoord0 - vec2(texel.x, 0.0)).r;
		float right = texture2D(s_texMask, v_texcoord0 + vec2(texel.x, 0.0)).r;
		float up = texture2D(s_texMask, v_texcoord0 - vec2(0.0, texel.y)).r;
		float down = texture2D(s_texMask, v_texcoord0 + vec2(0.0, texel.y)).r;
		vec2 away = vec2(left - right, up - down);
		float reach = length(away);
		if (reach > 0.0001) {
			away = away / reach;
			// Four steps out, averaged, so one noisy texel does not decide.
			vec3 behind = vec3_splat(0.0);
			for (int step = 1; step <= 4; ++step) {
				behind += texture2D(s_texColor, v_texcoord0 + away * texel * float(step) * 2.0).rgb;
			}
			behind = behind * 0.25;
			subject = clamp((frame.rgb - behind * (1.0 - mask)) / max(mask, 0.08), 0.0, 1.0);
		}
	}

	vec3 blended = mix(background.rgb, subject, mask);
	gl_FragColor = vec4(blended, frame.a);
}
