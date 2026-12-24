$input v_texcoord0

#include <bgfx_shader.sh>

SAMPLER2D(s_texColor, 0);
SAMPLER2D(s_texBackground, 1);

uniform vec4 u_joinParams;
uniform vec4 u_joinColor;
uniform vec4 u_joinFromRect;
uniform vec4 u_joinToRect;
uniform vec4 u_joinGrade;

// One frame of a join, by the transition registry's recipe: s_texColor is the
// outgoing frame and s_texBackground the incoming one, u_joinParams is
// (behaviour, progress, angle in turns, reach). The arithmetic matches the cpu
// reference, because a preview and an export that disagree are two edits.
void main()
{
	float behaviour = u_joinParams.x;
	float progress = clamp(u_joinParams.y, 0.0, 1.0);
	float turns = u_joinParams.z * 6.28318530718;
	float reach = clamp(u_joinParams.w, 0.0, 1.0);

	vec2 axis = vec2(cos(turns), sin(turns));
	float along = dot(v_texcoord0, axis);

	vec2 fromUv = v_texcoord0;
	vec2 toUv = v_texcoord0;
	float amount = 0.0;
	float flash = 0.0;

	if (behaviour < 0.5) {
		// cut
		amount = step(0.5, progress);
	} else if (behaviour < 1.5) {
		// mix
		amount = progress;
	} else if (behaviour < 2.5) {
		// wipe
		amount = step(along, progress) * step(0.0000001, progress);
	} else if (behaviour < 3.5) {
		// slide
		fromUv = v_texcoord0 + progress * axis;
		toUv = v_texcoord0 - (1.0 - progress) * axis;
		amount = step(1.0 - progress, along) * step(0.0000001, progress);
	} else if (behaviour < 4.5) {
		// zoom
		fromUv = vec2(0.5, 0.5) + (v_texcoord0 - vec2(0.5, 0.5)) * (1.0 - reach * progress);
		toUv = vec2(0.5, 0.5) + (v_texcoord0 - vec2(0.5, 0.5)) * (1.0 - reach * (1.0 - progress));
		amount = progress;
	} else {
		// flash
		amount = step(0.5, progress);
		flash = 1.0 - abs(2.0 * progress - 1.0);
	}

	// Each side is read through its cut's own rectangle and wears its own
	// stops, so the gpu draws the frame the reference draws.
	vec2 fromRead = u_joinFromRect.xy + clamp(fromUv, 0.0, 1.0) * u_joinFromRect.zw;
	vec2 toRead = u_joinToRect.xy + clamp(toUv, 0.0, 1.0) * u_joinToRect.zw;
	vec4 outgoing = texture2D(s_texColor, clamp(fromRead, 0.0, 1.0));
	vec4 incoming = texture2D(s_texBackground, clamp(toRead, 0.0, 1.0));

	outgoing.rgb = clamp(outgoing.rgb * pow(2.0, u_joinGrade.x), 0.0, 1.0);
	outgoing.r = clamp(outgoing.r * (1.0 + u_joinGrade.y * 0.1), 0.0, 1.0);
	outgoing.b = clamp(outgoing.b * (1.0 - u_joinGrade.y * 0.1), 0.0, 1.0);
	incoming.rgb = clamp(incoming.rgb * pow(2.0, u_joinGrade.z), 0.0, 1.0);
	incoming.r = clamp(incoming.r * (1.0 + u_joinGrade.w * 0.1), 0.0, 1.0);
	incoming.b = clamp(incoming.b * (1.0 - u_joinGrade.w * 0.1), 0.0, 1.0);
	vec4 joined = mix(outgoing, incoming, amount);
	joined.rgb = mix(joined.rgb, u_joinColor.rgb, flash);
	joined.a = mix(joined.a, 1.0, flash);
	gl_FragColor = joined;
}
