class_name GlLitMaterials
extends RefCounted
## On OpenGL 3.3 Core only: a BaseMaterial3D drawn through a shader of our own (rendering/gl/gl_adapted_material.gdshaderinc)
## where the engine's own would not draw the Vulkan picture (rendering/gl/README.md "Lit surfaces", "Blending"):
##   * a LIT one (a map prop's StandardMaterial3D), so its sun pass can be corrected the way rendering/gl/gl_lit.gdshaderinc
##     describes — the engine's shader has no light() to put the correction in;
##   * an UNSHADED one that adds or alpha-blends (an effect's sparks, a flame, a beam), so it blends in linear light as
##     Vulkan does and not on the encoded frame.
## The shader reproduces the engine's own generated code (scene/resources/material.cpp, BaseMaterial3D::_update_shader(),
## Godot 4.7.2) for the features below, and decodes the albedo exactly where the engine's OpenGL path uses a cubic
## approximation, so it is the Vulkan picture rather than the OpenGL one:
##   per-pixel or unshaded; blend mix, or add when unshaded; transparency off, alpha, alpha scissor or alpha with a depth
##   pre-pass; any depth draw and cull mode; Lambert or Burley diffuse; Schlick-GGX or no specular; an albedo colour and
##   texture (its filter, its repeat flag), vertex colour as albedo; UV1 scale and offset; the three billboard modes;
##   the proximity fade; a plain emission colour; scalar metallic, roughness and specular; shadows_disabled, fog_disabled
##   and depth_test_disabled.
## A material that uses anything else — normal or other maps, rim, clearcoat, backlight, refraction, distance fade, … —
## is left to the engine, which draws it with OpenGL's own sun pass and blending.
##
## HOW: the shader is put on the material's own RID (RenderingServer.material_set_shader()). The material stays the same
## object everywhere — in its mesh, in StaticWorld's batches, in every node that shares it — and every value the game
## sets on it later goes, as always, to that RID, where this shader's uniforms (the engine's names) read it. The engine
## puts its own shader back only when a change of the material's features makes it build another (a new MaterialKey,
## scene/resources/material.h); adapt() called again notices that from the properties that make the key (_key_of()),
## lets the engine catch up first and adapts the material for its new features. (A feature switched and switched back
## between two looks is missed: the engine's shader stays on until the next change.)
##
## Who calls it: GlRenderer, for the materials of every geometry node that enters the tree (one frame later), and again
## for every material it has seen, a few each frame.

## On a material: [the _key_of() it was looked at with, whether it is drawn with our shader].
const ADAPTED_META: StringName = &"_gl_lit_adapted"
## The properties of a BaseMaterial3D that make the engine build another shader for it, besides its features and flags,
## and the textures adaptable() refuses.
const KEY_PROPERTIES: Array[StringName] = [&"shading_mode", &"transparency", &"blend_mode", &"depth_draw_mode", &"cull_mode",
	&"diffuse_mode", &"specular_mode", &"billboard_mode", &"texture_filter", &"alpha_antialiasing_mode",
	&"distance_fade_mode", &"proximity_fade_enabled", &"grow", &"depth_test", &"stencil_mode", &"detail_uv_layer",
	&"detail_blend_mode", &"emission_operator", &"roughness_texture_channel", &"metallic_texture_channel",
	&"ao_texture_channel", &"refraction_texture_channel", &"heightmap_deep_parallax"]
const KEY_TEXTURES: Array[StringName] = [&"emission_texture", &"metallic_texture", &"roughness_texture"]

## One Shader per variant of the generated code (render modes, sampler hints, defines).
static var _shaders: Dictionary[String, Shader] = {}


