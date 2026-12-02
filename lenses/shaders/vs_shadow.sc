$input a_position, a_normal, a_texcoord0
$output v_normal, v_worldpos, v_texcoord0

#include <bgfx_shader.sh>

// The shadow-map vertex stage: the model's position through the light's
// orthographic view-projection, set as this view's transform, with the light
// space depth carried in v_worldpos.z for the fragment stage to store.
void main()
{
	vec4 clip = mul(u_modelViewProj, vec4(a_position, 1.0));
	gl_Position = clip;
	v_normal = a_normal;
	v_worldpos = vec3(clip.x, clip.y, clip.z / clip.w);
	v_texcoord0 = a_texcoord0;
}
