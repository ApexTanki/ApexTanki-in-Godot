// How snow MOVES — the process shader behind all three of WinterBlizzard's layers
// (docs/BATTLE_WEATHER_SPEC.md §2). `snow_particles.gdshader` is the other half: this decides where
// a flake goes, that one decides what it looks like.
//
// THIRD PASS, 2026-09-20, AT THE OWNER'S INSTRUCTION: "the snow is stuck in the air — take the
// falling system from autumn, but slightly faster, and add wind."
//
// [b]Why the snow hung.[/b] The two passes before this drove the blizzard from a
// `ParticleProcessMaterial`, whose `gravity` is an ACCELERATION and whose `turbulence_*` is a force
// that fights it. Tuned light enough to read as drifting snow rather than falling rain, the
// turbulence could cancel the downward pull outright, and flakes hovered. `autumn_leaves.gdshader`
// — the owner's own leaf shader, already in this folder — does not have that failure mode, because
// it SETS a velocity rather than accumulating one: `grav` there is a terminal fall SPEED, so a leaf
// falls at exactly that rate however much wind is blowing across it, and nothing can leave it
// hanging. This is that model, copied deliberately and closely, with the leaf-specific parts taken
// out and two snow-specific ones put in.
//
// [b]What is the same as autumn's[/b]: the box emitter and its `EMISSION_TRANSFORM` placement, the
// terminal-velocity `grav`, the per-particle `forward_speed` that oscillates on its own phase, the
// wind that swells between `wind_speed_min` and `wind_speed_max` on `wind_change`, the vortex
// around the emitter's Y axis, `vel_damping`, and the `fade_from` alpha ramp. Its three fixes are
// inherited with it — velocity in m/s rather than m/s-per-frame, the vortex centred on the emitter
// rather than the world origin, and the guarded `normalize()`.
//
// [b]What is different[/b]:
//   * [b]faster[/b], as asked: the field's `grav` is 1.9 m/s against a leaf's 0.8–1.1, and its wind
//     runs 1.5–4.5 m/s against a leaf's 0.4–2.6. A leaf hangs in the air on purpose; snow does not.
//   * [b]FLUTTER[/b], which is new and is most of "more snow feeling". A snowflake is a flat plate:
//     it does not fall in a line, it rocks from side to side across its own fall. Each flake gets
//     its own phase and its own rate, so the field shimmers rather than sliding.
//   * [b]no tumble.[/b] Autumn's `process()` spins the leaf's basis on three axes, which is right
//     for a leaf you see edge-on. These layers are billboards instead — the node's
//     `transform_align` faces them at the camera (and, for the field and the spindrift, along their
//     own velocity), so writing a rotation here would only be overwritten at draw time. `start()`
//     still randomises the basis, because `-TRANSFORM[2]` is what gives each flake its own
//     `forward_speed` direction, exactly as it does for a leaf.
shader_type particles;

uniform vec3 box_emit_size = vec3(40.0, 14.0, 40.0);
/// The random tilt the basis starts at, which is what varies each flake's own drift direction.
uniform float initial_rotation_xz = 0.6;
/// Where in its life a flake starts fading out, 0..1.
uniform float fade_from : hint_range(0.0, 1.0) = 0.85;

group_uniforms Speed;
/// A flake's own drift along its randomised axis, m/s. Small: the wind does the work.
uniform float forward_speed_min = 0.15;
uniform float forward_speed_max = 0.65;
uniform float vel_damping = 1.0;

group_uniforms Environment;
/// TERMINAL FALL SPEED in m/s, not an acceleration — the whole reason this model does not hang.
uniform vec3 grav = vec3(0.0, -1.9, 0.0);
uniform vec3 wind_direction = vec3(0.82, -0.12, -0.56);
uniform float wind_speed_min = 1.5;
uniform float wind_speed_max = 4.5;
/// How the wind swells, as two frequencies multiplied — the same shape autumn's wind has.
uniform vec2 wind_change = vec2(0.123, 0.456);
uniform vec2 vortex_force = vec2(0.05, 0.35);

group_uniforms Flutter;
/// How hard a flake rocks across its fall, m/s, and how fast, in radians per second. This is the
/// snow-specific part: set it to 0 and the field slides rather than shimmers.
uniform float flutter_strength = 0.55;
uniform float flutter_speed_min = 1.1;
uniform float flutter_speed_max = 2.6;

group_uniforms Gust;
/// 0..1, written every frame by WinterBlizzard's own gust curve. Scales the wind and the flutter
/// together, so a gust is felt across the whole field on the same frame.
uniform float gust : hint_range(0.0, 1.0) = 0.0;
uniform float gust_wind_gain = 0.85;
uniform float gust_flutter_gain = 0.5;

// Taken from the default particle process shader, by way of autumn_leaves.gdshader.
uint hash(uint x) {
	x = ((x >> uint(16)) ^ x) * uint(73244475);
	x = ((x >> uint(16)) ^ x) * uint(73244475);
	x = (x >> uint(16)) ^ x;
	return x;
}

float rand_from_seed(inout uint seed) {
	int k;
	int s = int(seed);
	if (s == 0) {
		s = 305420679;
	}
	k = s / 127773;
	s = 16807 * (s - k * 127773) - 2836 * k;
	if (s < 0) {
		s += 2147483647;
	}
	seed = uint(s);
	return float(seed % uint(65536)) / 65535.0;
}

mat3 rot_x_matrix(float angle) {
	float cx = cos(angle);
	float sx = sin(angle);
	return mat3(vec3(1.0, 0.0, 0.0), vec3(0.0, cx, -sx), vec3(0.0, sx, cx));
}

