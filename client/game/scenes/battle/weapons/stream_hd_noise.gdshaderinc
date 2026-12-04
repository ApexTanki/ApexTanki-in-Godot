// The 3D noise volume of the HD stream layer (stream_hd.gd): firebird's flame and freeze's frost. No picture is read
// anywhere — `hd_volume` is a 32 x 32 x 32 seamless noise VOLUME the layer generates once, so a pixel of a puff asks
// for the density at its own point in 3D space (one texture tap), not for a texel of a flat sprite. The same tap in
// the vertex stage is what lumps the puff's geometry.

uniform sampler3D hd_volume : repeat_enable, filter_linear;

// Smooth 3D noise, 0..1, period 1 in p.
float hd_n3(vec3 p) {
	return textureLod(hd_volume, p, 0.0).r;
}

// Two octaves, 0..1: the cheap turbulence a flame pixel needs.
float hd_fbm3(vec3 p) {
	return 0.65 * hd_n3(p) + 0.35 * hd_n3(p * 2.37 + vec3(0.31, 0.57, 0.13));
}

float hd_hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}