## Puts the adapted shader on [param material] when it can take it; true when it is drawn with it. Anything that is not
## a BaseMaterial3D is left alone. Cheap on a material already looked at whose features have not changed since.
static func adapt(material: Material) -> bool:
	var base: BaseMaterial3D = material as BaseMaterial3D
	if base == null:
		return false
	var key: int = _key_of(base)
	var record: Array = base.get_meta(ADAPTED_META, [])
	if not record.is_empty() and record[0] == key:
		return record[1]
	# BaseMaterial3D.get_rid() brings the engine's own shader up to date with the features first: on a new key the engine
	# puts its shader for them on the RID now, not later in the frame over ours.
	var rid: RID = base.get_rid()
	var adapted: bool = adaptable(base)
	if adapted:
		RenderingServer.material_set_shader(rid, _shader_for(base).get_rid())
	elif not record.is_empty() and record[1]:
		_restore_engine_shader(base)
	base.set_meta(ADAPTED_META, [key, adapted])
	return adapted


## What the engine's shader for [param material] depends on, as one number (KEY_PROPERTIES, KEY_TEXTURES, the features,
## the flags). Read through the getters, in KEY_PROPERTIES' order: a property read by name (material.get(), or
## material.shading_mode) looks the property up in ClassDB every time, a getter is called directly — GlRenderer re-checks
## 16 materials a frame (CLIENT_OPTIMIZATION_REPORT.md). tools/renderer_shader_check.gd checks that changing any one
## property, texture, feature or flag changes the key.
static func _key_of(material: BaseMaterial3D) -> int:
	var features: int = 0
	for feature: int in BaseMaterial3D.FEATURE_MAX:
		if material.get_feature(feature):
			features |= 1 << feature
	var flags: int = 0
	for flag: int in BaseMaterial3D.FLAG_MAX:
		if material.get_flag(flag):
			flags |= 1 << flag
	return hash(PackedInt64Array([material.get_shading_mode(), material.get_transparency(), material.get_blend_mode(),
		material.get_depth_draw_mode(), material.get_cull_mode(), material.get_diffuse_mode(), material.get_specular_mode(),
		material.get_billboard_mode(), material.get_texture_filter(), material.get_alpha_antialiasing(),
		material.get_distance_fade(), int(material.is_proximity_fade_enabled()), int(material.is_grow_enabled()),
		material.get_depth_test(), material.get_stencil_mode(), material.get_detail_uv(), material.get_detail_blend_mode(),
		material.get_emission_operator(), material.get_roughness_texture_channel(), material.get_metallic_texture_channel(),
		material.get_ao_texture_channel(), material.get_refraction_texture_channel(),
		int(material.is_heightmap_deep_parallax_enabled()),
		int(material.get_texture(BaseMaterial3D.TEXTURE_EMISSION) != null),
		int(material.get_texture(BaseMaterial3D.TEXTURE_METALLIC) != null),
		int(material.get_texture(BaseMaterial3D.TEXTURE_ROUGHNESS) != null), features, flags]))


## Gives [param material], adapted until now and no longer adaptable with its key unchanged (a texture this shader does
## not draw was set on it), the engine's shader back: the engine puts it on the RID only on a change of key, so one is
## made and undone (a flag that changes nothing on a surface drawn by the engine's shader for its own features).
static func _restore_engine_shader(material: BaseMaterial3D) -> void:
	var flag: int = BaseMaterial3D.FLAG_DISABLE_SPECULAR_OCCLUSION
	var value: bool = material.get_flag(flag)
	material.set_flag(flag, not value)
	material.get_rid()
	material.set_flag(flag, value)
	material.get_rid()


