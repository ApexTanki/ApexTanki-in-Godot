class_name TankNightFill
extends DirectionalLight3D
## The WINTER NIGHT light that only tanks receive (owner request of 2026-11-03: "fix the tanki models paint blending
## issue look at the colors on it", on the Christmas map).
##
## WINTER NIGHT's sun and ambient (MapEnvironment.WINTER_NIGHT_*) were fitted to a photograph of a snowfield, and they
## leave every surface at about a tenth of its daylight in linear terms. Snow survives that: rgb(184, 200, 219) by day
## is still rgb(62, 65, 103) at night. A tank's paint does not: the hunter's olive hull top, rgb(35, 40, 21) on the same
## map by day, rendered rgb(6, 6, 7), a black shape with no paint, no panels and no colour left, and the blue tint
## of the night takes the most from exactly the greens and browns most paints are. The paint composition itself
## (tank_skin.gdshaderinc) is RSC's and is not what failed: the same tank by day is right.
##
## So the tanks get their own light rather than the map getting more of it: a shadowless directional light whose cull
## mask is the tank layer alone (RenderConstants.PLAYER_TANK_VISUAL_LAYER, which PlayerTank and RemoteTank both put
## every mesh on), so the snow, the fog and the fitted look are exactly what they were. It follows the camera the
## player is looking through, coming from a little above and to the side of it, so the faces of a tank that the player
## can see are the faces that are lit whichever way that tank is turned; a fixed direction would leave half the tanks
## on a map facing away from it. Diffuse only: the paint shader has specular_disabled anyway.
##
## Battle adds one and switches it with set_active(), on for WINTER NIGHT and off for everything else.

## How far below the camera's own line of sight the light comes in, and how far to its side, degrees. From straight
## along the view every face would be lit the same and the hull would read flat; this much off-axis keeps the top
## and the camera-side flank apart.
const PITCH_DEG: float = 35.0
const YAW_DEG: float = 30.0
## Fitted on the Christmas map with the hunter in green (tools/ui_shot.tscn ++ --screen=battle --theme=WINTER
## --night=1 --map=map_christmas_winter --map-file=Christmas/map_christmas_winter.xml): brings the hull top from
## rgb(6, 6, 7) to about 45 % of its daylight value, which reads as the same tank at night rather than a day tank
## pasted onto a night map. Cool, but much less blue than the night's own tint, so a paint keeps its hue.
## Lowered from 0.55 on the owner's look (2026-11-03, "now its too bright"): 0.55 put the hull at 60 % of its day.
const ENERGY: float = 0.30
const COLOR: Color = Color(0.82, 0.87, 1.0)


func _init() -> void:
	name = "TankNightFill"
	light_cull_mask = RenderConstants.PLAYER_TANK_VISUAL_LAYER
	light_color = COLOR
	light_energy = ENERGY
	light_specular = 0.0
	shadow_enabled = false
	sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	set_active(false)


## On for WINTER NIGHT, off otherwise. An inactive light is hidden and does not follow the camera.
func set_active(active: bool) -> void:
	visible = active
	set_process(active)
	if active:
		_follow_camera()


func _process(_delta: float) -> void:
	_follow_camera()


func _follow_camera() -> void:
	if not is_inside_tree():
		return
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return
	global_basis = camera.global_basis.orthonormalized() * Basis.from_euler(Vector3(deg_to_rad(-PITCH_DEG),
		deg_to_rad(YAW_DEG), 0.0))
