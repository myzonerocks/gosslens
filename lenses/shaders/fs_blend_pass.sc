$input v_texcoord0

#include <bgfx_shader.sh>

SAMPLER2D(s_texColor, 0);
SAMPLER2D(s_texBackground, 1);
SAMPLER2D(s_texMask, 2);
SAMPLER2D(s_texStrands, 3);
SAMPLER2D(s_texSceneDepth, 4);
SAMPLER2D(s_texRegion, 5);

uniform vec4 u_blendParams;
// How the scene is placed by the camera filming it: .x zooms it by the focal
// length, .yz shift it so a horizon lands where the camera's own does.
uniform vec4 u_blendCamera;
// The light the scene itself carries: .xy is the direction a shadow falls in,
// .z how far it reaches, .w how dark it lands. A scene lit from the left
// throws its shadow to the right, which is what tells a cut-out from a
// subject standing in the picture.
uniform vec4 u_blendGround;
// The scene's own light on the subject standing in it: .xy the direction it
// falls from, .z how far the node lets it reach, .w the warmth it carries.
uniform vec4 u_blendRelight;
// The camera's own look this frame: .x how soft the scene should be drawn to
// match the footage, .y how much grain to carry, .z a seed that moves with
// the frame so the grain is not a fixed pattern.
uniform vec4 u_blendLook;
// How far the scene behind the subject is thrown back onto them, in .x.
uniform vec4 u_blendReflect;
// Where the subject stands in the scene's own depth, in .x, with .y set when
// the scene shipped a depth at all, and how shallow the scene is drawn in .z.
uniform vec4 u_blendDepth;
// Which way the scene smears and how far, from the footage's own motion.
uniform vec4 u_blendSmear;
// How far the scene's own colour is carried toward the footage's: .xyz is the
// difference between the two averages, .w how far the node asked to match.
uniform vec4 u_blendTone;
// How far the matte is trusted in .x, and what an untrusted one gives way to
// in .y: the backdrop whole when set, the camera's own frame when not.
uniform vec4 u_blendTrust;
// .x is set when the scene may only replace a named region of the frame,
// which s_texRegion carries, rather than everything the subject is not.
uniform vec4 u_blendRegion;
// Which person is keyed: .x the chosen one or -1 for all, .y how many are in
// frame. u_blendPeople holds where each of them stands.
uniform vec4 u_blendWho;
uniform vec4 u_blendPeople[4];