## True when the shader reproduces everything [param material] uses, and draws it differently from the engine's
## (see the class comment).
static func adaptable(material: BaseMaterial3D) -> bool:
	if material is ORMMaterial3D:
		return false
	var unshaded: bool = material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
	if unshaded:
		# Opaque or cut out, an unshaded surface is drawn alike on both renderers: only its blending differs.
		var blends: bool = material.blend_mode == BaseMaterial3D.BLEND_MODE_ADD \
			or material.transparency in [BaseMaterial3D.TRANSPARENCY_ALPHA, BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS]
		if not blends:
			return false
		if material.blend_mode != BaseMaterial3D.BLEND_MODE_MIX and material.blend_mode != BaseMaterial3D.BLEND_MODE_ADD:
			return false
		if material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
			return false
	else:
		if material.shading_mode != BaseMaterial3D.SHADING_MODE_PER_PIXEL or material.blend_mode != BaseMaterial3D.BLEND_MODE_MIX:
			return false
		if material.diffuse_mode != BaseMaterial3D.DIFFUSE_LAMBERT and material.diffuse_mode != BaseMaterial3D.DIFFUSE_BURLEY:
			return false
		if material.specular_mode == BaseMaterial3D.SPECULAR_TOON:
			return false
		if material.get_feature(BaseMaterial3D.FEATURE_EMISSION) and material.emission_texture != null:
			return false
		if material.metallic_texture != null or material.roughness_texture != null:
			return false
	if material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_HASH:
		return false
	if material.alpha_antialiasing_mode != BaseMaterial3D.ALPHA_ANTIALIASING_OFF:
		return false
	for feature: int in [BaseMaterial3D.FEATURE_NORMAL_MAPPING, BaseMaterial3D.FEATURE_RIM, BaseMaterial3D.FEATURE_CLEARCOAT,
			BaseMaterial3D.FEATURE_ANISOTROPY, BaseMaterial3D.FEATURE_AMBIENT_OCCLUSION, BaseMaterial3D.FEATURE_HEIGHT_MAPPING,
			BaseMaterial3D.FEATURE_SUBSURFACE_SCATTERING, BaseMaterial3D.FEATURE_SUBSURFACE_TRANSMITTANCE,
			BaseMaterial3D.FEATURE_BACKLIGHT, BaseMaterial3D.FEATURE_REFRACTION, BaseMaterial3D.FEATURE_DETAIL,
			BaseMaterial3D.FEATURE_BENT_NORMAL_MAPPING]:
		if material.get_feature(feature):
			return false
	for flag: int in [BaseMaterial3D.FLAG_UV1_USE_TRIPLANAR, BaseMaterial3D.FLAG_USE_POINT_SIZE, BaseMaterial3D.FLAG_FIXED_SIZE,
			BaseMaterial3D.FLAG_ALBEDO_TEXTURE_FORCE_SRGB, BaseMaterial3D.FLAG_DISABLE_AMBIENT_LIGHT,
			BaseMaterial3D.FLAG_USE_SHADOW_TO_OPACITY, BaseMaterial3D.FLAG_PARTICLE_TRAILS_MODE,
			BaseMaterial3D.FLAG_ALBEDO_TEXTURE_MSDF, BaseMaterial3D.FLAG_SUBSURFACE_MODE_SKIN,
			BaseMaterial3D.FLAG_USE_Z_CLIP_SCALE, BaseMaterial3D.FLAG_USE_FOV_OVERRIDE]:
		if material.get_flag(flag):
			return false
	# A lit surface's fog is the engine's, which the sun pass already accounts for; an unshaded one's is drawn here.
	if not unshaded and material.get_flag(BaseMaterial3D.FLAG_DISABLE_FOG):
		return false
	if material.distance_fade_mode != BaseMaterial3D.DISTANCE_FADE_DISABLED:
		return false
	if material.grow or material.depth_test != BaseMaterial3D.DEPTH_TEST_DEFAULT:
		return false
	if material.stencil_mode != BaseMaterial3D.STENCIL_MODE_DISABLED:
		return false
	return true


## The shader for [param material]'s variant: built once per distinct code.
static func _shader_for(material: BaseMaterial3D) -> Shader:
	var code: String = shader_code(material)
	var shader: Shader = _shaders.get(code)
	if shader == null:
		shader = Shader.new()
		shader.code = code
		_shaders[code] = shader
	return shader


