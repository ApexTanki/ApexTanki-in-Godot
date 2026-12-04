// How the burning forest's three particle layers MOVE — one process shader, three roles (uniform `role`):
//   0  flame tongues  short-lived licks of flame rising off the crowns, billboarded sprites from the tongue atlas
//   1  embers         bright specks lifted by the heat and carried far downwind, a few of them miles off the fire
//   2  smoke          the plume: it rises with buoyancy that decays with age, widens, is sheared by a wind that
//                     strengthens with height, and thins out to nothing high above the fire
// Every particle is born ON one of the fire sources (the `fire_src` / `fire_dim` arrays, at most 48): positions are
// written in world space, so the nodes sit at the origin. The wind is the global `atmosphere_wind`, shared with the
// ash, the snow, the flame sheets and the cloud scroll.
//
// What the draw shaders read: CUSTOM = (roll, age 0..1, atlas frame, seed) and COLOR = (tint, alpha envelope);
// TRANSFORM's scale is the size of the sprite in metres.
shader_type particles;

global uniform vec4 atmosphere_wind;

uniform int role = 0;
uniform int source_count = 1;
// xyz = the foot of the source in metres, w = its blaze scale.
uniform vec4 fire_src[48];
// x = tree height m, y = crown radius m, z = unused, w = unused.
uniform vec4 fire_dim[48];
uniform float flame_scale = 1.0;
// Smoke only.
uniform float rise = 2.6;
uniform float spread = 1.0;
uniform float plume_height = 48.0;
uniform float opacity = 0.55;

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

void start() {
	uint seed = hash(NUMBER + uint(1) + RANDOM_SEED);
	int count = max(source_count, 1);
	int index = int(floor(rand_from_seed(seed) * float(count))) % count;
	vec4 src = fire_src[index];
	vec4 dim = fire_dim[index];
	float height = dim.x;
	float radius = dim.y;
	float blaze = src.w * flame_scale;
	float angle = rand_from_seed(seed) * TAU;
	float disc = sqrt(rand_from_seed(seed));
	float r1 = rand_from_seed(seed);
	float r2 = rand_from_seed(seed);
	float r3 = rand_from_seed(seed);
	float r4 = rand_from_seed(seed);

	TRANSFORM = mat4(1.0);
	VELOCITY = vec3(0.0);
	COLOR = vec4(1.0);
	CUSTOM = vec4(0.0);
	USERDATA1 = vec4(0.0);

	if (role == 0) {
		// A flame tongue: born in the crown volume, 18 % to 70 % of the way up the tree.
		vec3 offset = vec3(cos(angle), 0.0, sin(angle)) * radius * 0.8 * disc;
		TRANSFORM[3].xyz = src.xyz + offset + vec3(0.0, height * mix(0.16, 0.66, r1), 0.0);
		float size = height * mix(0.42, 0.86, r2) * blaze;
		USERDATA1 = vec4(size, r3, r4, float(index));
		CUSTOM = vec4(0.0, 0.0, floor(r3 * 16.0), r4);
		VELOCITY = vec3(0.0, mix(1.2, 2.8, r2), 0.0);
	} else if (role == 1) {
		// An ember: born higher up, small, fast.
		vec3 offset = vec3(cos(angle), 0.0, sin(angle)) * radius * 0.9 * disc;
		TRANSFORM[3].xyz = src.xyz + offset + vec3(0.0, height * mix(0.35, 0.95, r1), 0.0);
		float size = mix(0.08, 0.22, r2) * (0.8 + 0.4 * blaze);
		USERDATA1 = vec4(size, r3, r4, float(index));
		CUSTOM = vec4(0.0, 0.0, 0.0, r4);
		VELOCITY = vec3((r3 - 0.5) * 1.2, mix(1.6, 4.2, r1), (r2 - 0.5) * 1.2);
	} else {
		// A puff of smoke: born at the top of the crown, big enough to overlap the next.
		vec3 offset = vec3(cos(angle), 0.0, sin(angle)) * radius * 0.55 * disc;
		TRANSFORM[3].xyz = src.xyz + offset + vec3(0.0, height * mix(0.72, 1.0, r1), 0.0);
		float size0 = mix(1.8, 3.0, r2) * (0.7 + 0.3 * blaze) * spread;
		float size1 = mix(9.0, 16.0, r3) * (0.7 + 0.3 * blaze) * spread;
		USERDATA1 = vec4(size0, size1, (r4 - 0.5) * 0.7, float(index));
		CUSTOM = vec4(r1 * TAU, 0.0, floor(r2 * 16.0), r4);
		VELOCITY = vec3(0.0, rise * mix(0.8, 1.2, r3), 0.0);
	}
}

