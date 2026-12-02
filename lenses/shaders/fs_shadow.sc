$input v_normal, v_worldpos, v_texcoord0

#include <bgfx_shader.sh>

// The shadow-map fragment stage: the light-space depth in the red channel of a
// float target, 0 at the light's near plane to 1 at its far plane.
void main()
{
	gl_FragColor = vec4(v_worldpos.z, 0.0, 0.0, 1.0);
}