## The adapted shader's code for [param material].
static func shader_code(material: BaseMaterial3D) -> String:
	var unshaded: bool = material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
	var modes: PackedStringArray = PackedStringArray()
	var defines: PackedStringArray = PackedStringArray()
	if unshaded:
		# The blend itself is gl_blend.gdshaderinc's, written for a premultiplied output; the fog is mixed in before it.
		modes.append_array(["unshaded", "blend_premul_alpha", "fog_disabled"])
		defines.append("#define GL_ADAPTED_UNSHADED")
		if material.blend_mode == BaseMaterial3D.BLEND_MODE_ADD:
			defines.append("#define GL_ADAPTED_BLEND_ADD")
		if material.get_flag(BaseMaterial3D.FLAG_DISABLE_FOG):
			defines.append("#define GL_ADAPTED_NO_FOG")
	else:
		modes.append("blend_mix")
		var burley: bool = material.diffuse_mode == BaseMaterial3D.DIFFUSE_BURLEY
		var ggx: bool = material.specular_mode == BaseMaterial3D.SPECULAR_SCHLICK_GGX
		modes.append("diffuse_burley" if burley else "diffuse_lambert")
		modes.append("specular_schlick_ggx" if ggx else "specular_disabled")
		if material.disable_receive_shadows:
			modes.append("shadows_disabled")
		if burley:
			defines.append("#define GL_LIT_BURLEY")
		if ggx:
			defines.append("#define GL_LIT_GGX")
		if material.get_feature(BaseMaterial3D.FEATURE_EMISSION):
			defines.append("#define GL_ADAPTED_EMISSION")
		# Alpha-blended (not cut out): blended as Vulkan blends, in linear light (gl_lit.gdshaderinc GL_LIT_BLEND_MIX).
		if material.transparency in [BaseMaterial3D.TRANSPARENCY_ALPHA, BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS] \
				or material.proximity_fade_enabled:
			defines.append("#define GL_LIT_BLEND_MIX")
	modes.append(["depth_draw_opaque", "depth_draw_always", "depth_draw_never"][material.depth_draw_mode])
	modes.append(["cull_back", "cull_front", "cull_disabled"][material.cull_mode])
	if material.no_depth_test:
		modes.append("depth_test_disabled")
	if material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS:
		modes.append("depth_prepass_alpha")
	var sampler: String
	if unshaded:
		# An effect's texture: exactly the filter its material names.
		sampler = ["filter_nearest", "filter_linear", "filter_nearest_mipmap", "filter_linear_mipmap",
			"filter_nearest_mipmap_anisotropic", "filter_linear_mipmap_anisotropic"][clampi(material.texture_filter, 0, 5)]
	else:
		var nearest: bool = material.texture_filter in [BaseMaterial3D.TEXTURE_FILTER_NEAREST,
			BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS, BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC]
		# A world surface: the filter family only; the mipmaps and the anisotropy follow the options through
		# world_texture_sampling.
		sampler = "filter_nearest_mipmap_anisotropic" if nearest else "filter_linear_mipmap_anisotropic"
	sampler += ", repeat_enable" if material.texture_repeat else ", repeat_disable"
	if material.vertex_color_use_as_albedo:
		defines.append("#define GL_ADAPTED_VERTEX_COLOR")
		if material.vertex_color_is_srgb:
			defines.append("#define GL_ADAPTED_VERTEX_COLOR_SRGB")
	match material.transparency:
		BaseMaterial3D.TRANSPARENCY_ALPHA, BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS:
			defines.append("#define GL_ADAPTED_ALPHA")
		BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
			defines.append("#define GL_ADAPTED_ALPHA")
			defines.append("#define GL_ADAPTED_SCISSOR")
	if material.proximity_fade_enabled:
		defines.append("#define GL_ADAPTED_PROXIMITY_FADE")
	match material.billboard_mode:
		BaseMaterial3D.BILLBOARD_ENABLED:
			defines.append("#define GL_ADAPTED_BILLBOARD")
		BaseMaterial3D.BILLBOARD_FIXED_Y:
			defines.append("#define GL_ADAPTED_BILLBOARD_Y")
		BaseMaterial3D.BILLBOARD_PARTICLES:
			defines.append("#define GL_ADAPTED_BILLBOARD_PARTICLES")
	if material.billboard_keep_scale:
		defines.append("#define GL_ADAPTED_KEEP_SCALE")
	return "shader_type spatial;\nrender_mode %s;\n%s\n#define GL_ADAPTED_SAMPLER %s\n#include \"res://rendering/gl/gl_adapted_material.gdshaderinc\"\n" % [
		", ".join(modes), "\n".join(defines), sampler]
