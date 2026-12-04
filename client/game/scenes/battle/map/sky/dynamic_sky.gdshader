shader_type sky;
// The owner's new realtime sky (SourceCode.zip, shader/main.gdshader), installed 2026-10-03.
//
// Everything that makes it a sky is theirs: the day / sunset / night gradients, the two scrolling
// cloud layers with their cheap parallax, the sun and moon discs, the star field. What differs from
// the file as delivered, and why (each was a visible fault once a real clock drove it):
//   * The day / twilight / night WEIGHTS come from the script (day_weight, night_weight), not from
//     LIGHT0_DIRECTION.y in here. DynamicSky.gd needs the very same numbers to light the map, and one
//     owner for them cannot drift. They are also remapped: the original blended to full day colour
//     only with the sun at the zenith, which a 35 degree battle sun never reaches.
//   * Clouds and stars take the time of day. The original painted the same grey clouds at midnight;
//     here they are lit by the sun's colour and go dark at night.
//   * The samplers are repeat_enable + mipmapped. Without it everything outside uv 0..1 was clamped
//     into streaks, and the cloud layers shimmered towards the horizon.
//   * Cloud drift is two uniform offsets written by the script, not TIME: TIME rolls over every 3600
//     seconds and the whole cloud deck jumped when it did.
//   * The star projection divided by (1 - |t| * 0.05), which is zero near the horizon and flips sign
//     below it; stars use a stereographic fold of the dome instead (no singularity).
//   * clamp(0.0, 1.0, x) calls, whose arguments were in the wrong order, are plain min() / clamp().

group_uniforms Sky;
uniform vec4 sky_day : source_color = vec4(0.06, 0.31, 0.80, 1.0);
uniform vec4 horizon_day : source_color = vec4(0.56, 0.77, 0.96, 1.0);
uniform vec4 horizon_sunset : source_color = vec4(0.9, 0.4, 0.1, 1.0);
uniform vec4 sky_sunset : source_color = vec4(0.15, 0.2, 0.4, 1.0);
uniform vec4 horizon_night : source_color = vec4(0.1, 0.15, 0.2, 1.0);
uniform vec4 sky_night : source_color = vec4(0.05, 0.10, 0.15, 1.0);
uniform float horizon_exponent = 3.0;
// How strongly the horizon warms on the side the low sun is on, at dawn and dusk.
uniform float sunset_glow : hint_range(0.0, 2.0, 0.05) = 0.8;
// Scales the finished sky into the radiance the frame's tone mapper expects.
uniform float sky_exposure : hint_range(0.0, 4.0, 0.01) = 0.6;

// Written every frame by DynamicSky from the sun's elevation: the share of the sky that is day, and
// the share that is night. Whatever is left is twilight.
group_uniforms Time;
uniform float day_weight : hint_range(0.0, 1.0, 0.01) = 1.0;
uniform float night_weight : hint_range(0.0, 1.0, 0.01) = 0.0;

group_uniforms Clouds;
uniform sampler2D cloud_tex_01 : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D cloud_tex_02 : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 cloud_color : source_color = vec4(0.8, 0.8, 0.8, 1.0);
uniform vec2 cloud_tiling = vec2(1.0);
// Drift of the two layers, already wrapped to one texture period by the script.
uniform vec2 wind_offset_1 = vec2(0.0);
uniform vec2 wind_offset_2 = vec2(0.0);
uniform float cloud_density : hint_range(0.0, 5.0, 0.1) = 0.7;
uniform float cloud_depth = 2.0;
uniform float cloud_shape_exponent = 2.0;
uniform float cloud_occlude_exponent = 1.0;
// The Skybox row's levels (DynamicSky.QUALITY_TIERS): Low draws no clouds at all, Medium draws both layers
// flat, High adds the parallax step (the clouds get depth), Ultra adds the sun's silver lining on cloud edges.
uniform bool cloud_enabled = true;
uniform bool cloud_parallax = true;
uniform float cloud_silver : hint_range(0.0, 2.0, 0.05) = 0.0;
// Ultra only: a third, finer tap that frays the cloud edges (cauliflower instead of smooth lobes).
uniform float cloud_detail : hint_range(0.0, 1.0, 0.05) = 0.0;