void process() {
	float age = clamp(CUSTOM.y + DELTA / max(LIFETIME, 0.001), 0.0, 1.0);
	CUSTOM.y = age;
	vec3 w = vec3(atmosphere_wind.x, 0.0, atmosphere_wind.z);
	float gust = atmosphere_wind.w;
	vec3 position = TRANSFORM[3].xyz;
	float seed = CUSTOM.w;

	if (role == 0) {
		// Flame tongue: rises quickly at first, flutters, leans downwind more the older it is.
		float flutter = sin(TIME * (5.0 + seed * 4.0) + seed * 40.0);
		VELOCITY = vec3(flutter * 0.35, mix(2.8, 0.9, age), cos(TIME * (4.0 + seed * 3.0) + seed * 17.0) * 0.3)
			+ w * (0.25 + 0.75 * age) * (0.6 + 0.5 * gust);
		float size = USERDATA1.x * (0.55 + 0.55 * sin(age * 3.14159 * 0.9 + 0.35));
		TRANSFORM[0] = vec4(size * 0.62, 0.0, 0.0, 0.0);
		TRANSFORM[1] = vec4(0.0, size, 0.0, 0.0);
		TRANSFORM[2] = vec4(0.0, 0.0, size, 0.0);
		COLOR = vec4(1.0, 1.0, 1.0, smoothstep(0.0, 0.10, age) * (1.0 - smoothstep(0.60, 1.0, age)));
	} else if (role == 1) {
		// Ember: lifted by the heat, then carried by the wind — the longer it lives the more the wind owns it.
		float t = TIME * 1.7 + USERDATA1.z * 50.0;
		vec3 curl = vec3(sin(t + position.y * 0.9), 0.0, cos(t * 0.83 + position.x * 0.7)) * 0.55;
		VELOCITY = vec3(0.0, mix(3.0, 0.4, age) * (0.6 + 0.8 * USERDATA1.y), 0.0)
			+ w * (0.5 + 1.6 * age) * (0.7 + 0.5 * gust) + curl;
		float size = USERDATA1.x * (1.0 - smoothstep(0.55, 1.0, age));
		TRANSFORM[0] = vec4(size, 0.0, 0.0, 0.0);
		TRANSFORM[1] = vec4(0.0, size, 0.0, 0.0);
		TRANSFORM[2] = vec4(0.0, 0.0, size, 0.0);
		float twinkle = 0.65 + 0.35 * sin(TIME * (14.0 + seed * 10.0) + seed * 60.0);
		COLOR = vec4(age, twinkle, 1.0, smoothstep(0.0, 0.05, age) * (1.0 - smoothstep(0.7, 1.0, age)));
	} else {
		// Smoke: buoyancy fades with age; the wind grows with height above the fire (shear).
		vec4 src = fire_src[clamp(int(USERDATA1.w), 0, 47)];
		float above = max(position.y - src.y, 0.0);
		float shear = clamp(0.16 + above / 20.0, 0.16, 1.45);
		vec3 q = position * 0.11 + vec3(0.0, TIME * 0.16, 0.0);
		vec3 curl = vec3(sin(q.y * 2.3 + q.z * 1.7 + seed * 6.0), 0.0, cos(q.x * 2.1 + q.y * 1.9 + seed * 4.0))
			* (0.35 + 0.5 * age) * spread;
		VELOCITY = vec3(0.0, rise * mix(1.0, 0.30, age) * (0.8 + 0.4 * seed), 0.0)
			+ w * shear * (0.85 + 0.3 * seed) * (0.85 + 0.35 * gust) + curl;
		float grow = 1.0 - pow(1.0 - age, 2.2);
		float size = mix(USERDATA1.x, USERDATA1.y, grow);
		TRANSFORM[0] = vec4(size, 0.0, 0.0, 0.0);
		TRANSFORM[1] = vec4(0.0, size, 0.0, 0.0);
		TRANSFORM[2] = vec4(0.0, 0.0, size, 0.0);
		// The roll in CUSTOM.x advances slowly; the draw shader uses it to turn the billboard.
		CUSTOM.x += USERDATA1.z * DELTA;
		// Born glowing from the fire below, cooling to soot; fades in fast, out slowly, dies out by the plume's top.
		// The fire lights the foot of the plume: strong at the crown, gone some twenty metres up.
		float glow = exp(-above / 9.0) * (1.0 - smoothstep(0.0, 0.40, age));
		float envelope = smoothstep(0.0, 0.07, age) * (1.0 - smoothstep(0.42, 1.0, age));
		COLOR = vec4(glow, above / max(plume_height, 1.0), 0.0, envelope * opacity);
	}
}