// The mask's red channel is the subject's confidence, and at a soft edge the
// camera pixel already mixes in whatever was behind it, so the subject's own
// colour is recovered first: C = a*F + (1-a)*B gives F = (C - (1-a)*B)/a, with
// B read outside the matte. u_blendParams.x scales the mask, .yz is one texel.
void main()
{
	vec4 frame = texture2D(s_texColor, v_texcoord0);
	vec2 scene_uv = (v_texcoord0 - vec2(0.5, 0.5)) * u_blendCamera.x + vec2(0.5, 0.5) + u_blendCamera.yz;
	vec2 scene_at = clamp(scene_uv, vec2(0.0, 0.0), vec2(1.0, 1.0));
	vec4 background = texture2D(s_texBackground, scene_at);
	if (u_blendLook.x > 0.0) {
		// Eight taps a step out, the step as wide as the footage is soft, so
		// a crisp scene stops out-resolving the camera it stands in.
		vec2 step_by = u_blendParams.yz * (1.0 + u_blendLook.x * 26.0);
		vec3 soft = vec3_splat(0.0);
		soft += texture2D(s_texBackground, clamp(scene_at + vec2(step_by.x, 0.0), vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
		soft += texture2D(s_texBackground, clamp(scene_at - vec2(step_by.x, 0.0), vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
		soft += texture2D(s_texBackground, clamp(scene_at + vec2(0.0, step_by.y), vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
		soft += texture2D(s_texBackground, clamp(scene_at - vec2(0.0, step_by.y), vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
		soft += texture2D(s_texBackground, clamp(scene_at + step_by, vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
		soft += texture2D(s_texBackground, clamp(scene_at - step_by, vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
		soft += texture2D(s_texBackground, clamp(scene_at + vec2(step_by.x, -step_by.y), vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
		soft += texture2D(s_texBackground, clamp(scene_at + vec2(-step_by.x, step_by.y), vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
		background.rgb = mix(background.rgb, soft * 0.125, clamp(u_blendLook.x, 0.0, 1.0));
	}
	if (u_blendDepth.y > 0.5 && u_blendDepth.z > 0.0) {
		// A lens wide open leaves everything but its subject soft: the scene
		// goes soft by how far its own depth is from where the subject stands.
		float scene_z = texture2D(s_texSceneDepth, scene_at).r;
		float away = abs(scene_z - u_blendDepth.x) * u_blendDepth.z;
		if (away > 0.01) {
			vec2 blur_by = u_blendParams.yz * (1.0 + away * 18.0);
			vec3 soft = vec3_splat(0.0);
			soft += texture2D(s_texBackground, clamp(scene_at + vec2(blur_by.x, 0.0), vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
			soft += texture2D(s_texBackground, clamp(scene_at - vec2(blur_by.x, 0.0), vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
			soft += texture2D(s_texBackground, clamp(scene_at + vec2(0.0, blur_by.y), vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
			soft += texture2D(s_texBackground, clamp(scene_at - vec2(0.0, blur_by.y), vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
			soft += texture2D(s_texBackground, clamp(scene_at + blur_by, vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
			soft += texture2D(s_texBackground, clamp(scene_at - blur_by, vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
			background.rgb = mix(background.rgb, soft / 6.0, clamp(away * 2.0, 0.0, 1.0));
		}
	}
	if (u_blendSmear.z > 0.0) {
		// The camera moved, so the scene it is filming moves with it: a line
		// of taps back along the way it went, which is what a shutter does.
		vec2 along = u_blendParams.yz * vec2(u_blendSmear.x, u_blendSmear.y) * (2.0 + u_blendSmear.z * 22.0);
		vec3 smeared = background.rgb;
		for (int step = 1; step <= 4; ++step) {
			smeared += texture2D(s_texBackground, clamp(scene_at - along * float(step), vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
		}
		background.rgb = mix(background.rgb, smeared * 0.2, clamp(u_blendSmear.z, 0.0, 1.0));
	}
	if (u_blendLook.y > 0.0) {
		// The footage's own grain, carried onto the scene so one side of the
		// join is not cleaner than the other.
		float noise = fract(sin(dot(v_texcoord0 + vec2(u_blendLook.z, u_blendLook.z), vec2(12.9898, 78.233))) * 43758.5453);
		background.rgb = clamp(background.rgb + (noise - 0.5) * u_blendLook.y * 0.25, 0.0, 1.0);
	}
	if (u_blendTone.w > 0.0) {
		// A room shot under another light is the wrong colour for this one:
		// the scene is carried toward the footage's own average.
		background.rgb = clamp(background.rgb + u_blendTone.xyz, 0.0, 1.0);
	}
	float mask = texture2D(s_texMask, v_texcoord0).r * u_blendParams.x;
	if (u_blendWho.x >= 0.0 && u_blendWho.y > 1.0) {
		// Several people in frame and only one of them keyed: a pixel belongs
		// to whoever it is nearest, measured against the line each person's
		// own body runs along rather than against one point in the middle of
		// them, so a tall figure beside a crouching one keeps its own head.
		int nearest = 0;
		float best = 1e9;
		for (int person = 0; person < 4; ++person) {
			if (float(person) >= u_blendWho.y) break;
			vec2 top = u_blendPeople[person].xy;
			vec2 bottom = u_blendPeople[person].zw;
			vec2 along = bottom - top;
			float span = max(dot(along, along), 1e-6);
			float travel = clamp(dot(v_texcoord0 - top, along) / span, 0.0, 1.0);
			float d = distance(v_texcoord0, top + along * travel);
			if (d < best) { best = d; nearest = person; }
		}
		if (float(nearest) != u_blendWho.x) mask = 0.0;
	}
	// .w says what this composite carries: 1 a strand matte, 2 a ground to
	// cast onto, 3 both. Hair the subject matte is too coarse to hold belongs
	// to the subject, so the two mattes are taken at whichever is more certain.
	bool has_strands = u_blendParams.w == 1.0 || u_blendParams.w == 3.0;
	bool grounds = u_blendParams.w >= 2.0;
	if (has_strands) {
		mask = max(mask, texture2D(s_texStrands, v_texcoord0).r * u_blendParams.x);
	}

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

	// A subject dropped onto a backdrop with nothing under it floats. The
	// shadow is the matte again, pushed down and softened, darkening the
	// background it falls on and nothing else.
	float grounded = 0.0;
	if (grounds) {
		vec2 texel = u_blendParams.yz;
		vec2 fall = vec2(u_blendGround.x, u_blendGround.y);
		float reach = max(u_blendGround.z, 0.5);
		for (int step = 1; step <= 6; ++step) {
			vec2 at = v_texcoord0 - fall * texel * float(step) * reach;
			grounded += texture2D(s_texMask, at).r;
		}
		grounded = clamp(grounded / 6.0 - mask, 0.0, 1.0);
	}
	if (u_blendRelight.z > 0.0) {
		// Brighter where the subject faces the scene's light, darker away
		// from it, and carrying a little of the light's own warmth.
		vec2 from_centre = v_texcoord0 - vec2(0.5, 0.5);
		float facing = dot(normalize(vec2(u_blendRelight.x, u_blendRelight.y) + vec2(1e-6, 0.0)), from_centre) * 2.0;
		float lit = clamp(1.0 + facing * u_blendRelight.z, 0.55, 1.6);
		subject = clamp(subject * lit, 0.0, 1.0);
		subject.r = clamp(subject.r + u_blendRelight.w * 0.12, 0.0, 1.0);
		subject.b = clamp(subject.b - u_blendRelight.w * 0.12, 0.0, 1.0);
	}
	if (u_blendReflect.x > 0.0 && mask > 0.02) {
		// The scene behind the subject, thrown back onto the side of them
		// facing it: the matte read wide says where the edge is and which way
		// it faces, and the scene is sampled out past that edge.
		vec2 wide = u_blendParams.yz * 7.0;
		float wl = texture2D(s_texMask, v_texcoord0 - vec2(wide.x, 0.0)).r * u_blendParams.x;
		float wr = texture2D(s_texMask, v_texcoord0 + vec2(wide.x, 0.0)).r * u_blendParams.x;
		float wu = texture2D(s_texMask, v_texcoord0 - vec2(0.0, wide.y)).r * u_blendParams.x;
		float wd = texture2D(s_texMask, v_texcoord0 + vec2(0.0, wide.y)).r * u_blendParams.x;
		float rim = clamp(mask - min(min(wl, wr), min(wu, wd)), 0.0, 1.0);
		if (rim > 0.0) {
			vec2 inward = vec2(wr - wl, wd - wu);
			float span = length(inward);
			if (span > 0.0001) {
				vec2 outward = -inward / span;
				vec3 around = texture2D(s_texBackground, clamp(scene_at + outward * wide * 2.0, vec2(0.0, 0.0), vec2(1.0, 1.0))).rgb;
				subject = clamp(subject + around * rim * u_blendReflect.x * 0.45, 0.0, 1.0);
			}
		}
	}
	vec3 under = background.rgb * (1.0 - grounded * u_blendGround.w);
	if (u_blendRegion.x > 0.5) {
		// Only a named part of the room gives way: a new sky behind the same
		// building, with the building left as the camera saw it.
		float region = texture2D(s_texRegion, v_texcoord0).r;
		under = mix(frame.rgb, under, clamp(region, 0.0, 1.0));
	}
	float shown = mask;
	if (u_blendDepth.y > 0.5) {
		// The scene has its own depth, so what stands nearer than the subject
		// covers them: a person walks behind the table rather than through it.
		float scene_depth = texture2D(s_texSceneDepth, scene_at).r;
		shown = mask * (1.0 - smoothstep(u_blendDepth.x - 0.03, u_blendDepth.x + 0.03, scene_depth));
	}
	vec3 blended = mix(under, subject, shown);
	// A matte is trusted by degrees, not at a line: as the reading falls the
	// composite gives way to what the document said it fails to.
	if (u_blendTrust.x < 1.0) {
		vec3 fallback = u_blendTrust.y > 0.5 ? background.rgb : frame.rgb;
		blended = mix(fallback, blended, clamp(u_blendTrust.x, 0.0, 1.0));
	}
	gl_FragColor = vec4(blended, frame.a);
}
