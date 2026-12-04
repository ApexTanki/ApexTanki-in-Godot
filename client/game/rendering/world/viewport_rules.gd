class_name ViewportRules
extends RefCounted
## ViewportRules — what the graphics options make of one Viewport (the root Window or a SubViewport): the
## anti-aliasing mode with its MSAA samples, anisotropic filtering, the 3D scale, and the temporal AA, scaling
## filter and debanding that are the same whatever is chosen. Static and stateless;
## GraphicsSettings.apply_to_viewport() is the caller, for the
## root viewport on every apply and for each SubViewport as it enters the tree.
##
## aa_mode — Off / FXAA / SMAA / MSAA (2026-10-13; default FXAA since the ON/OFF page of 2026-10-22, whose
##   Anti-aliasing box offers FXAA and Off only — SMAA and MSAA stay reachable through set_option() for the tools)
##   Which anti-aliasing draws the 3D world, on the root viewport and on every SubViewport (the garage's tank
##   preview renders 3D too, so the same choice must reach it):
##     Off   no MSAA and no screen-space filter: raw edges.
##     FXAA  Viewport.SCREEN_SPACE_AA_FXAA, no MSAA: one cheap pass over the finished frame that softens every
##           edge it finds, textures' included.
##     SMAA  Viewport.SCREEN_SPACE_AA_SMAA, no MSAA: a dearer pass that finds the edges' shapes first and so
##           blurs less than FXAA.
##     MSAA  msaa_3d with the samples of the anti_aliasing row below, no screen-space filter. What every build
##           before the row drew, so nothing changes for a player who never moves it.
##   These three are what the Mobile renderer has (Godot 4.7): TAA and the FSR modes are Forward+ only, and
##   temporal AA stays off under every mode — both screen-space filters work on the frame just drawn, so
##   "nothing may reuse a previous frame" still holds. A deliberate departure from the original, which had no
##   anti-aliasing choice (docs/GRAPHICS_SPEC.md §3.13).
##
## anti_aliasing — Off / 2× / 4× / 8× (default 4×)
##   RenderOptions.msaa_level() is the sample count the MSAA mode draws with. It is stored and shown under
##   every mode and applied under that one alone.
##
## texture_filtering (shown as "Anisotropic filtering") — Off / 2× / 4× / 8× / 16× (default 4×, the box's ON value
##   since 2026-10-22)
##   Viewport.anisotropic_filtering_level of the root viewport and every SubViewport, which is what the
##   map props (prop_library.gd, billboard_poster.gd) and the tank shaders (tank_*.gdshader,
##   filter_linear_mipmap_anisotropic) sample their textures with: floors and walls seen at a grazing
##   angle stay sharp further away the higher it is. Off is plain trilinear. project.godot renders with 4×
##   before the first apply, which is also the level OpenGL fixes at start-up (rendering/gl/README.md
##   "Anisotropic filtering").
##
## render_scale — 50 / 60 / 70 / 80 / 90 / 100 % (default 100; 2026-10-13)
##   Viewport.scaling_3d_scale of the ROOT viewport alone, the window the battle is drawn in: the 3D world is
##   drawn at that share of the viewport's resolution and stretched back over it with the bilinear filter
##   (the one 3D scaling mode the Mobile renderer has; the engine's FSR modes are Forward+ only). The
##   interface is not part of it: the engine scales 3D buffers only, so the HUD and every Control are drawn
##   at the viewport's own resolution, and it moves the mipmap bias with the scale by itself. The scale is
##   RenderOptions.root_3d_scale(): the render scale, never under RenderConstants.MIN_3D_SCALE.
##   Every other viewport stays at 1.0 — a SubViewport is a preview or a readback (the garage's tank, the
##   freeze effect's ground texture) with a size of its own that nothing here may change. A deliberate
##   departure from the original, which has no render scale (docs/GRAPHICS_SPEC.md §3.13).
##
## resolution — the root window's content scale (owner request of 2026-10-15, "resolution aspect ratios doesn't stretch")
##   While the window covers the screen (borderless, full screen) a Resolution row other than the screen's own makes the
##   root window draw its WHOLE picture - interface and 3D world - at W x H and stretch it over the window with the aspect
##   ratio ignored: Window.content_scale_mode VIEWPORT, content_scale_size W x H, content_scale_aspect IGNORE
##   (apply_content_stretch()). A 4:3 or 5:4 row on a 16:9 screen is therefore a 4:3 or 5:4 picture - the camera's
##   frustum, the layout of every Control, get_visible_rect() are W x H - widened to the screen, like the stretched
##   resolutions of a shooter. "native", the screen's own size and a plain window leave the content scale off (the
##   window's size is then the row, FramePacing.apply_window_resolution()). Before 2026-10-15 the row only lowered the
##   3D world's scale at the screen's own aspect ratio, so no aspect ratio was ever stretched.


