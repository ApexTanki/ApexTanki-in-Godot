class_name ColorGrade
extends RefCounted
## The battle's colour grade: a gentle teal-orange on top of the calibrated exposure (shadows cooled a touch,
## highlights warmed a touch, a little vibrance, midtones left alone), not a replacement for it.
##
## HOW IT RUNS. As the Environment's own colour correction: a 3D lookup table from the frame's display colour to the
## graded display colour (rendering/post/grade_lut.res), which the renderer samples inside the tone-mapping pass it
## runs anyway. So the grade costs no pass, no buffer and no script per frame, and it covers everything the world's
## camera draws.
##
## WHERE THE TABLE COMES FROM. The look was authored as a CompositorEffect of the owner's Godot Color Grading pack
## (rendering/color_grading/): a compute pass over the HDR frame, before the tone mapper. The Mobile renderer, which
## the game ships on, does not hand its colour buffer to a compute pass (the pass failed every frame there), so the
## pack no longer runs in the game. tools/bake_grade_lut.gd holds the authored values, measures what the compositor
## does to every node of the table on Forward+, and saves that; its --verify run compares the table with the
## compositor on a finer chart. To change the look, change the values there and bake again.
##
## What the table cannot hold: the compositor graded radiance, the table grades the colour the tone mapper has
## already clipped, so a pixel brighter than the tone mapper's white is graded as white.

const LUT_PATH: String = "res://rendering/post/grade_lut.res"


## Puts the grade on [param environment]. Brightness, contrast and saturation stay neutral: the table is the whole
## grade.
static func apply(environment: Environment) -> void:
	if environment == null:
		return
	environment.adjustment_enabled = true
	environment.adjustment_brightness = 1.0
	environment.adjustment_contrast = 1.0
	environment.adjustment_saturation = 1.0
	environment.adjustment_color_correction = load(LUT_PATH) as Texture3D


## Takes the grade off [param environment] (dev tools measuring the ungraded frame).
static func clear(environment: Environment) -> void:
	if environment == null:
		return
	environment.adjustment_enabled = false
	environment.adjustment_color_correction = null


## Whether [param environment] carries the grade.
static func is_applied(environment: Environment) -> bool:
	return environment != null and environment.adjustment_enabled and environment.adjustment_color_correction != null