group_uniforms Stars;
uniform sampler2D night_noise_01 : filter_linear_mipmap, repeat_enable;
uniform sampler2D night_noise_02 : filter_linear_mipmap, repeat_enable;
uniform float star_tiling = 6.0;
uniform float star_threshold : hint_range(0.5, 0.999, 0.001) = 0.9;

group_uniforms Sun;
uniform float sun_scale = 0.05;
uniform float sun_strength = 15.0;
uniform vec4 sun_color : source_color = vec4(1.0, 0.9, 0.0, 1.0);

group_uniforms Moon;
uniform float moon_scale = 0.03;
uniform float moon_strength = 15.0;
uniform vec4 moon_color : source_color = vec4(0.5, 0.55, 0.7, 1.0);

float get_cloud_height(sampler2D tex, vec2 uv) {
	float height = texture(tex, uv).r;
	float density = max(cloud_density, 0.001);
	height = clamp((height - (1.0 - density)) / density, 0.0, 1.0);
	return pow(height, cloud_shape_exponent);
}

void sky() {
	vec3 sun_dir = LIGHT0_DIRECTION;
	float night_w = clamp(night_weight, 0.0, 1.0);
	float day_w = clamp(day_weight, 0.0, 1.0 - night_w);
	float twilight_w = clamp(1.0 - day_w - night_w, 0.0, 1.0);

	// --- Clouds: two noise layers on a plane one unit overhead --------------------------------------
	float cloud_value = 0.0;
	if (cloud_enabled && EYEDIR.y > 0.002) {
		float t = 1.0 / EYEDIR.y;
		vec2 base_uv = EYEDIR.xz * t * cloud_tiling * 0.2;
		vec2 uv1 = base_uv + wind_offset_1;
		vec2 uv2 = base_uv + wind_offset_2;
		float height1 = get_cloud_height(cloud_tex_01, uv1);
		float height2 = get_cloud_height(cloud_tex_02, uv2);
		if (cloud_parallax) {
			uv1 += EYEDIR.xz * height1 * cloud_depth * 0.1;
			uv2 += EYEDIR.xz * height2 * cloud_depth * 0.1;
			height1 = get_cloud_height(cloud_tex_01, uv1);
			height2 = get_cloud_height(cloud_tex_02, uv2);
		}
		cloud_value = min(height1, height1 * height2);
		if (cloud_detail > 0.0) {
			float fine = texture(cloud_tex_02, uv1 * 4.3 + vec2(0.37)).r;
			cloud_value = clamp(cloud_value * mix(1.0, 0.4 + fine * 1.2, cloud_detail), 0.0, 1.0);
		}
		cloud_value *= smoothstep(0.0, 0.2, EYEDIR.y);
	}

	// --- Stars ---------------------------------------------------------------------------------------
	// Stereographic fold of the dome: smooth over the whole upper hemisphere, nothing divides by zero.
	// At full daylight both contributions are multiplied by zero. This uniform branch also
	// avoids the two night texture reads when generating the sky's reflection cubemap.
	float night_noise = 0.0;
	float stars = 0.0;
	if (night_w > 0.0) {
		vec3 dome = vec3(EYEDIR.x, abs(EYEDIR.y), EYEDIR.z);
		vec2 star_uv = dome.xz / (1.0 + dome.y) * star_tiling;
		night_noise = texture(night_noise_02, star_uv * 0.35).r;
		stars = smoothstep(star_threshold, star_threshold + 0.05, texture(night_noise_01, star_uv).r);
		stars *= smoothstep(0.0, 0.25, EYEDIR.y);
		stars = clamp(stars - cloud_value * 2.0, 0.0, 1.0) * night_w;
	}

	// --- Gradients ------------------------------------------------------------------------------------
	vec3 horizon_color = day_w * horizon_day.rgb + twilight_w * horizon_sunset.rgb + night_w * horizon_night.rgb;
	vec3 sky_night_mix = sky_night.rgb * (night_noise * 0.5 + 0.5);
	vec3 sky_color = day_w * sky_day.rgb + twilight_w * sky_sunset.rgb + night_w * sky_night_mix;

	// The horizon warms on the side of the sky the low sun is on.
	if (twilight_w > 0.0) {
		vec2 ground_dir = normalize(EYEDIR.xz + vec2(0.00001));
		vec2 sun_ground = normalize(sun_dir.xz + vec2(0.00001));
		float toward_sun = pow(max(dot(ground_dir, sun_ground), 0.0), 3.0);
		float horizon_band = pow(1.0 - abs(EYEDIR.y), 6.0);
		horizon_color += horizon_sunset.rgb * toward_sun * horizon_band * twilight_w * sunset_glow;
	}

	vec3 sky = mix(sky_color, horizon_color, pow(1.0 - abs(EYEDIR.y), horizon_exponent));

	// --- Cloud lighting: the sun's colour, so a cloud goes orange at dusk and dark at night -------------
	vec3 cloud_lit = cloud_color.rgb * day_w
		+ mix(cloud_color.rgb, horizon_sunset.rgb * 1.3, 0.65) * twilight_w
		+ cloud_color.rgb * vec3(0.05, 0.06, 0.09) * night_w;
	cloud_lit *= mix(1.0, 0.6, smoothstep(0.45, 1.0, cloud_value));
	// Ultra: the sun lights the thin edges of the clouds it stands behind.
	if (cloud_silver != 0.0 && day_w + twilight_w > 0.0) {
		float edge = cloud_value * (1.0 - cloud_value) * 4.0;
		cloud_lit += sun_color.rgb * pow(max(dot(EYEDIR, sun_dir), 0.0), 6.0) * edge * cloud_silver * (day_w + twilight_w);
	}
	sky = mix(sky, cloud_lit, pow(cloud_value, 0.8));

	sky += stars + night_noise * 0.01 * night_w;

	// Under the horizon the sky settles from the haze colour down to half the zenith's. (The original also
	// blended this haze, overshooting, into every angle ABOVE the horizon with weight (1 - y)^2 — which is
	// what made the sky a player actually looks at, 5 to 30 degrees up, read as pale haze.)
	if (EYEDIR.y < 0.0) {
		sky = mix(sky_color * 0.5, horizon_color, EYEDIR.y + 1.0);
	}

	// --- Sun and moon (the moon is always opposite the sun) ---------------------------------------------
	float cloud_cover = pow(cloud_value, cloud_occlude_exponent);
	float sun_distance = clamp(1.0 - distance(EYEDIR, sun_dir) - cloud_cover, 0.0, 1.0);
	float sun_disc = smoothstep(1.0 - sun_scale, 1.0, sun_distance);
	float sun_halo = min(pow(sun_distance, 4.0) * 0.07, 1.0);
	vec3 sun = sun_color.rgb * sun_strength * max(sun_disc, sun_halo);

	vec3 moon = vec3(0.0);
	if (day_w < 1.0) {
		float moon_distance = clamp(1.0 - distance(EYEDIR, -sun_dir) - pow(cloud_value, cloud_occlude_exponent * 2.0), 0.0, 1.0);
		float moon_disc = smoothstep(1.0 - moon_scale, 1.0, moon_distance);
		float moon_halo = min(pow(moon_distance, 8.0) * 0.07, 1.0);
		moon = moon_color.rgb * moon_strength * max(moon_disc, moon_halo);
	}

	// The sun's halo is the pre-dawn glow only while it is not far under the horizon, and the moon's
	// does not hang in the daytime sky.
	float above_ground = clamp(pow(EYEDIR.y + 1.0, 16.0), 0.0, 1.0);
	sky += sun * above_ground * (1.0 - night_w * 0.85);
	sky += moon * above_ground * (1.0 - day_w);

	COLOR = sky * sky_exposure;
}
