$input v_normal, v_worldpos, v_texcoord0

#include <bgfx_shader.sh>

uniform vec4 u_modelColor;
// A single directional light: u_light[0].xyz is the world direction it travels,
// u_light[0].w its intensity; u_light[1].rgb its color and u_light[1].w the
// ambient strength. u_light[2].rgb and u_light[3].rgb are the hemisphere sky and
// ground ambient tints the strength scales by the normal's up-component.
uniform vec4 u_light[4];
// The glTF material's PBR factors: u_material[0].rgb is the emissive color
// (self-illumination), u_material[0].w the metallic factor, u_material[1].x the
// roughness. Metallic scales a Blinn-Phong highlight whose tightness follows
// roughness and whose tint runs from white (dielectric) to the base color.
uniform vec4 u_material[2];
// The light's shadow map, when the lens asks for one: u_lightViewProj projects
// a world point into the map, u_shadow is (strength, depth bias, filter texel,
// the map's y flip for the backend), and s_shadow holds the light-space depth.
SAMPLER2D(s_shadow, 1);
uniform vec4 u_shadow;
uniform mat4 u_lightViewProj;

float shadowVisibility(vec3 worldpos)
{
	if (u_shadow.x <= 0.0) return 1.0;
	vec4 lp = mul(u_lightViewProj, vec4(worldpos, 1.0));
	vec2 suv = (lp.xy / lp.w) * vec2(0.5, u_shadow.w) + vec2(0.5, 0.5);
	float depth = lp.z / lp.w - u_shadow.y;
	if (suv.x < 0.0 || suv.x > 1.0 || suv.y < 0.0 || suv.y > 1.0) return 1.0;
	float lit = 0.0;
	for (int dy = -1; dy <= 1; ++dy) {
		for (int dx = -1; dx <= 1; ++dx) {
			float stored = texture2D(s_shadow, suv + vec2(float(dx), float(dy)) * u_shadow.z).r;
			lit += step(depth, stored);
		}
	}
	return mix(1.0, lit / 9.0, u_shadow.x);
}

void main()
{
	vec3 n = normalize(v_normal);
	vec3 l = normalize(-u_light[0].xyz);
	float ndl = max(dot(n, l), 0.0) * shadowVisibility(v_worldpos);
	float up = n.y * 0.5 + 0.5;
	vec3 ambient = u_light[1].w * mix(u_light[3].xyz, u_light[2].xyz, up);
	vec3 diffuse = u_modelColor.rgb * (ambient + u_light[1].rgb * (u_light[0].w * ndl));

	vec3 eye = mul(u_invView, vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 v = normalize(eye - v_worldpos);
	vec3 h = normalize(l + v);
	float ndh = max(dot(n, h), 0.0);
	float shininess = mix(8.0, 128.0, 1.0 - u_material[1].x);
	float spec = pow(ndh, shininess) * u_material[0].w * u_light[0].w * ndl;
	vec3 specColor = mix(vec3_splat(1.0), u_modelColor.rgb, u_material[0].w) * u_light[1].rgb;

	vec3 color = diffuse + specColor * spec + u_material[0].rgb;
	gl_FragColor = vec4(color, u_modelColor.a);
}
