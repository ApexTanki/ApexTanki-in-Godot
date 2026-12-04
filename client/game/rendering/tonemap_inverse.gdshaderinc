// The frame's tone mapper, run backwards, for a surface whose colour is a PICTURE that must reach the screen 1:1 rather
// than a radiance (the CP point's sprite, control_point_sprite.gdshader). A verbatim copy of
// MapEnvironment.SKY_TONEMAP_SHADER_CODE (scenes/battle/map/map_environment.gd, where the sky uses it and where the
// measurements behind it are written down); tools/cp_progress_check.gd fails when the two texts differ below these
// leading comment lines. The includer sets tonemap_curve / tonemap_white / tonemap_exposure from GraphicsSettings.
uniform int tonemap_curve : hint_range(0, 2) = 2;
uniform float tonemap_white = 1.0;
uniform float tonemap_exposure = 1.0;

// Godot's TONE_MAPPER_FILMIC, with its exposure_bias of 2.0 baked into A and B exactly as the
// engine's own tonemap.glsl does: A = 0.22 * bias^2, B = 0.30 * bias.
const float TM_A = 0.88;
const float TM_B = 0.6;
const float TM_C = 0.10;
const float TM_D = 0.20;
const float TM_E = 0.01;
const float TM_F = 0.30;

float filmic_shoulder(float v) {
	return (v * (TM_A * v + TM_C * TM_B) + TM_D * TM_E) / (v * (TM_A * v + TM_B) + TM_D * TM_F) - TM_E / TM_F;
}

// The x whose tone-mapped value filmic_shoulder(x) / filmic_shoulder(white) is y. Substituting g for
// the rational quadratic's own value turns that into A(1-g)x^2 + B(C-g)x + D(E-gF) = 0; g < 1 keeps
// the leading coefficient positive and D(E-gF) negative, so the roots straddle zero and the + root
// is the one wanted. The clamp caps y at the brightest the curve can reach (y = 0 returns 0).
float filmic_inverse(float y) {
	float g = min(max(y, 0.0) * filmic_shoulder(tonemap_white) + TM_E / TM_F, 0.999);
	float qa = TM_A * (1.0 - g);
	float qb = TM_B * (TM_C - g);
	float qc = TM_D * (TM_E - g * TM_F);
	return (-qb + sqrt(max(qb * qb - 4.0 * qa * qc, 0.0))) / (2.0 * qa);
}

// Godot's TONE_MAPPER_ACES: the BakingLab fit, exposure_bias 1.8 baked into the input matrix.
const float ACES_A = 0.0245786;
const float ACES_B = 0.000090537;
const float ACES_C = 0.983729;
const float ACES_D = 0.432951;
const float ACES_E = 0.238081;
const float ACES_BIAS = 1.8;

float aces_rrt(float v) {
	return (v * (v + ACES_A) - ACES_B) / (v * (ACES_C * v + ACES_D) + ACES_E);
}

// (x(x+A) - B) / (x(Cx+D) + E) = y  ->  (1-yC)x^2 + (A-yD)x - (B+yE) = 0. y is capped just under
// the curve's own asymptote 1/C, where the leading coefficient would change sign.
float aces_rrt_inverse(float y) {
	float t = min(y, 1.0 / ACES_C - 0.001);
	float qa = 1.0 - t * ACES_C;
	float qb = ACES_A - t * ACES_D;
	float qc = -(ACES_B + t * ACES_E);
	return (-qb + sqrt(max(qb * qb - 4.0 * qa * qc, 0.0))) / (2.0 * qa);
}

vec3 aces_inverse(vec3 display) {
	// Undo the division by the tone-mapped white point, then the output matrix, then the curve,
	// then the input matrix (which carries the exposure bias, so its inverse removes that too).
	vec3 t = display * aces_rrt(tonemap_white * ACES_BIAS);
	vec3 u = vec3(
		dot(t, vec3(0.64303825, 0.31118675, 0.04577546)),
		dot(t, vec3(0.05926869, 0.93143649, 0.00929492)),
		dot(t, vec3(0.00596190, 0.06392902, 0.93011838)));
	vec3 v = vec3(aces_rrt_inverse(u.r), aces_rrt_inverse(u.g), aces_rrt_inverse(u.b));
	return max(vec3(
		dot(v, vec3(0.98041165, -0.37543204, -0.04942405)),
		dot(v, vec3(-0.08168214, 0.64458417, -0.00734648)),
		dot(v, vec3(-0.02018713, -0.09024246, 0.66598515))), vec3(0.0));
}

// Godot multiplies by the exposure before the curve, so the inverse divides by it afterwards.
vec3 tonemap_inverse(vec3 display) {
	if (tonemap_curve == 2) {
		return aces_inverse(display) / tonemap_exposure;
	}
	if (tonemap_curve == 1) {
		return vec3(filmic_inverse(display.r), filmic_inverse(display.g), filmic_inverse(display.b)) / tonemap_exposure;
	}
	return display / tonemap_exposure;
}