## The anti-aliasing, anisotropic filtering and 3D scale of [param viewport] for the
## values of [param options]. The texture mipmap bias is left at the viewport's own 0.0: the deleted Texture quality
## row used to set it (High 0.0, Ultra -0.25, Medium 1.0, Low 2.0), and High, the default, is what stays.
## [param viewport] may be null.
static func apply(viewport: Viewport, options: RenderOptions) -> void:
	if viewport == null:
		return
	var mode: String = options.aa_mode()
	# The samples are the MSAA mode's alone: a screen-space filter over a multisampled frame would pay for both.
	viewport.msaa_3d = msaa_viewport_value(options.msaa_level() if mode == RenderOptionText.AA_MODE_MSAA else 0)
	viewport.anisotropic_filtering_level = anisotropy_viewport_value(options.texture_filtering())
	# OpenGL 3.3 Core has no screen-space AA (the engine ignores the property there and warns): its FXAA is GlFxaa's
	# pass, which follows the same option (rendering/gl/README.md "FXAA").
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED if RenderBackend.is_compatibility() \
		else screen_space_aa_viewport_value(mode)
	# Keep moving geometry sharp: every mode works on this frame alone, without blending history.
	viewport.use_taa = false
	viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	viewport.scaling_3d_scale = render_scale(viewport, options)
	# Dithers the tonemap pass, so the sky, the fog and the sun shafts' smooth gradients do not band in 8 bits
	# (the sun and the moon move slowly over them, and banding crawls). Per-frame noise only: nothing is
	# blended with a previous frame.
	viewport.use_debanding = true
	if viewport is Window and viewport.is_inside_tree() and viewport == viewport.get_tree().root:
		apply_content_stretch(viewport as Window, options)


## The root window's content scale for [param options] (see "resolution" above): the Resolution row's size, stretched
## over the window with the aspect ratio ignored, while RenderOptions.stretch_size() holds one; otherwise off. Nothing is
## written that is already there. The aspect is left on IGNORE when the scale goes off - it only matters with a mode.
static func apply_content_stretch(window: Window, options: RenderOptions) -> void:
	var wanted: Vector2i = options.stretch_size()
	if wanted == Vector2i.ZERO:
		if window.content_scale_mode != Window.CONTENT_SCALE_MODE_DISABLED:
			window.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
		if window.content_scale_size != Vector2i.ZERO:
			window.content_scale_size = Vector2i.ZERO
		return
	if window.content_scale_aspect != Window.CONTENT_SCALE_ASPECT_IGNORE:
		window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_IGNORE
	if window.content_scale_size != wanted:
		window.content_scale_size = wanted
	if window.content_scale_mode != Window.CONTENT_SCALE_MODE_VIEWPORT:
		window.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT


## The Viewport.scaling_3d_scale of [param viewport] for [param options]: RenderOptions.root_3d_scale() on
## the root viewport, 1.0 on every other one (and on one that is not in the tree, which cannot be the root).
static func render_scale(viewport: Viewport, options: RenderOptions) -> float:
	if viewport.is_inside_tree() and viewport == viewport.get_tree().root:
		return options.root_3d_scale()
	return 1.0


## The Viewport.MSAA_* value of [param level] samples per pixel (0, 2, 4 or 8).
static func msaa_viewport_value(level: int) -> int:
	match level:
		2:
			return Viewport.MSAA_2X
		4:
			return Viewport.MSAA_4X
		8:
			return Viewport.MSAA_8X
		_:
			return Viewport.MSAA_DISABLED


## The Viewport.SCREEN_SPACE_AA_* value of anti-aliasing mode [param mode]: the filter of the two screen-space
## modes, DISABLED for RenderOptionText.AA_MODE_OFF and AA_MODE_MSAA (and for anything that is not a mode).
static func screen_space_aa_viewport_value(mode: String) -> int:
	match mode:
		RenderOptionText.AA_MODE_FXAA:
			return Viewport.SCREEN_SPACE_AA_FXAA
		RenderOptionText.AA_MODE_SMAA:
			return Viewport.SCREEN_SPACE_AA_SMAA
		_:
			return Viewport.SCREEN_SPACE_AA_DISABLED


## True when [param viewport] is set up to draw its 3D picture with FXAA, on the renderer this process runs: its own
## screen_space_aa on Vulkan; on OpenGL, where the Compatibility renderer has no FXAA of its own and apply() leaves that
## filter off, the option asking for FXAA and the viewport carrying GlRenderer's GlFxaa pass (rendering/gl/README.md
## "FXAA"; the pass itself draws only while the viewport has a 3D camera). For the tools that check the option's effect.
static func fxaa_drawn(viewport: Viewport) -> bool:
	if RenderBackend.is_compatibility():
		return viewport.screen_space_aa == Viewport.SCREEN_SPACE_AA_DISABLED and viewport.has_node(^"GlFxaa") \
			and GraphicsSettings.aa_mode() == RenderOptionText.AA_MODE_FXAA
	return viewport.screen_space_aa == Viewport.SCREEN_SPACE_AA_FXAA


## The Viewport.ANISOTROPY_* value of [param samples] anisotropic samples (0, 2, 4, 8 or 16).
static func anisotropy_viewport_value(samples: int) -> int:
	match samples:
		2:
			return Viewport.ANISOTROPY_2X
		4:
			return Viewport.ANISOTROPY_4X
		8:
			return Viewport.ANISOTROPY_8X
		16:
			return Viewport.ANISOTROPY_16X
		_:
			return Viewport.ANISOTROPY_DISABLED
