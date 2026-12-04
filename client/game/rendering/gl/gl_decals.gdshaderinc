// The Decal nodes on OpenGL 3.3 Core, which the Compatibility renderer does not draw (rendering/gl/gl_decals.gd writes
// the globals below every frame; rendering/gl/README.md "Decals"). A surface that receives decals mixes them into its
// albedo the way Vulkan's Mobile renderer does: gl_decals_over() at the end of its fragment(). Compiled for that renderer
// alone (CURRENT_RENDERER), never on Vulkan.
//
// No cull mask is tested: a per-node layer would need an instance uniform, which a map's thousands of props cannot all
// hold (the global buffer has 4096 entries), and the surfaces that include this — the map's props (GlLitMaterials) — are
// what every decal of the game is meant for.
//
// The cell grid (2026-10-23, CLIENT_OPTIMIZATION_REPORT.md): every lit pixel used to test every decal in view - a big
// map's 30 to 40 drop zones, three float fetches each, in every pixel of every prop and of the ground. gl_decals.gd now
// also writes a grid over the decals' ground footprint (GlDecals.GRID x GRID cells over the union of their boxes' x/z
// extents) listing, per cell, the decals whose box can reach into it, nearest first like the decals themselves. A pixel
// looks up its cell and mixes only those: the same decals in the same order as the full loop, which skips every other
// one at its bounds test anyway - so the picture is the same, bit for bit. When the lists do not fit (GlDecals.INDEX_ROWS)
// the header says so and the full loop runs, as before.
#ifndef GL_DECALS_INCLUDED
#define GL_DECALS_INCLUDED
#include "res://rendering/gl/gl_encoding.gdshaderinc"
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
global uniform sampler2D arena_gl_decal_data;
global uniform sampler2DArray arena_gl_decal_textures : filter_linear_mipmap;
global uniform int arena_gl_decal_count;

// The data texture's layout (gl_decals.gd keeps the same numbers): row 0 the decals, DATA_TEXELS a decal; row 1 texel 0
// the grid header (origin x, origin z, cells per metre in x and in z; 0 cells per metre = no grid); rows 2.. the cell
// table, one texel a cell (first index, count); after it the index lists, four decal indices a texel.
#define GL_DECAL_DATA_WIDTH 384
#define GL_DECAL_GRID 32
#define GL_DECAL_CELL_ROW 2
#define GL_DECAL_INDEX_ROW 5

// [param base] with decal [param i] mixed in, as scene_forward_mobile.glsl mixes one (Godot 4.7.2): the point in the
// decal's box, the fades above and below its plane, the fade by the angle to its up axis, the texel decoded from sRGB
// times the modulate, mixed by its alpha times the albedo mix; the texture's derivatives from the world position's, as
// the engine simulates them.
vec3 gl_decal_mix(vec3 base, int i, vec3 world, vec3 world_dx, vec3 world_dy, vec3 normal) {
	int x = i * 6;
	vec4 row_x = texelFetch(arena_gl_decal_data, ivec2(x, 0), 0);
	vec4 row_y = texelFetch(arena_gl_decal_data, ivec2(x + 1, 0), 0);
	vec4 row_z = texelFetch(arena_gl_decal_data, ivec2(x + 2, 0), 0);
	vec3 uv_local = vec3(dot(row_x, vec4(world, 1.0)), dot(row_y, vec4(world, 1.0)), dot(row_z, vec4(world, 1.0)));
	if (any(lessThan(uv_local, vec3(0.0, -1.0, 0.0))) || any(greaterThan(uv_local, vec3(1.0)))) {
		return base;
	}
	vec4 axis = texelFetch(arena_gl_decal_data, ivec2(x + 3, 0), 0);
	vec4 modulate = texelFetch(arena_gl_decal_data, ivec2(x + 4, 0), 0);
	vec4 params = texelFetch(arena_gl_decal_data, ivec2(x + 5, 0), 0);
	float fade = pow(1.0 - (uv_local.y > 0.0 ? uv_local.y : -uv_local.y), uv_local.y > 0.0 ? params.y : params.z);
	if (axis.w > 0.0) {
		fade *= smoothstep(axis.w, 1.0, dot(normal, axis.xyz) * 0.5 + 0.5);
	}
	vec2 ddx = vec2(dot(row_x.xyz, world_dx), dot(row_z.xyz, world_dx));
	vec2 ddy = vec2(dot(row_x.xyz, world_dy), dot(row_z.xyz, world_dy));
	vec4 decal_albedo = textureGrad(arena_gl_decal_textures, vec3(uv_local.xz, params.w), ddx, ddy);
	decal_albedo.rgb = gl_exact_decode(decal_albedo.rgb);
	decal_albedo *= modulate;
	decal_albedo.a *= fade;
	return mix(base, decal_albedo.rgb, decal_albedo.a * params.x);
}

// The data texture's texel [param n] counted along its rows from row [param first_row].
ivec2 gl_decal_texel(int n, int first_row) {
	return ivec2(n % GL_DECAL_DATA_WIDTH, first_row + n / GL_DECAL_DATA_WIDTH);
}

// [param base] (the linear albedo) with every decal that reaches this point mixed in. [param view_vertex] and
// [param view_normal] are fragment()'s VERTEX and NORMAL, [param inv_view] its INV_VIEW_MATRIX (a helper cannot read
// the built-ins).
vec3 gl_decals_over(vec3 base, vec3 view_vertex, vec3 view_normal, mat4 inv_view) {
	if (arena_gl_decal_count <= 0) {
		return base;
	}
	vec3 world = (inv_view * vec4(view_vertex, 1.0)).xyz;
	vec3 world_dx = dFdx(world);
	vec3 world_dy = dFdy(world);
	vec3 normal = normalize((inv_view * vec4(view_normal, 0.0)).xyz);
	vec4 header = texelFetch(arena_gl_decal_data, ivec2(0, 1), 0);
	if (header.z <= 0.0) {
		// No grid this frame: every decal, as before.
		for (int i = 0; i < arena_gl_decal_count; i++) {
			base = gl_decal_mix(base, i, world, world_dx, world_dy, normal);
		}
		return base;
	}
	ivec2 cell = ivec2(floor((world.xz - header.xy) * header.zw));
	if (any(lessThan(cell, ivec2(0))) || any(greaterThanEqual(cell, ivec2(GL_DECAL_GRID)))) {
		// Outside every decal's footprint.
		return base;
	}
	vec4 entry = texelFetch(arena_gl_decal_data, gl_decal_texel(cell.y * GL_DECAL_GRID + cell.x, GL_DECAL_CELL_ROW), 0);
	int first = int(entry.x);
	int count = int(entry.y);
	for (int n = 0; n < count; n++) {
		int k = first + n;
		vec4 four = texelFetch(arena_gl_decal_data, gl_decal_texel(k / 4, GL_DECAL_INDEX_ROW), 0);
		int c = k % 4;
		float index = c == 0 ? four.x : (c == 1 ? four.y : (c == 2 ? four.z : four.w));
		base = gl_decal_mix(base, int(index), world, world_dx, world_dy, normal);
	}
	return base;
}
#endif
#endif