mat3 rot_y_matrix(float angle) {
	float cy = cos(angle);
	float sy = sin(angle);
	return mat3(vec3(cy, 0.0, sy), vec3(0.0, 1.0, 0.0), vec3(-sy, 0.0, cy));
}

mat3 rot_z_matrix(float angle) {
	float cz = cos(angle);
	float sz = sin(angle);
	return mat3(vec3(cz, -sz, 0.0), vec3(sz, cz, 0.0), vec3(0.0, 0.0, 1.0));
}

void start() {
	uint base_number = NUMBER;
	uint alt_seed = hash(base_number + uint(1) + RANDOM_SEED);

	if (RESTART_ROT_SCALE) {
		TRANSFORM[0].xyz = vec3(1.0, 0.0, 0.0);
		TRANSFORM[1].xyz = vec3(0.0, 1.0, 0.0);
		TRANSFORM[2].xyz = vec3(0.0, 0.0, 1.0);

		float angle_y = rand_from_seed(alt_seed) * TAU;
		float angle_x = (rand_from_seed(alt_seed) - 0.5) * 2.0 * initial_rotation_xz;
		float angle_z = (rand_from_seed(alt_seed) - 0.5) * 2.0 * initial_rotation_xz;
		mat3 rot = rot_y_matrix(angle_y) * rot_x_matrix(angle_x) * rot_z_matrix(angle_z);

		// The basis is never spun after this (see the header); it survives only so that
		// `-TRANSFORM[2]` gives this flake its own drift direction.
		TRANSFORM[0].xyz = rot * TRANSFORM[0].xyz;
		TRANSFORM[1].xyz = rot * TRANSFORM[1].xyz;
		TRANSFORM[2].xyz = rot * TRANSFORM[2].xyz;

		USERDATA1 = vec4(0.0);
		USERDATA1.x = 0.0;                                  // particle time
		USERDATA1.y = rand_from_seed(alt_seed);             // forward-speed phase offset
		USERDATA1.z = rand_from_seed(alt_seed) * TAU;       // flutter phase
		USERDATA1.w = flutter_speed_min
			+ (flutter_speed_max - flutter_speed_min) * rand_from_seed(alt_seed);  // flutter rate
	}

	if (RESTART_POSITION) {
		float x = (rand_from_seed(alt_seed) - 0.5) * box_emit_size.x;
		float y = (rand_from_seed(alt_seed) - 0.5) * box_emit_size.y;
		float z = (rand_from_seed(alt_seed) - 0.5) * box_emit_size.z;
		TRANSFORM[3].xyz = vec3(x, y, z);
		TRANSFORM = EMISSION_TRANSFORM * TRANSFORM;
	}

	if (RESTART_COLOR) {
		COLOR = vec4(1.0);
	}

	if (RESTART_VELOCITY) {
		VELOCITY = vec3(0.0);
	}
}

void process() {
	USERDATA1.x += DELTA;
	float particle_normalized_time = clamp(USERDATA1.x / LIFETIME, 0.0, 1.0);

	// The wind swells on its own two frequencies, then the gust scales the whole thing.
	float wind_var = ((sin(TIME * wind_change.x) * sin(TIME * wind_change.y)) + 1.0) * 0.5;
	float wind_speed = mix(wind_speed_min, wind_speed_max, wind_var) * (1.0 + gust_wind_gain * gust);

	// Each flake's own drift, on its own phase, so no two share a path.
	float forward_var = (sin(TIME + (USERDATA1.y * 10.0)) + 1.0) * 0.5;
	float forward_speed = mix(forward_speed_min, forward_speed_max, forward_var);

	vec3 vortex_dist = TRANSFORM[3].xyz - EMISSION_TRANSFORM[3].xyz;
	vortex_dist.y = 0.0;
	vec3 vortex_radial = length(vortex_dist) > 0.0001 ? normalize(vortex_dist) : vec3(0.0);
	vec3 vortex_tangent = cross(vec3(0.0, 1.0, 0.0), vortex_radial);

	vec3 wind = normalize(wind_direction);

	// The flutter rocks ACROSS the fall — across the wind and across the vertical — which is the
	// axis a falling plate actually rocks about. Guarded, because a purely vertical wind_direction
	// would make that cross product zero.
	vec3 flutter_axis = cross(vec3(0.0, 1.0, 0.0), wind);
	flutter_axis = length(flutter_axis) > 0.0001 ? normalize(flutter_axis) : vec3(1.0, 0.0, 0.0);
	float flutter = sin(TIME * USERDATA1.w + USERDATA1.z)
		* flutter_strength * (1.0 + gust_flutter_gain * gust);

	// A velocity, set rather than accumulated — see the header.
	VELOCITY = grav;
	VELOCITY += normalize(-TRANSFORM[2].xyz) * forward_speed;
	VELOCITY += wind * wind_speed;
	VELOCITY += flutter_axis * flutter;
	VELOCITY -= vortex_radial * vortex_force.x;
	VELOCITY += vortex_tangent * vortex_force.y;
	VELOCITY *= 1.0 - vel_damping * DELTA;

	// A flake fades in over its first moments as well as out over its last: one born beneath a roof is killed by the
	// collider below before it has any opacity to be seen with (and nothing pops into existence in mid-air).
	COLOR.a = (1.0 - smoothstep(fade_from, 1.0, particle_normalized_time)) * smoothstep(0.0, 0.015, particle_normalized_time);

	// A flake that meets a particle collider (the Halloween atmosphere's heightfield of the map's roofs, decks and
	// crowns) is gone: snow does not fall through a roof. No collider in the scene, no collision, no change.
	if (COLLIDED) {
		ACTIVE = false;
	}
}
