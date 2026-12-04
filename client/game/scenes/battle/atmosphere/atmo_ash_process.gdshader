// How ash MOVES (AtmosphereAsh): a flake does not fall like rain, it drifts. The model is the snow shader's — a
// terminal fall SPEED that is set rather than accumulated, so nothing can hang in the air — with three differences that
// make ash read as burnt scraps and not as snow:
//   * it is much lighter: the fall speed varies with the flake's own size and each flake has its own lag behind the wind;
//   * it tumbles — a slow roll about the view axis (CUSTOM.x) that the draw shader also uses to flip the flake over;
//   * the wind is the shared global `atmosphere_wind`, so the ash leans the way the flames, the smoke and the cloud
//     deck do, and swells in the same gusts.
// Particles are born anywhere in a box that covers the map and is pushed upwind by the distance the wind carries a flake
// in its life, so the density is the same at the upwind edge as at the downwind one.
//
// `COLLIDED` is set by the particle heightfield (a collider that sees the map's roofs from above): a flake that is
// beneath a roof, a bridge deck or a tree crown is killed, so ash never falls visibly through a solid.
//
// CUSTOM = (roll, age 0..1, atlas frame, size seed); COLOR.a = lifetime fade; USERDATA1 = (flutter phase, flutter rate,
// spin, lag).
shader_type particles;

global uniform vec4 atmosphere_wind;

uniform vec3 box_center = vec3(0.0);
uniform vec3 box_size = vec3(120.0, 18.0, 120.0);
// Terminal fall speed of an average flake, m/s.
uniform float fall_speed = 1.1;
// How far a flake rocks across its fall, m/s, and how fast.
uniform float flutter = 0.55;
uniform float flutter_rate_min = 0.9;
uniform float flutter_rate_max = 2.4;
// The size range of a flake, metres across (before the draw shader's tumble).
uniform float size_min = 0.07;
uniform float size_max = 0.20;
uniform float fade_from = 0.88;
// Developer diagnostic (environment variable atmosphere_debug_collision=1): a flake the heightfield kills turns red and stays instead.
uniform bool debug_collision = false;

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
	float x = rand_from_seed(seed) - 0.5;
	float y = rand_from_seed(seed) - 0.5;
	float z = rand_from_seed(seed) - 0.5;
	float size_seed = rand_from_seed(seed);
	float frame = floor(rand_from_seed(seed) * 16.0);
	float roll = rand_from_seed(seed) * TAU;
	TRANSFORM = mat4(1.0);
	TRANSFORM[3].xyz = box_center + vec3(x, y, z) * box_size;
	float size = mix(size_min, size_max, size_seed * size_seed);
	TRANSFORM[0] = vec4(size, 0.0, 0.0, 0.0);
	TRANSFORM[1] = vec4(0.0, size, 0.0, 0.0);
	TRANSFORM[2] = vec4(0.0, 0.0, size, 0.0);
	CUSTOM = vec4(roll, 0.0, frame, size_seed);
	USERDATA1 = vec4(rand_from_seed(seed) * TAU,
		mix(flutter_rate_min, flutter_rate_max, rand_from_seed(seed)),
		(rand_from_seed(seed) - 0.5) * 2.0,
		0.55 + 0.45 * rand_from_seed(seed));
	VELOCITY = vec3(0.0);
	COLOR = vec4(1.0);
}

void process() {
	CUSTOM.y = clamp(CUSTOM.y + DELTA / max(LIFETIME, 0.001), 0.0, 1.0);
	vec3 w = vec3(atmosphere_wind.x, 0.0, atmosphere_wind.z);
	float gust = atmosphere_wind.w;
	float size_seed = CUSTOM.w;

	// Big flakes fall faster than small ones; every flake lags the wind by its own amount.
	float fall = fall_speed * (0.65 + 0.7 * size_seed);
	float lag = USERDATA1.w;
	vec3 wind_flat = w;
	float wind_len = length(wind_flat);
	vec3 across = wind_len > 0.001 ? vec3(-wind_flat.z, 0.0, wind_flat.x) / wind_len : vec3(1.0, 0.0, 0.0);
	float rock = sin(TIME * USERDATA1.y + USERDATA1.x) * flutter * (1.0 + 0.6 * gust);
	// A slow eddy keyed to the flake's place, so neighbours do not move as one.
	vec3 p = TRANSFORM[3].xyz * 0.09;
	vec3 eddy = vec3(sin(p.z * 3.1 + TIME * 0.31), 0.0, cos(p.x * 2.7 - TIME * 0.27)) * 0.35 * (0.5 + gust);

	VELOCITY = vec3(0.0, -fall, 0.0) + wind_flat * lag * (0.9 + 0.5 * gust) + across * rock + eddy;
	// The roll advances at the flake's own rate.
	CUSTOM.x += USERDATA1.z * 2.6 * DELTA;
	// Faded in over its first moments too, so a flake born beneath a roof is gone before it has any opacity.
	COLOR.a = (1.0 - smoothstep(fade_from, 1.0, CUSTOM.y)) * smoothstep(0.0, 0.02, CUSTOM.y);

	// Killed by the heightfield: beneath a roof, a deck or a crown.
	if (COLLIDED) {
		if (debug_collision) {
			COLOR.rgb = vec3(1.0, 0.0, 0.0);
		} else {
			ACTIVE = false;
		}
	}
}
