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
// Image-based lighting from the lens's environment image: u_sh holds nine
// spherical-harmonic irradiance coefficients per channel (c0..c8 for r, g, b
// packed across seven vec4), s_env the equirect's mip chain, u_env (strength,
// mip count, 0, 0). A zero strength leaves the hemisphere ambient in charge.
SAMPLER2D(s_env, 2);
uniform vec4 u_sh[7];
uniform vec4 u_env;

#define LIT_PI 3.14159265

float shCoef(int i)
{
	int v = i / 4;
	int k = i - v * 4;
	vec4 q = u_sh[0];
	if (v == 1) q = u_sh[1];
	if (v == 2) q = u_sh[2];
	if (v == 3) q = u_sh[3];
	if (v == 4) q = u_sh[4];
	if (v == 5) q = u_sh[5];
	if (v == 6) q = u_sh[6];
	if (k == 0) return q.x;
	if (k == 1) return q.y;
	if (k == 2) return q.z;
	return q.w;
}

// Irradiance in direction n from the nine coefficients of one channel, the
// cosine lobe already folded into them on the CPU.
float shIrradiance(int ch, vec3 n)
{
	int b = ch * 9;
	return max(0.0,
		shCoef(b + 0) * 0.282095
		+ shCoef(b + 1) * 0.488603 * n.y
		+ shCoef(b + 2) * 0.488603 * n.z
		+ shCoef(b + 3) * 0.488603 * n.x
		+ shCoef(b + 4) * 1.092548 * n.x * n.y
		+ shCoef(b + 5) * 1.092548 * n.y * n.z
		+ shCoef(b + 6) * 0.315392 * (3.0 * n.z * n.z - 1.0)
		+ shCoef(b + 7) * 1.092548 * n.x * n.z
		+ shCoef(b + 8) * 0.546274 * (n.x * n.x - n.y * n.y));
}

vec2 equirectUv(vec3 d)
{
	float lon = atan2(d.x, -d.z) / (2.0 * LIT_PI) + 0.5;
	float lat = acos(clamp(d.y, -1.0, 1.0)) / LIT_PI;
	return vec2(lon, lat);
}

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
	vec3 eye = mul(u_invView, vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 v = normalize(eye - v_worldpos);
	vec3 envSpec = vec3_splat(0.0);
	if (u_env.x > 0.0) {
		vec3 irradiance = vec3(shIrradiance(0, n), shIrradiance(1, n), shIrradiance(2, n));
		ambient = irradiance * u_env.x;
		vec3 refl = reflect(-v, n);
		float lod = u_material[1].x * max(u_env.y - 1.0, 0.0);
		vec3 envColor = texture2DLod(s_env, equirectUv(refl), lod).rgb * u_env.x;
		vec3 f0 = mix(vec3_splat(0.04), u_modelColor.rgb, u_material[0].w);
		float fres = pow(1.0 - max(dot(n, v), 0.0), 5.0);
		envSpec = envColor * (f0 + (vec3_splat(1.0) - f0) * fres) * (1.0 - u_material[1].x * 0.5);
	}
	vec3 diffuse = u_modelColor.rgb * (ambient + u_light[1].rgb * (u_light[0].w * ndl));
	vec3 h = normalize(l + v);
	float ndh = max(dot(n, h), 0.0);
	float shininess = mix(8.0, 128.0, 1.0 - u_material[1].x);
	float spec = pow(ndh, shininess) * u_material[0].w * u_light[0].w * ndl;
	vec3 specColor = mix(vec3_splat(1.0), u_modelColor.rgb, u_material[0].w) * u_light[1].rgb;

	vec3 color = diffuse + specColor * spec + envSpec + u_material[0].rgb;
	gl_FragColor = vec4(color, u_modelColor.a);
}
