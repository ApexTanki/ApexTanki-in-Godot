class_name MapEnvironment
extends RefCounted
## Lights a loaded Tanki map from its JSON "visual" block (MapData.visual) and theme: sun colour and
## direction, ambient colour, fog colour (and, for depth fog, its range and strength), plus the
## night / space presets, plus the theme and the night flag the battle was created with — and puts the
## space maps' six-face skybox behind them (apply_skybox()).
## Used by the battle screen and tools/map_preview.gd.
##
## Battle look: a battle carries a THEME (SUMMER / AUTUMN / WINTER / STORM) and a NIGHT flag, both
## chosen in the create-battle dialog and both applied by apply() on top of the map's own lighting.
## Night is offered for every theme except STORM (theme_allows_night()). STORM here is light, fog and
## colour — never particles or an overlay; the rain and snow systems were deleted on the owner's
## instruction and must not come back. See "Battle look" below.
##
## visual keys (colours are 0xRRGGBB integers, distances Tanki centimetres):
##   lightColor, shadowColor, fogColor, fogAlpha, nearLimit, farLimit, angleX, angleZ,
##   skyboxRevolutionSpeed (see VISUAL_REVOLUTION_SPEED_KEY)
##
## Fog: Alternativa blended fogAlpha into the 8-bit gamma value, while Godot's depth fog mixes
## fog_light_color into the linear radiance, so the same amount reads differently — and the more so the
## darker the surface already is. fog_density_for_alpha() converts the number instead of copying it (see
## FOG_ALPHA_EXPONENT), and the ramp is pinned to Godot's plain smoothstep (fog_depth_curve = 1.0). The SKY
## takes the fog too, as the original's did: its SkyBox was drawn mixed towards fogColor by the whole of
## fogAlpha, which is what joins the hazed far end of a map to the picture behind it. The cube skybox's own
## shader does that on display values (sync_sky_fog()), so Environment.fog_sky_affect stays 0 for it. The
## map's own fogAlpha is the only thing that switches fog on — no theme overrides it (measured over the 167
## maps: 163 ask for 0.25, iran for 0.7, and only madness, madness_old and platform for 0; the other two
## space maps carry a normal 0.25 fog block).
##
## Skybox — two skies (see "The sky" below): six-face cube skyboxes — the legacy (original Tanki) pictures below the
## tanks data folder, the space maps' (`space` folder) among them — and WINTER NIGHT's panorama (owner decision,
## 2026-10-13: "bring back old legacy (original tanki) skyboxes"; the third turn of this — legacy 2026-10-09, the
## realtime DynamicSky again 2026-10-10). DynamicSky's code is still in the tree and nothing here selects it.
## apply_skybox() resolves the map's skybox name (MapThemeDefaults.SKYBOXES gives one per theme) to a legacy folder
## and samples its six faces from EYEDIR in a `shader_type sky` material. An unresolved name warns once and never
## fails a map load. Built skies are cached per source (six 1024×1024 faces: ~18 MB and 30–43 ms per skybox, 0.01 ms
## when cached); clear_sky_cache() releases them and MapLoader.clear_asset_cache() calls it. The space maps revolve
## their star field: skybox_revolution_speed() + advance_skybox_revolution(), driven by the Environment's owner.
##
## EVERY OTHER MAP gets the legacy cube skybox its map file names ("Hills", "Mountains Night", "Iran Winter",
## "Brazil" …), read from <tanks data folder>/assets/skyboxes/<folder>/01..06.jpg (legacy_skybox_folder() picks
## the folder), except WINTER NIGHT, which keeps its panorama. A static picture: no clock, no moving sun. When
## no folder resolves the map has no sky at all: Environment.sky is cleared and the background is the flat
## colour the Skybox option shows when it is off — the map's own fog colour, darkened, and therefore tinted by
## the battle's theme. The space maps' drawn background is still SpaceSky's canvas aurora, which is not a Sky.
##
## Light: apply() writes the original's light rule (THE LIGHT RULE below) into the Environment and the sun
## it is given, so the battle screen and both tools/map_preview.gd modes light a map identically whatever
## their own scene resource happens to hold.
##
## Player settings: the map's own values are written first and the player's GRAPHICS choices are put
## on top of them — apply() and apply_skybox() both end with GraphicsSettings.apply_to_environment(),
## so the first rendered frame of a map is already correct and nothing here has to know what the
## options mean. A map is always lit and its skybox is always built, whatever the options say:
## "skybox off" only switches the Environment's background to a flat colour (GraphicsSettings keeps
## Environment.sky assigned), so switching it back on mid-battle costs nothing and needs no reload.
## Only a map whose skybox could not be built has no Sky, and GraphicsSettings leaves an Environment with
## no Sky alone, so for that one the option has nothing to act on.

## THE LIGHT RULE (owner, 2026-10-10: "I want the same look" as a picture of the original's Sandbox).
##
## What the original drew, read from its shaders (TankiVerse client, PaintFragmentShader / TextureMaterial:
## `sub(ft2, fc[17], ft2)`, `mul(ft2, fc[10], ft2.w)`, `add(ft2, ft2, fc[11])`, `mul(ft0.xyz, ft0, ft2)`) and
## confirmed on that picture:
##
##     screen = texel × 2 × (ambient + directional × lit),   lit = clamp(N·L, 0, 1) × (1 − shadow)
##
## on the stored 8-bit values, clipped at white and with no tone curve after it. A light colour counts
## double (0x7F7F7F is a multiplier of one), ambient is the map's shadowColor, and directional is
## lightColor − shadowColor: the map files carry the sum (sandbox: 84,100,111 + 115,89,60 = 199,189,171, the
## very two numbers DayGameMode.as hard-codes; the winter pair adds up the same way). So a face turned from
## the sun is texel × 2·shadowColor, cool and blue, and the lit ground is nowhere near "lightColor".
## Measured on the picture (region means, the shade against the lit paving it falls on):
##     the picture     0.49 / 0.585 / 0.71       the rule, sun 48.7° up   0.493 / 0.596 / 0.711
##
## HOW IT IS WRITTEN HERE (_write_light()). The albedo is decoded from sRGB and lit in linear light, and the
## frame is Linear (RenderConstants.TONEMAP_MODE), so a surface reaches the screen as
## texel × to_display(ambient + sun × N·L): one multiplier on the stored texel, as in the original. The
## ambient is therefore to_linear(2 × shadowColor) exactly. The sun cannot be exact for every angle — the
## original adds on display values, Godot in linear light — so its colour is the one that makes a face at
## N·L = SUN_FIT_FACING exact: (to_linear(2 × (shadow + directional × f)) − ambient) / f. The ground of most
## maps stands near that angle; a face square to the sun comes out about 6 % dark and a grazing one 6 % bright.
## Measured after it, the same regions of Sandbox against the picture (sRGB levels):
##                          the picture      before (ACES 1.2)    now
##     wall in shade        53 / 63 / 66     43 / 45 / 44         56 / 64 / 68
##     shadow on paving     65 / 76 / 77     52 / 56 / 52         65 / 75 / 75
##     lit paving           132 / 130 / 109  123 / 117 / 101      138 / 131 / 113
##     asphalt              127 / 124 / 106  113 / 109 / 97       130 / 125 / 110
## Re-measure with tools/map_preview.gd --look=… --shot= and tools/image_probe.gd, never by eye.
##
## What the earlier chain was: the sun as lightColor itself at energy 1.2, the ambient as shadowColor
## lightened by 0.35, under ACES at exposure 1.2 — a fit of thirteen patches of four maps' store pictures
## (docs/MAP_LOADER.md §5 keeps that table). It landed the mid-tones and left the shadows neutral and 30-50 %
## dark, because the two colours were read as the two lights rather than as one light and their sum.
##
## The albedo stays decoded (PropLibrary.gamma_space_albedo off): re-encoding it renders t^(1/2.2) × light,
## which flattens every texture.
##
## Ambient from the sky, mixed with the map's ambient colour at this ratio: a SPACE map only (apply_skybox()
## writes it with AMBIENT_SOURCE_SKY). Every other map is lit by the colour alone (AMBIENT_SOURCE_COLOR).
const AMBIENT_SKY_CONTRIBUTION: float = 0.4
## The pictures' decoder, shared with every reader of game data (decoded by content: PNG, JPEG, WebP, BMP, DDS).
const GAME_DATA_IMAGE: GDScript = preload("res://scenes/battle/map/game_data_image.gd")
## The energies apply() starts every map from; the light rule's own factors and the night, theme and
## Lighting-option multipliers go on top. An empty visual block leaves exactly these.
const DAY_AMBIENT_ENERGY: float = 1.0
const DAY_SUN_ENERGY: float = 1.0
## The original's light colours count double: 0x7F7F7F multiplies a texel by one.
const LIGHT_SCALE: float = 2.0
## The N·L at which the sun written here draws exactly what the original drew (see above).
const SUN_FIT_FACING: float = 0.7
## The sun direction's y must stay below this (pointing downwards) or it is flipped.
const SUN_BELOW_HORIZON_LIMIT: float = -0.2
const UNITS_TO_METERS: float = 0.01
## NIGHT PRESET: what the night choice does to a DAY map. A map FILE that is itself a night map is lit by its own
## lightColor / shadowColor / fogColor and the light rule draws them as they are. Every night map the data has (the
## eight SUMMER_NIGHT files: aleksandrovsk, barda, future, polygon, rio, sandbox, silence, stadium) carries ONE set,
## give or take a few levels: light 64,88,104, shadow 21,23,25, haze 1,10,20. A day map at night takes exactly that
## set (owner request of 2026-10-14: "some maps don't have the darkness a night should have"): the previous preset
## multiplied the DAY's sun by 0.5 and left the shade, which kept a sand-coloured map at about 80 % of its day
## brightness while the authored nights stood at about a third. The sky is the map's "<skybox> Night" picture when
## the folder exists (legacy_skybox_folder()).
const NIGHT_LIGHT_COLOR: Color = Color8(64, 88, 104)
const NIGHT_SHADOW_COLOR: Color = Color8(21, 23, 25)
## The haze a day map's far geometry fades into at night: the authored nights' fogColor.
const NIGHT_HAZE_COLOR: Color = Color8(1, 10, 20)
## #0b1426
const NIGHT_SKY_TOP: Color = Color(0.043137, 0.078431, 0.14902, 1.0)
## The horizon colour night mode pulls a DAYLIGHT map's fog towards, and how far (apply() does it for a night
## battle on a day map; an authored night map carries a dark fogColor of its own). Without it a night battle kept
## a midday-coloured haze over its dark ground, and the flat background of the Skybox row's Off level
## stayed a midday sky. (DynamicSky reads the same two numbers.)
##
## A LERP TOWARDS A COLOUR, not a multiplier, and applied AFTER the theme's own fog tint — both
## deliberate. A multiplier compounds with that tint, and the response is violently non-linear at the
## bottom: the first attempt multiplied by (0.25, 0.30, 0.42) and rendered the background at 2.6 on a
## summer map and 0.07 on an autumn one, i.e. a black hole where the sky should be. A lerp lands on
## the same horizon whatever the theme did to the haze, which is what a night sky actually does.
##
## FITTED BY MEASURING under the ACES frame of that time, on sandbox's summer map, as the mean sRGB luma of the
## background strip above the wall — a multiplier rendered a black hole there, this lerp a readable dusk.
const NIGHT_FOG_COLOR: Color = Color(0.26, 0.33, 0.52)
const NIGHT_FOG_BLEND: float = 0.85

## --- WINTER NIGHT -------------------------------------------------------------------------------
##
## The one theme+night pair that is NOT a sky clock's night (DynamicSky holds its hour here and leaves the
## lights alone), and the reason is the ALBEDO of the ground. A night preset fitted on summer and autumn
## maps, whose grass and earth reflect a fifth of the light that falls on them, does not carry over to a
## winter map's snow, which reflects nearly all of it. The same multiplier that reads as dusk over grass
## renders a snowfield at sRGB 190 — an overcast noon. Measured before this block existed, on
## Garadoki's winter map with the night toggle on: near ground rgb(190, 205, 223), mid
## rgb(172, 191, 211), far rgb(136, 148, 159).
##
## [b]Owner content, not ported.[/b] The reference source has no winter night and no blizzard, so
## there is no original to quote here. What these were fitted to instead is the PHOTOGRAPH the owner
## supplied on 2026-09-20 with "I want winter night to look exactly like the photo": a deep-blue,
## heavily-fogged night in which the snow is dark, the air is the brightest thing in the frame, and
## everything more than a hundred metres off is a silhouette. Sampled from it:
##     near ground   rgb(39, 53, 92)
##     mid distance  rgb(47, 63, 107)
##     far haze      rgb(59, 79, 132)
## Note the direction: the photo gets BRIGHTER with distance and the render above gets darker. That
## is the whole look in one number — the haze has to sit above the ground, not below it, which means
## the ground has to come down much further than the fog does.
##
## Re-fit the same way the THEME_TABLE comment demands, by re-rendering and re-measuring, never by
## scaling these by eye:
##     godot --path client/game res://tools/ui_shot.tscn ++ --screen=battle --theme=WINTER --night=1
##         --map=sandbox_winter --map-file=Garadoki/map_garadoki_winter.xml --settle=240
##         --size=1600x900 --out=<png>
## --settle matters: WinterBlizzard's whiteout takes WHITEOUT_FADE_SECONDS to come up, so a default
## battle capture photographs a storm that has not started and measures the wrong fog.
##
## [b]The tints are far less saturated than the photo's own chroma[/b], and that is not a compromise
## — it is what ACES does at this end of the range. The first fit took the photo's linear channel
## ratios literally, 0.187 : 0.331 : 1.0, and rendered the snow at rgb(0, 42, 112): the red channel
## did not merely go dark, it CLIPPED, because the ACES output transform drives a blue that
## saturated straight through the bottom of the gamut. The blue in the picture has to come mostly
## from the haze, which is mixed in linear before the tone mapper sees it, and only a little from
## the light. Same warning the NIGHT_FOG_COLOR comment gives about multiplying the fog, one stop
## further down.
##
## [b]Lifted about a third on the owner's third look[/b] (2026-09-20: *"it should be dark, but not
## very dark"*). The fit against the photograph landed at 0.037 / 0.0445, which reproduced the
## photograph's ground exactly — and a photograph is not a game. At that level a tank's paint,
## which reflects roughly a eighteenth of what snow does, came out at pure black: a silhouette with
## no shape in it. These are the same numbers x1.35, which puts the snow a little above the
## reference and gives the hulls their panels back without taking the night away.
##
## [b]Re-fitted for the Linear frame[/b] (2026-10-10), to draw what the ACES frame drew with the earlier numbers
## (sun 0.050 and ambient 0.060, both tinted 0.85 / 0.82 / 1.0, haze 0.217 / 0.291 / 0.487). ACES deepened the blue
## and the contrast of exactly this range, so the same numbers under Linear were a grey night. Region means of
## sandbox's winter map, old frame against this fit: shade on paving 32 / 35 / 58 against 32 / 36 / 62, lit
## paving 53 / 55 / 86 against 52 / 54 / 87, far haze 43 / 56 / 103 against 43 / 57 / 99, sky 48 / 65 / 114
## against 51 / 66 / 107. The haze colour is simply what the old frame showed for the old constant.
const WINTER_NIGHT_SUN_ENERGY: float = 0.105
const WINTER_NIGHT_SUN_TINT: Color = Color(0.73, 0.70, 1.0)
const WINTER_NIGHT_AMBIENT_ENERGY: float = 0.060
const WINTER_NIGHT_AMBIENT_TINT: Color = Color(0.70, 0.705, 1.0)
## The haze, written rather than lerped: at this theme the night fog lerp below is skipped, because
## the photo's air is a specific colour and reaching it through an 0.85 blend of whatever the map
## authored is a game of chance. This is the photo's far-haze sample.
const WINTER_NIGHT_FOG_COLOR: Color = Color(0.225, 0.352, 0.658)
## How close the haze starts and how far it has closed completely, metres — written over whatever the
## map authored (Garadoki's winter map asks for 60 m … 400 m, a clear day). The density alone cannot
## produce the photo: fog_density is the amount reached at fog_depth_end, so a 400 m ramp leaves
## everything inside the playable area almost unfogged however high the density goes. These two are
## what actually closes the map in to the photo's hundred-or-so metres of visibility, and they are
## the reason the frame can get brighter with distance at all — past WINTER_NIGHT_FOG_END_M every
## surface has become WINTER_NIGHT_FOG_COLOR, which sits about twice the ground's own luminance.
##
## [b]Opened up on the owner's second look[/b] (2026-09-20): *"reduce the fog in the distance a
## little."* The first fit closed the map in at 140 m, which matched the photograph but took more
## of the map away than a player can spare — at the whiteout's peak a surface at the far limit had
## become the haze outright, so anything beyond it was gone rather than dim. 210 m keeps the same
## near-field look (the ramp's first hundred metres are barely changed by moving its end) while
## leaving the far half of a 310 m map readable as silhouettes.
const WINTER_NIGHT_FOG_BEGIN_M: float = 5.0
const WINTER_NIGHT_FOG_END_M: float = 210.0
## The clear-night fog AMOUNT at WINTER_NIGHT_FOG_END_M, before the blizzard touches it. Garadoki's
## winter map authors 0.054, which is a clear day; at that base even a fully closed-in 140 m ramp
## only ever blends 5 % of the haze in and the frame keeps getting DARKER with distance instead of
## brighter. This is the baseline WinterBlizzard's WHITEOUT_DENSITY_SCALE then multiplies, so the
## storm at its peak reaches very nearly 1.0 — a surface at the far limit has become the haze — and
## the map still has its own readable fog for the moment before the whiteout has faded in.
##
## Lowered from 0.30 with the same instruction that opened up the ramp above: 0.30 x the whiteout's
## own x3.2 reached 0.96, i.e. a far surface had become the haze completely. 0.22 lands at 0.70, so
## the distance still washes out but keeps three tenths of whatever is behind it.
const WINTER_NIGHT_FOG_DENSITY: float = 0.22
## How far the haze is allowed to take the SKY as well, and the one term that makes a blizzard's sky
## the same air as its distance. Every other preset in this file leaves the sky alone
## (`fog_sky_affect = 0`, as the reference engine had it), which is right for a clear night: the fog
## is weather near the ground and the stars are above it. A blizzard is the opposite — you cannot
## see the sky through snow that has taken the far half of the map away, and in the owner's
## photograph there is no horizon at all, just the same blue getting slightly brighter as it rises.
##
## [b]It has to be written TWICE, and that is not redundancy.[/b] BattleScreen calls apply() and
## then apply_skybox() (battle.gd:685, :692), and apply_skybox() writes `fog_sky_affect = 0.0`
## unconditionally when it assigns a sky. The first version of this constant was set only in apply()
## and was therefore dead on arrival — the value never survived to a rendered frame, and the only
## reason that was not obvious is that a blizzard's sky is mostly hidden behind the map anyway.
## Below 1.0 by a long way, because there IS a picture behind it worth seeing: at 0.85 the haze was
## 85 % of every sky pixel and `assets/skyboxes/winter_night/` might as well not have been there.
##
## It came down again to 0.35 once that picture stopped needing help. `tools/make_winter_night_sky.ps1`
## now recolours the whole panorama onto a gradient between a dark and a bright version of
## WINTER_NIGHT_FOG_COLOR, so the sky's hue IS this fog's hue at every pixel by construction — the
## blend no longer has to enforce the match, and lowering it lets more of the cloud structure show.
const WINTER_NIGHT_FOG_SKY_AFFECT: float = 0.35
## The depth-fog ramp a map that authors no nearLimit / farLimit gets, metres — battle.tscn's own
## authored pair, so a map with no limits of its own renders exactly as it did when the Environment
## still arrived fresh from the scene file.
const DEFAULT_FOG_BEGIN_M: float = 60.0
const DEFAULT_FOG_END_M: float = 400.0
## #05060a
const SPACE_SKY_TOP: Color = Color(0.019608, 0.023529, 0.039216, 1.0)

# --- Battle look: theme + night mode ----------------------------------------------------------------
## REBUILT 2026-09-18, BY OWNER DECISION, and simplified again the same day on their second pass.
##
## The original system offered a map's own catalog themes (SUMMER / WINTER / SUMMER_NIGHT / SPACE) and
## three "mood presets" in one drop-down; that was deleted and briefly replaced by a season plus a
## separate WEATHER picker (rain / snow / storm / sand). The owner then asked for the weather picker to
## go as well, for STORM to become a fourth THEME, and for night to be a toggle instead. So a battle
## now carries exactly two things:
##
##   THEME  SUMMER, AUTUMN, WINTER, STORM   — always all four, for every map.
##   NIGHT  a bool                          — offered for SUMMER, AUTUMN and WINTER, and NOT for STORM.
##
## The battle list prints the theme next to the map's name — "Sandbox Autumn" — plus a moon icon when
## night is on (scenes/lobby/battle_list/battle_row.gd).
##
## WHY STORM BLOCKS NIGHT: the owner's decision, and it is also the one combination the numbers cannot
## carry. STORM already takes the map to 45 % of its clear-weather ground luma (the measurement below),
## and the night preset multiplies the sun down again on top of that; the two together leave a frame
## with nothing readable in it. theme_allows_night() is the single place that rule lives, and both the
## dialog and BattleScreen ask it rather than testing for STORM themselves.
##
## WHAT THIS FILE DOES AND DOES NOT DO. Every theme here is LIGHT, FOG AND COLOUR ONLY — this file
## never spawns anything, STORM included, and that has not changed. What did change (owner's
## instruction, 2026-09-20, reversing the earlier "no weather systems" one) is that STORM now has a
## second half living somewhere else: scenes/battle/weather/storm_weather.gd draws the rain, flashes
## the lightning and plays the storm, and BattleScreen._apply_storm_weather() switches it on for this
## theme alone. The split is the point — the numbers below stay a pure, testable colour grade that
## tools/ui_shot.gd and gfx_bench can render without a particle system, and the weather is one node
## that can be switched off whole. Do not move particles, overlays or wet-ground shaders in here.
##
## Themes are applied AFTER the map's authored `visual` block and AFTER the space / night branch, and
## every value below is a MULTIPLIER or a TINT — never an absolute. That is deliberate: the 163
## catalog maps are individually calibrated (MAP_LOADER.md), and a theme that wrote absolute energies
## would flatten all of them to the same picture and undo that calibration. Multiplying keeps a dark
## map dark and a bright map bright, and keeps every theme usable on every map.
##
## "fog_force" is the one exception worth naming: the three maps that author fogAlpha 0 (madness,
## madness_old, platform) have no fog to scale, and a storm with perfect visibility is not the look
## asked for, so it switches fog on and gives it a density to scale from.
##
## THE FOG COLOUR IS THE FLAT BACKGROUND, when there is no skybox: a map none of whose skies could be built
## draws a flat background derived from Environment.fog_light_color (GraphicsSettings.plain_sky_color), so a
## theme's "fog_tint" recolours what is behind the map as well as the haze in front of it. A map with the
## dynamic sky takes its theme's sky colours from DynamicSky.THEME_SKY_TABLE instead, which is why no entry
## below carries a sky colour.
const THEME_SUMMER: String = "SUMMER"
const THEME_AUTUMN: String = "AUTUMN"
const THEME_WINTER: String = "WINTER"
const THEME_STORM: String = "STORM"
const THEME_HALLOWEEN: String = "HALLOWEEN"
## The four, in the order the create-battle dialog lists them.
const THEMES: Array[String] = [THEME_SUMMER, THEME_AUTUMN, THEME_WINTER, THEME_STORM]
## The theme a battle gets when none was chosen or the one chosen is not one of THEMES.
const DEFAULT_THEME: String = THEME_SUMMER
## The themes night mode is offered for — everything except STORM (see theme_allows_night()).
## HALLOWEEN is the authored Halloween map's own look and has a night (owner request of 2026-10-15).
const NIGHT_THEMES: Array[String] = [THEME_SUMMER, THEME_AUTUMN, THEME_WINTER, THEME_HALLOWEEN]

## Density a fog-less map is given before its theme multiplier, so "fog_force" has something to
## scale. Equal to fog_density_for_alpha(0.25), the alpha 163 of the 167 maps author.
const LOOK_FORCED_FOG_ALPHA: float = 0.25

## Per theme: sun energy ×, sun colour tint, ambient energy ×, ambient colour tint, fog colour tint,
## fog density ×, and whether fog is forced on.
##
## SUMMER is the identity — a summer battle renders exactly as the map itself was calibrated, which is
## what keeps MAP_LOADER.md's measurements the reference. WINTER is mild on purpose: a map that ships a
## winter variant loads that variant's own geometry and snow textures (CreateBattleDialog resolves it),
## so the tint only has to agree with them, not to invent winter on a summer map. AUTUMN is the
## measured AUTUMN mood preset, carried over unchanged. STORM is the measured STORM weather from the
## one-day-old weather picker, also carried over unchanged — only its name changed.
##
## MEASURED UNDER THE ACES FRAME this game drew until 2026-10-10 — the rows are kept for how the themes stand to
## one another, not as today's levels. The Linear frame lifts every shade (a storm's lit paving is 49 % of a
## summer's now, it was 41 %) and the multipliers were left as they are.
## On the real battle screen at 1600×900 (tools/ui_shot.gd --screen=battle
## --map=sandbox_summer --theme=… [--night=1]), as the mean sRGB luma of three fixed regions of the
## same shot — the tank's hull, a patch of lit ground beside it, and the flat background above the
## wall. Every row below is a render of this build, not an estimate:
##
##                          hull   ground   background
##     SUMMER              17.90    99.37       166.77
##     AUTUMN              14.61    84.27        61.18
##     WINTER              15.70    88.62       135.16
##     STORM                8.05    44.38        16.77
##     SUMMER + night      14.90    80.77        15.49
##     AUTUMN + night      12.20    68.62        10.39
##     WINTER + night      13.29    72.53        14.06
##     STORM  + night       8.03    44.37        16.77   ← night correctly ignored: = STORM
##
## and, on the same map's own authored night file (Garadoki/map_garadoki.xml), which is what the night
## toggle actually loads for the eight maps that ship one:
##     night file, toggle off   4.35   25.51   0.00
##     night file, toggle on    4.35   25.51   0.00   ← no double darkening: identical
##
## Three things those numbers are the evidence for. STORM takes the ground to 45 % of SUMMER's level —
## darker than any look this game has shipped before (the deleted mood presets bottomed out around
## 53 %), which is deliberate for a storm and is why night is not offered on top of it. Night mode on
## a map with no night art is a dusk, not a night: 81 % of SUMMER's ground against the 26 % of a real
## night map, because it is the night preset over daylight art rather than art that was drawn dark.
## And the last pair is what says the "fold both night sources into one branch" rule in apply() works.
##
## Re-fit by re-running that command and re-measuring, never by scaling these by eye: the response is
## strongly sublinear, because ACES's toe compresses exactly this range, so a big ambient multiplier
## buys only a little luma — and the background responds roughly as the fog colour cubed, which is how
## the first attempt at the night horizon rendered it at 2.6 instead of the 42 it was guessed to be.
const THEME_TABLE: Dictionary = {
	THEME_SUMMER: {
		"sun_energy": 1.0, "sun_tint": Color(1.0, 1.0, 1.0),
		"ambient_energy": 1.0, "ambient_tint": Color(1.0, 1.0, 1.0),
		"fog_tint": Color(1.0, 1.0, 1.0), "fog_density": 1.0, "fog_force": false,
	},
	THEME_AUTUMN: {
		"sun_energy": 0.95, "sun_tint": Color(1.0, 0.88, 0.68),
		"ambient_energy": 1.0, "ambient_tint": Color(1.0, 0.92, 0.78),
		"fog_tint": Color(0.86, 0.72, 0.50), "fog_density": 1.25, "fog_force": false,
	},
	THEME_WINTER: {
		"sun_energy": 0.95, "sun_tint": Color(0.88, 0.93, 1.0),
		"ambient_energy": 1.1, "ambient_tint": Color(0.88, 0.94, 1.0),
		"fog_tint": Color(0.88, 0.92, 1.0), "fog_density": 1.1, "fog_force": false,
	},
	# The dark one, and the only theme where visibility is the point: the sun is nearly gone and the
	# fog is dense enough to close the map in. The ambient multiplier is what keeps the tank readable.
	THEME_STORM: {
		"sun_energy": 0.30, "sun_tint": Color(0.66, 0.70, 0.78),
		"ambient_energy": 1.30, "ambient_tint": Color(0.72, 0.76, 0.86),
		"fog_tint": Color(0.46, 0.49, 0.55), "fog_density": 2.8, "fog_force": true,
	},
}

## fog_density = fogAlpha^FOG_ALPHA_EXPONENT × FOG_DENSITY_SCALE. Both numbers are fitted to
## measurements of Godot's own depth fog, not derived from a gamma exponent.
##
## What the engine does, measured with two synthetic renders (an unshaded screen-wide gradient gives
## the chain's transfer curve, an unshaded ground plane its fog ramp):
##   * amount(d) = smoothstep(fog_depth_begin, fog_depth_end, d) ^ fog_depth_curve × fog_density, so
##     fog_density is the amount reached at fog_depth_end and the ramp is a smoothstep, not the
##     original's straight line. No fog_depth_curve can undo that: smoothstep deviates from the line
##     by ±10 % of the ramp symmetrically (+ above the middle, − below), while pow() only bends one
##     way. That alone costs ±2.6 pp of blend at fogAlpha 0.25 and ±7 pp at 0.7.
##   * the colour is mixed into the linear radiance and tone-mapped afterwards, and fog_light_color
##     is an sRGB colour like every other Color property. So the perceived blend depends both on how
##     bright the surface already is and on WHICH CURVE the frame carries — which the original's
##     gamma-space blend did not.
##
## The two numbers are therefore fitted so that the worst |measured − original| over the whole ramp is
## as small as it can be over the four maps that carry fog: skyscrapers/space and silence_moon/space
## (fogAlpha 0.25 over dark hulls), montecarlo (0.25 over mid-tones) and iran (0.7). Measured per
## 10 m depth bin of the survey's aerial camera as the median sRGB-space blend
## (rendered − unfogged) · (fogColor − unfogged) / |fogColor − unfogged|², against the original's
## clamp((d − near) / (far − near), 0, 1) × fogAlpha, with a depth render of the same camera giving
## each pixel's distance (worst bin per map, ≥ 2,000 samples).
##
## UNDER THE LINEAR FRAME (2026-10-10) the conversion is plain arithmetic rather than a search: the density a
## that makes the linear mix equal the original's display-space blend f over a surface c and a haze F is
##     a = (to_linear(c(1−f) + F·f) − to_linear(c)) / (to_linear(F) − to_linear(c))
## For a mid-tone surface (0.45) under sandbox's haze that is 0.17-0.21 per channel at fogAlpha 0.25, and
## 0.62-0.66 under iran's at 0.7 (0.12 over a dark surface, 0.26 over a bright one: the residue no single
## number removes). fogAlpha^1.25 gives 0.177 and 0.640, and 1 at 1, where the surface is the haze.
## Checked on sandbox: a house past the far limit renders 85 / 111 / 122, the original's blend of the same
## unfogged pixel is 87 / 110 / 120.
## The fits this replaces: 0.52 × a^1.5 under Filmic 1.0, 0.30 × a^1.3 under ACES at exposure 1.2 — a tone
## curve that brightens a pale haze needs far less of it.
##
## The ramp itself still differs: Godot's is a smoothstep, the original's a straight line (±2.6 pp of blend
## at fogAlpha 0.25, ±7 pp at 0.7, worst around 0.8 of the range — no fog_depth_curve can undo it).
const FOG_ALPHA_EXPONENT: float = 1.25
const FOG_DENSITY_SCALE: float = 1.0

## visual key of the skybox's own rotation, read by skybox_revolution_speed(). Radians per second:
## the three maps that use it ask for 0.015, a full turn in about seven minutes, which is the slow
## drift the original space maps show; read as revolutions per second the same number would spin the
## star field round in 24 s, which it plainly does not.
const VISUAL_REVOLUTION_SPEED_KEY: String = "skyboxRevolutionSpeed"

## The six faces of a cube skybox, the names the shader's uniforms and LEGACY_SKYBOX_FILES use.
const SKYBOX_FACES: PackedStringArray = ["top", "bottom", "front", "back", "left", "right"]

# --- The sky (docs/GRAPHICS_SPEC.md §1) ---------------------------------------------------------
## What apply_skybox() put behind a map; sky_source() answers it for a given Environment.
##
## THREE SKIES, by owner decision (2026-10-13, "bring back old legacy (original tanki) skyboxes"): six-face
## cube skyboxes for every map but WINTER NIGHT — the space maps' too, from the legacy `space` folder — and WINTER
## NIGHT's single panorama picture. A map whose skybox cannot be
## built gets SKY_SOURCE_NONE — a flat background colour — and nothing else.
##
## History worth knowing: every skybox but space mode's was deleted on 2026-09-18; the physical atmosphere
## shader filled the gap that day; the realtime DynamicSky replaced it on 2026-10-03, was dropped for these
## legacy pictures on 2026-10-09, came back on 2026-10-10 and was replaced by them again on 2026-10-13. Its code
## (sky/dynamic_sky.gd, their tools) is still in the tree, and SKY_SOURCE_DYNAMIC is the
## value its owners test for; apply_skybox() no longer writes it. The space maps' drawn background is still
## SpaceSky's canvas aurora (sky/space_aurora_canvas.gdshader), which is not a Sky.
const SKY_SOURCE_NONE: int = 0
const SKY_SOURCE_CUBE_FACES: int = 1
## The realtime dynamic sky (DynamicSky). Not put behind any map since 2026-10-13; the value stays for the
## code that asks for it (BattleScreen, tools/map_preview.gd, the sky tools).
const SKY_SOURCE_DYNAMIC: int = 2
## A single baked panorama picture behind a `PanoramaSkyMaterial` — currently just WINTER NIGHT's sky
## (owner's instruction, 2026-09-20; see `assets/skyboxes/winter_night/README.md`). Unlike the
## cube-face sky this is not a pixel-fidelity reproduction of an original-game screenshot, so it
## carries none of that path's tonemap pre-inversion machinery — it is tonemapped by the frame
## exactly like everything else in it, the way a plain skybox texture is in an ordinary Godot project.
const SKY_SOURCE_PANORAMA: int = 3
## Human-readable names, in SKY_SOURCE_* order (tools and reports).
const SKY_SOURCE_NAMES: PackedStringArray = ["none", "cube_faces", "dynamic", "panorama"]

## --- The legacy skyboxes -------------------------------------------------------------------------
## The six numbered JPEGs of the original client's skybox folders, copied from Desktop/protlvk-bin-main/
## data/assets/skyboxes into client/gamedata/protlvk_data/assets/skyboxes/<folder>/ (the folder the
## [game] tanks/data_folder setting points at; the data pack ships it). Every map file names its skybox
## ("Hills", "Mountains Night", "Iran Winter", "Brazil" …); legacy_skybox_folder() turns that name into one of
## the folders, and only a folder that exists is ever offered.
##
## WHICH FILE IS WHICH FACE, MEASURED on 2026-10-09: the space skybox exists both as the store's six faces
## (skyboxes.json) and as space/01..06.jpg, and a 32×32 comparison of all 36 pairs finds each numbered file's
## twin at a mean difference of 0.0000–0.0001 (the next best is 0.11): 01 = right, 02 = back, 03 = left,
## 04 = front, 05 = top, 06 = bottom. Every skybox of the set shares that layout, so the shader's cube-cross
## UVs and SKYBOX_HEADING_SIGN carry over unchanged.
const LEGACY_SKYBOX_FOLDER_SETTING: String = "game/tanks/data_folder"
const LEGACY_SKYBOX_SUBPATH: String = "assets/skyboxes"
const LEGACY_SKYBOX_FILES: Dictionary = {
	"top": "05.jpg", "bottom": "06.jpg", "front": "04.jpg", "back": "02.jpg", "left": "03.jpg", "right": "01.jpg",
}
## Map-file skybox names that are spelled differently in the folders ("Brazil" is Rio de Janeiro).
const LEGACY_SKYBOX_ALIASES: Dictionary = {"brazil": "rio"}
## A night battle on a day map swaps "<folder>" for "<folder>_night" when that folder exists.
const LEGACY_SKYBOX_NIGHT_SUFFIX: String = "_night"

## The one sky PICTURE, and panorama_sky_path() below is the one place that decides whether a battle
## gets it. WINTER by NIGHT is the pair with a blizzard running under it, and a clear sky full of stars
## over a blizzard is the one thing in the frame nobody would believe — see the README beside it.
const WINTER_NIGHT_PANORAMA_PATH: String = "res://assets/skyboxes/winter_night/winter_night_sky.png"

## Sampler uniform per face: face_top, face_bottom, …
const SKYBOX_UNIFORM_PREFIX: String = "face_"
const SKYBOX_HEADING_UNIFORM: StringName = &"heading_sign"
## The tone-mapping chain the sky shader pre-inverts, read off the Environment GraphicsSettings has
## just written (see _set_sky_uniforms()).
const SKYBOX_TONEMAP_WHITE_UNIFORM: StringName = &"tonemap_white"
const SKYBOX_TONEMAP_EXPOSURE_UNIFORM: StringName = &"tonemap_exposure"
## Which curve to undo: TONEMAP_CURVE_NONE / _FILMIC / _ACES below.
const SKYBOX_TONEMAP_CURVE_UNIFORM: StringName = &"tonemap_curve"
const TONEMAP_CURVE_NONE: int = 0
const TONEMAP_CURVE_FILMIC: int = 1
const TONEMAP_CURVE_ACES: int = 2
## The map's fog over a cube skybox (sync_sky_fog()). The original fogged its skybox: TextureMaterial draws a
## SkyBox as texel × (1 − fogAlpha) + fogColor × fogAlpha, one amount over the whole sky, which is what joins the
## fogged far end of a map to the sky behind it.
## What the battle's THEME does to a legacy skybox: the fair-weather pictures would stand a blue summer sky
## behind STORM's grey fog and sunless light. Per theme, the shader's two uniforms (sky_saturation, sky_gain); a
## theme the table does not hold — every one but STORM — leaves the picture exactly as it is. A space map's
## store sky is never graded.
const SKYBOX_SATURATION_UNIFORM: StringName = &"sky_saturation"
const SKYBOX_GAIN_UNIFORM: StringName = &"sky_gain"
const SKY_GRADE_TABLE: Dictionary = {
	THEME_STORM: {"saturation": 0.25, "gain": 0.45},
}
const SKYBOX_FOG_COLOR_UNIFORM: StringName = &"sky_fog_color"
const SKYBOX_FOG_AMOUNT_UNIFORM: StringName = &"sky_fog_amount"
## +1 = the "front" face stands in Tanki +Y. Verified against the maps' own reference screenshots:
## polygon_night's aerial view (yaw 122°, Mountains Night) shows the jagged ridge on the right and
## the soft ridge on the left exactly as the reference does; −1 (a 180° turn about the up axis) puts
## empty haze there, and deck9_summer's overview then loses the mountains behind the station.
const SKYBOX_HEADING_SIGN: float = 1.0

## The frame's tone mapper, run backwards. Shared by SKYBOX_SHADER_CODE (which needs it so a JPEG
## face reaches the screen 1:1) and by the aurora's panorama, which is baked through the same curve
## in GDScript (_tonemap_inverse_table()) because the shader the owner supplied samples its
## equirectangular texture straight into COLOR. tonemap_curve picks the curve; both branches are
## exact inverses of Godot's own tonemap.glsl, and TONEMAP_CURVE_NONE passes the colour through for
## a Linear frame. The measurements behind them are in SKYBOX_SHADER_CODE's comment below.
const SKY_TONEMAP_SHADER_CODE: String = """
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
"""

## Six faces of a cube cross sampled from EYEDIR. Godot (x, y up, −z forward) becomes Tanki
## (x, y, z up) as t = (x, −z, y); faces are top +Z, bottom −Z, front +Y, right +X, back −Y,
## left −X, each with the cube-cross u/v of the original textures.
##
## TONE MAPPING. The background is not lit, and its fog is the shader's own (sky_fog_amount; the engine's
## fog_sky_affect is pinned to 0 below), but Godot still tone-maps the whole frame, background included.
## The frame is Linear since 2026-10-10 and the inverse below is then the colour itself; the curves stay for
## a frame that is given one again. Measured on this machine (isolated 4.7.2 project:
## a sky shader sampling a flat sRGB texture, BG_SKY; the 256-step ramp read back off the rendered
## framebuffer) Filmic at exposure 1.0 lifts every mid-tone and compresses the top end:
##     texel   0   16   32   64   96  128  160  192  224  255
##     plain   0   19   37   80  123  162  194  220  240  255   (worst +35 levels, at texel 133)
## so the sky rendered brighter and visibly lower-contrast than the source JPEG on all 167 maps, and
## cloud tops, sun discs and nebulae flattened together. The curve is inverted here instead, in the
## only place where the result is a picture rather than a radiance:
##   * Filmic is a rational quadratic normalised by the white point (tonemap.glsl, exposure_bias 2.0
##     baked into A and B), so the inverse is closed-form — one quadratic, filmic_inverse() below.
##   * ACES (GRAPHICS_SPEC §2 moved the frame onto it) is the BakingLab fit Godot ships: an input
##     matrix with exposure_bias 1.8 baked in, a per-channel rational quadratic, an output matrix and
##     a division by the tone-mapped white point. Every step is invertible in closed form, so
##     aces_inverse() below runs them backwards — the numeric inverses of the two 3×3 matrices are
##     written out as dot products so no transpose convention can be got wrong.
##   * COLOR is divided by the exposure afterwards, because Godot multiplies by it before the curve.
##   * AT_CUBEMAP_PASS is left alone on purpose. That pass fills the Sky's radiance cubemap, which is
##     what AMBIENT_SOURCE_SKY and reflections read — a radiance source, not a picture, and the
##     daylight calibration above was measured with the plain decoded texel in it. Measured with the
##     same isolated project (a grey quad lit by ambient only, sky_contribution 1.0, sky texel 128):
##     plain renders background 162 / quad 78; inverting everywhere renders 128 / 57 (the ambient
##     drops 27 %, which would have moved every surface on every map); inverting everything except
##     the cubemap pass renders 128 / 78 — the corrected sky with the ambient untouched.
## Measured again after ACES landed, the face-centre of all six faces of 13 skyboxes against the
## source JPEG (isolated project, fov 20° square camera on each face centre, 78 samples):
##     no inversion, ACES frame   worst 46 levels, mean 10.3 … 38.3 per skybox
##     ACES inverted              worst 11 levels (urban's saturated zenith blue), mean 0.0 … 5.2
##     Filmic inverted (the same test, for reference)   worst 8, mean 0.0 … 3.3
## The residue that both curves share (hills 4, mountains 6, desert 7, rio 6) is the probe camera's
## own linear filtering, not the curve: the two tone mappers return the same numbers there. ACES is
## a little worse only where a display colour is outside what its fitted RRT/ODT pair can reproduce
## at all (urban's 0.035/0.412/0.988 zenith), which no inverse can recover.
const SKYBOX_SHADER_CODE: String = """
shader_type sky;

uniform sampler2D face_top : source_color, filter_linear, repeat_disable;
uniform sampler2D face_bottom : source_color, filter_linear, repeat_disable;
uniform sampler2D face_front : source_color, filter_linear, repeat_disable;
uniform sampler2D face_back : source_color, filter_linear, repeat_disable;
uniform sampler2D face_left : source_color, filter_linear, repeat_disable;
uniform sampler2D face_right : source_color, filter_linear, repeat_disable;
uniform float heading_sign = 1.0;
// The battle theme's grade (SKY_GRADE_TABLE): 1 / 1 is the picture as it is, which is every theme but STORM.
uniform float sky_saturation : hint_range(0.0, 1.0) = 1.0;
uniform float sky_gain : hint_range(0.0, 2.0) = 1.0;
// The map's fog over the sky (sync_sky_fog()): the display colour of the haze and how much of it, 0 = none.
uniform vec3 sky_fog_color = vec3(1.0);
uniform float sky_fog_amount : hint_range(0.0, 1.0) = 0.0;
""" + SKY_TONEMAP_SHADER_CODE + """
vec3 sky_to_display(vec3 linear) {
	return mix(linear * 12.92, 1.055 * pow(max(linear, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), linear));
}

vec3 sky_to_linear(vec3 display) {
	return mix(display / 12.92, pow((display + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), display));
}

// OpenGL 3.3 Core (rendering/gl/README.md "Sky"): the faces are read as stored, with no sRGB decode, and COLOR is taken
// as encoded: the engine decodes it with a cubic, tone-maps it and encodes it again (drivers/gles3/shaders/sky.glsl). So
// the faces are decoded exactly first, everything below runs on the linear values Vulkan's sampler gives, and what is
// shown is handed over as the value the engine's own steps turn into exactly Vulkan's display colour.
#include "res://rendering/gl/gl_encoding.gdshaderinc"

void sky() {
	vec3 t = vec3(EYEDIR.x, -EYEDIR.z, EYEDIR.y);
	t.xy *= heading_sign;
	vec3 a = abs(t);
	vec3 c;
	if (a.z >= a.x && a.z >= a.y) {
		if (t.z > 0.0) {
			c = texture(face_top, vec2(0.5 + 0.5 * t.x / a.z, 0.5 + 0.5 * t.y / a.z)).rgb;
		} else {
			c = texture(face_bottom, vec2(0.5 + 0.5 * t.x / a.z, 0.5 - 0.5 * t.y / a.z)).rgb;
		}
	} else if (a.y >= a.x) {
		if (t.y > 0.0) {
			c = texture(face_front, vec2(0.5 + 0.5 * t.x / a.y, 0.5 - 0.5 * t.z / a.y)).rgb;
		} else {
			c = texture(face_back, vec2(0.5 - 0.5 * t.x / a.y, 0.5 - 0.5 * t.z / a.y)).rgb;
		}
	} else {
		if (t.x > 0.0) {
			c = texture(face_right, vec2(0.5 - 0.5 * t.y / a.x, 0.5 - 0.5 * t.z / a.x)).rgb;
		} else {
			c = texture(face_left, vec2(0.5 + 0.5 * t.y / a.x, 0.5 - 0.5 * t.z / a.x)).rgb;
		}
	}
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	c = sky_to_linear(c);
#endif
	// The theme's grade, in both passes, so a graded sky lights and reflects the way it looks.
	float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
	c = mix(vec3(luma), c, sky_saturation) * sky_gain;
	// Pre-invert the frame's tone mapper, so the JPEG reaches the screen 1:1 — but never in the
	// radiance-cubemap pass, which feeds the ambient light and the reflections (see above).
	if (!AT_CUBEMAP_PASS) {
		// The haze, mixed the way the original mixed it: on display values, the same amount over the whole sky.
		if (sky_fog_amount > 0.0) {
			c = sky_to_linear(mix(sky_to_display(c), sky_fog_color, sky_fog_amount));
		}
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
		c = tonemap_inverse(gl_engine_encode_inverse(sky_to_display(c)));
#else
		c = tonemap_inverse(c);
#endif
	}
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	c = gl_from_linear(c);
#endif
	COLOR = c;
}
"""

## Built skies by source: "store|<data folder>|<skybox name>" for the space maps' cube faces, "legacy|<folder path>"
## for the other maps' (so "Hills" and "hills" share one), "panorama|<path>" for the winter night; shared by every
## screen and tool in the process. A source that cannot be built is cached as null, so its warning is pushed once
## and the map falls back without retrying the files. Released by clear_sky_cache().
static var _sky_cache: Dictionary = {}
## Warning keys already pushed, so an unresolved name is reported once per process and not once per
## map load (map_check --all loads 167 maps and clears the asset cache between them).
static var _warned: Dictionary = {}
## The one compiled sky shader (all skyboxes share it).
static var _sky_shader: Shader = null
## Environment instance id → SKY_SOURCE_*: what apply_skybox() last put behind that Environment.
static var _environment_sky_sources: Dictionary = {}
## Environment instance id → the ambient energy apply() wrote into it, recorded before
## GraphicsSettings is handed the Environment (and therefore before NO_SUN_AMBIENT_SCALE can touch
## it). apply_skybox() needs that number when it writes the ambient mix, without re-deriving apply()'s
## own theme branch, and it cannot read it off the Environment afterwards.
## Pruned with _environment_sky_sources.
static var _environment_ambient_energies: Dictionary = {}


## Applies [param visual] and the [param map_theme] preset ("summer_day", "SUMMER_NIGHT", "space", …:
## any spelling containing "night" or "space") to [param environment] and [param sun], and then the
## battle's own look on top: [param battle_theme] (one of THEMES) and [param night] (the night-mode
## toggle), which the player chose in the create-battle dialog and the server carries on the battle
## record.
##
## [param map_theme] is the MAP FILE's own theme, from its JSON — it says whether this is a space or a
## night map and nothing else. [param battle_theme] is the theme the battle was created with. They are
## different things and are deliberately separate parameters: a map that ships only a space variant is
## still a space map whatever theme was picked for the battle.
##
## [param night] and a map file that is itself a night map do the SAME thing, and the branch below
## folds them into one test, so a battle whose night toggle resolved to the map's own night variant is
## darkened once rather than twice. STORM ignores [param night] altogether: theme_allows_night() is
## the rule, the dialog does not offer the toggle there, and this enforces it whatever a caller passes.
static func apply(environment: Environment, sun: DirectionalLight3D, visual: Dictionary, map_theme: String,
		battle_theme: String = "", night: bool = false) -> void:
	if environment == null or sun == null:
		return
	var sky_material: ProceduralSkyMaterial = null
	if environment.sky != null:
		sky_material = environment.sky.sky_material as ProceduralSkyMaterial

	# The calibrated chain, written here rather than left to each caller's scene resource, so the
	# battle screen and both map_preview modes light a map identically. The tone mapper is
	# GraphicsSettings' (GRAPHICS_SPEC §2) — written here as well as by apply_to_environment() below,
	# so an Environment is already on the right curve before that call.
	environment.tonemap_mode = GraphicsSettings.tonemap_mode()
	environment.tonemap_exposure = GraphicsSettings.tonemap_exposure()
	environment.tonemap_white = GraphicsSettings.tonemap_white()
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_sky_contribution = AMBIENT_SKY_CONTRIBUTION
	environment.ambient_light_energy = DAY_AMBIENT_ENERGY
	# An Environment is reused from map to map (and the deleted weather presets used to dim it), so it
	# is written unconditionally rather than left at whatever the previous map put there.
	environment.background_energy_multiplier = 1.0
	# nearLimit / farLimit are depth limits, so the map's fog is always depth fog. The curve is pinned
	# here because fog_density_for_alpha() is fitted against Godot's plain smoothstep ramp: a caller's
	# scene resource must not be able to change the ramp's shape.
	environment.fog_mode = Environment.FOG_MODE_DEPTH
	environment.fog_depth_curve = 1.0

	# The sun's energy is written like the ambient's above, so a sun reused from map to map never keeps the last
	# map's; the map's two colours then put the original's light rule on both.
	sun.light_energy = DAY_SUN_ENERGY
	if visual.has("lightColor") and visual.has("shadowColor"):
		_write_light(environment, sun, _rgb(int(visual["lightColor"])), _rgb(int(visual["shadowColor"])))
	if visual.has("fogColor"):
		var fog_color: Color = _rgb(int(visual["fogColor"]))
		environment.fog_light_color = fog_color
		if sky_material != null:
			sky_material.sky_horizon_color = fog_color
			sky_material.ground_horizon_color = fog_color
	# The engine's own sky fog stays off: the cube skybox mixes the haze in itself (sync_sky_fog()).
	environment.fog_sky_affect = 0.0
	# Depth fog: fog_density is the amount reached at fog_depth_end and Godot mixes it in linear space,
	# so fogAlpha (a gamma-space blend) has to be converted. fogAlpha alone also decides whether fog is
	# on at all:
	# the only maps that ask for 0 are three of the five space ones (madness, madness_old, platform),
	# while silence_moon/space and skyscrapers/space carry the same 0.25 fog block as montecarlo and
	# must render with it.
	var fog_alpha: float = float(visual.get("fogAlpha", 0.0))
	environment.fog_enabled = fog_alpha > 0.0
	# Recorded as well as written: GraphicsSettings' Fog row overwrites fog_enabled, and has to know what
	# the map asked for to give it back (GraphicsSettings.FOG_AUTHORED_META).
	environment.set_meta(GraphicsSettings.FOG_AUTHORED_META, fog_alpha > 0.0)
	environment.fog_density = fog_density_for_alpha(fog_alpha)
	# The ramp, written unconditionally for the same reason background_energy_multiplier above is:
	# one Environment serves every map a screen loads, and a map whose visual block omits the two
	# limits used to keep the PREVIOUS map's ramp. That was invisible while the fallback was
	# battle.tscn's own 60 m ... 400 m and every map that set the pair set something like it; it
	# stopped being invisible when WINTER NIGHT started writing 4 m ... 140 m over it
	# (WINTER_NIGHT_FOG_BEGIN_M), which would follow the Environment to the next map as a wall of fog
	# ten metres from the camera.
	environment.fog_depth_begin = DEFAULT_FOG_BEGIN_M
	environment.fog_depth_end = DEFAULT_FOG_END_M
	if visual.has("nearLimit") and visual.has("farLimit"):
		var near_meters: float = maxf(float(visual["nearLimit"]) * UNITS_TO_METERS, 0.0)
		var far_meters: float = maxf(float(visual["farLimit"]) * UNITS_TO_METERS, near_meters + 1.0)
		environment.fog_depth_begin = near_meters
		environment.fog_depth_end = far_meters
	if visual.has("angleX") and visual.has("angleZ"):
		var sun_basis: Basis = TankiSpace.to_godot_basis(Vector3(float(visual["angleX"]), 0.0, float(visual["angleZ"])))
		# Keep the sun above the horizon whatever convention the angles used.
		if (-sun_basis.z).y > SUN_BELOW_HORIZON_LIMIT:
			sun_basis = sun_basis.rotated(sun_basis.x, PI)
		if (-sun_basis.z).y <= SUN_BELOW_HORIZON_LIMIT:
			sun.basis = sun_basis

	var applied_theme: String = normalize_theme(battle_theme)
	var theme_key: String = map_theme.strip_edges().to_lower()
	# Every night there is, in one branch: the map FILE is a night map (the eight SUMMER_NIGHT catalog entries,
	# which the night choice resolves to when the map has one — their art is drawn for the dark, and the light rule
	# draws their own colours as they are), or the battle asked for night on a theme that allows it (a day map
	# darkened by the night preset, standing under its "<skybox> Night" picture), or it is WINTER NIGHT, whose
	# panorama, fog and blizzard were fitted as one fixed look. One branch is what stops a night map picked by the
	# night choice from being darkened twice.
	var map_is_night: bool = theme_key.contains("night")
	var night_applied: bool = false
	if theme_key.contains("space"):
		if sky_material != null:
			sky_material.sky_top_color = SPACE_SKY_TOP
	elif map_is_night or (night and theme_allows_night(applied_theme)):
		night_applied = true
		if not map_is_night:
			# The day's two energies were put on first (and the day's colours through the rule above): the night's colours go
			# through the same rule from the same start, so a day map at night is what its night file would have drawn.
			sun.light_energy = DAY_SUN_ENERGY
			environment.ambient_light_energy = DAY_AMBIENT_ENERGY
			_write_light(environment, sun, NIGHT_LIGHT_COLOR, NIGHT_SHADOW_COLOR)
		if sky_material != null:
			sky_material.sky_top_color = NIGHT_SKY_TOP

	# …and the battle's own theme on top of whichever of those fired, so "autumn at night" is the
	# autumn warmth over the night lighting rather than one instead of the other. It is all multipliers
	# and tints, so a space or night map keeps the branch above.
	_apply_look(environment, sun, sky_material, THEME_TABLE, applied_theme)

	# WINTER NIGHT takes its own preset instead of what the two blocks above just produced — see the
	# WINTER_NIGHT_* constants for the measurements. Written, not multiplied: the shared night preset
	# and the WINTER row of THEME_TABLE were each fitted for their own job (a dark map, a cold map)
	# and the product of the two is neither. This is the last word on the lighting for this one pair.
	var winter_night: bool = night_applied and applied_theme == THEME_WINTER
	if winter_night:
		sun.light_energy = WINTER_NIGHT_SUN_ENERGY
		sun.light_color = WINTER_NIGHT_SUN_TINT
		environment.ambient_light_energy = WINTER_NIGHT_AMBIENT_ENERGY
		environment.ambient_light_color = WINTER_NIGHT_AMBIENT_TINT
		if environment.fog_enabled:
			environment.fog_light_color = WINTER_NIGHT_FOG_COLOR
			environment.fog_depth_begin = WINTER_NIGHT_FOG_BEGIN_M
			environment.fog_depth_end = WINTER_NIGHT_FOG_END_M
			environment.fog_density = WINTER_NIGHT_FOG_DENSITY
			environment.fog_sky_affect = WINTER_NIGHT_FOG_SKY_AFFECT

	# The night horizon: a DAY map darkened by the night choice takes the authored nights' haze, NIGHT_HAZE_COLOR, over
	# the theme's own fog tint (after it, so a theme's tint cannot lift the night's horizon). An authored night map keeps
	# the dark fogColor it carries, and WINTER NIGHT has its own haze just above.
	if night_applied and not map_is_night and applied_theme != THEME_WINTER:
		environment.fog_light_color = NIGHT_HAZE_COLOR

	# The ambient energy this map authored, remembered before GraphicsSettings can multiply it: it is
	# what apply_skybox() writes back when it sets the ambient mix, and it is recorded rather than
	# re-derived so the theme branch above stays the only place that decides it.
	_prune_environment_sky_sources()
	_environment_ambient_energies[environment.get_instance_id()] = environment.ambient_light_energy

	# The player's GRAPHICS choices go on top of the map's own values (skybox, fog, shadows, sun),
	# here rather than one frame later, so the map's first rendered frame is already what the player
	# asked for. It re-reads the ambient energy written just above, so the night preset is kept.
	GraphicsSettings.apply_to_environment(environment, sun)


## Whether [param map_theme] is one of the space maps — the same "contains 'space'" test apply() and
## apply_skybox() use to pick the space lighting and, now, the only skybox left in the game. The five
## catalog entries it matches are madness/space, madness_old/space, silence_moon/space,
## platform/space and skyscrapers/space. Shared by BattleScreen and tools/map_preview.gd, which put
## the aurora canvas background (SpaceSky) behind exactly these maps.
##
## It reads the MAP FILE's own theme, never the battle's theme: picking "winter" for a battle on a
## space map does not stop it being a space map.
static func is_space_theme(map_theme: String) -> bool:
	return map_theme.strip_edges().to_lower().contains("space")


## [param theme] as one of THEMES, or DEFAULT_THEME when it is empty or unknown.
static func normalize_theme(theme: String) -> String:
	var wanted: String = theme.strip_edges().to_upper()
	return wanted if THEMES.has(wanted) or wanted == THEME_HALLOWEEN else DEFAULT_THEME


## Whether night mode is offered for [param theme] — true for SUMMER, AUTUMN and WINTER, false for
## STORM. THE ONE PLACE THIS RULE LIVES: CreateBattleDialog disables the toggle from it, BattleScreen
## reads the battle's night flag through it, and apply() gates the night branch on it, so the three can
## never disagree about what "storm at night" means. See the NIGHT_THEMES comment for why storm is out.
static func theme_allows_night(theme: String) -> bool:
	return NIGHT_THEMES.has(normalize_theme(theme))


## Whether this map is dark when the battle starts — the MAP FILE is one of the SUMMER_NIGHT catalog
## entries, or the battle asked for night on a theme that allows it. A SPACE map is never "night" in
## this sense: it has its own preset, its own skybox and its own background. With only the map's own
## theme given (the defaults) it answers the narrower question "is this map FILE a night map".
static func is_night_map(map_theme: String, battle_theme: String = "", night: bool = false) -> bool:
	var theme_key: String = map_theme.strip_edges().to_lower()
	if theme_key.contains("space"):
		return false
	return theme_key.contains("night") or (night and theme_allows_night(battle_theme))


## WHICH sky picture apply_skybox() will draw for this battle, or "" for none — THE ONE PLACE THIS
## RULE LIVES. Only one pair has a picture: WINTER by night (see WINTER_NIGHT_PANORAMA_PATH). A space
## map never gets one whatever the battle theme says — it has its own cube-face sky.
static func panorama_sky_path(map_theme: String, battle_theme: String = "", night: bool = false) -> String:
	if is_space_theme(map_theme):
		return ""
	# "look" rather than "theme": a var named `theme` shadows Control.theme (validator rule F).
	var look: String = normalize_theme(battle_theme)
	if look == THEME_WINTER and is_night_map(map_theme, battle_theme, night):
		return WINTER_NIGHT_PANORAMA_PATH
	return ""


## Multiplies [param key]'s entry of [param table] (THEME_TABLE) onto an already-lit Environment and
## sun. A key the table does not hold does nothing at all, and SUMMER's entry is the identity, so both
## leave the map exactly as its own `visual` block lit it.
##
## It is still written as "a table and a key" rather than inlined, because everything in it is pure
## multipliers and tints and that is what makes it safe to run over the map's own calibration.
static func _apply_look(environment: Environment, sun: DirectionalLight3D,
		sky_material: ProceduralSkyMaterial, table: Dictionary, key: String) -> void:
	if key.is_empty() or not table.has(key):
		return
	var values: Dictionary = table[key]
	sun.light_energy *= float(values["sun_energy"])
	sun.light_color *= Color(values["sun_tint"])
	environment.ambient_light_energy *= float(values["ambient_energy"])
	environment.ambient_light_color *= Color(values["ambient_tint"])
	# Fog first has to exist: a map that authored none has nothing for the multiplier to act on, and a
	# storm you can see across is not a storm.
	if not environment.fog_enabled and bool(values["fog_force"]):
		environment.fog_enabled = true
		environment.set_meta(GraphicsSettings.FOG_AUTHORED_META, true)
		environment.fog_density = fog_density_for_alpha(LOOK_FORCED_FOG_ALPHA)
	if environment.fog_enabled:
		environment.fog_light_color *= Color(values["fog_tint"])
		environment.fog_density *= float(values["fog_density"])
	# Only a map whose skybox failed to resolve still has one of these; the fog colour is what the flat
	# background is derived from anyway, so the two agree either way.
	if sky_material != null:
		sky_material.sky_horizon_color = environment.fog_light_color
		sky_material.ground_horizon_color = environment.fog_light_color


## Puts a sky behind the map, one of three (sky_source() says which):
##   * a SPACE map (is_space_theme([param map_theme])) builds its cube faces from the legacy `space` folder
##     ([param _data_folder] is only kept so the callers need not change). They are its background, its ambient source and
##     its reflection source, and BattleScreen draws SpaceSky's canvas aurora in front of them;
##   * WINTER NIGHT (panorama_sky_path()) gets its single panorama picture;
##   * EVERY OTHER MAP gets the legacy cube skybox its file names ([param skybox_name], legacy_skybox_folder()),
##     the "… Night" picture when [param night] darkens a day map, graded by the battle's theme
##     (SKY_GRADE_TABLE) and hazed by the map's fog (sync_sky_fog()). Static: nothing moves in it and no light
##     follows it.
##
## The AMBIENT SOURCE: only a space map's ambient comes from its sky. See the branch below.
##
## Call it after apply(), which is what puts the authored ambient energy on record. [param map_theme]
## is the MAP FILE's own theme: it decides the space test, and it is the fallback for that ambient energy
## on an Environment apply() has not been run on. A skybox whose faces cannot be read falls through to
## _clear_sky()'s flat background, so nothing here can fail a map load.
##
## A map's sky is built and assigned even when the player switched the Skybox option off — that option
## is a background choice, not a load-time one, so GraphicsSettings (called at the end, exactly as in
## apply()) turns the background into its flat colour while Environment.sky stays ready for the moment
## the switch goes back on.
static func apply_skybox(environment: Environment, skybox_name: String, _data_folder: String,
		map_theme: String = "", battle_theme: String = "",
		night: bool = false) -> void:
	if environment == null:
		return
	_prune_environment_sky_sources()
	var sky: Sky = null
	var source: int = SKY_SOURCE_NONE
	var space: bool = is_space_theme(map_theme)
	# A skybox with its own picture for this theme (themed_skybox_folder()) is drawn as it is: no panorama, no grade.
	var themed: bool = not space and has_themed_skybox(skybox_name, battle_theme)
	if space:
		sky = _legacy_sky(skybox_name, battle_theme, night)
		source = SKY_SOURCE_CUBE_FACES
	else:
		var panorama_path: String = "" if themed else panorama_sky_path(map_theme, battle_theme, night)
		if not panorama_path.is_empty():
			sky = _panorama_sky(panorama_path)
			source = SKY_SOURCE_PANORAMA
		if sky == null:
			# An ordinary day / night map, or WINTER NIGHT whose picture would not load (_panorama_sky() has
			# already warned about that): the map's own legacy skybox. Null — and one warning — when no folder
			# resolves, and the flat background below takes over.
			sky = _legacy_sky(skybox_name, battle_theme, night)
			source = SKY_SOURCE_CUBE_FACES
	if sky == null:
		_clear_sky(environment, map_theme)
		return
	environment.sky = sky
	environment.background_mode = Environment.BG_SKY
	environment.background_energy_multiplier = 1.0
	# The engine's sky fog is off — a cube skybox takes the map's haze in its own shader (sync_sky_fog()
	# below), the way the original mixed it. WINTER NIGHT's panorama is the exception and the reason is in
	# WINTER_NIGHT_FOG_SKY_AFFECT: a blizzard's sky IS its distance, made of the same air.
	# This write has to be here as well as in apply(), because apply_skybox() runs second
	# (battle.gd:685 then :692) and a flat 0.0 here silently undid the whole thing.
	environment.fog_sky_affect = WINTER_NIGHT_FOG_SKY_AFFECT if (
		not themed and normalize_theme(battle_theme) == THEME_WINTER
		and is_night_map(map_theme, battle_theme, night)) else 0.0
	# Every map starts its sky at yaw 0, whatever a previous map left on a reused Environment; only
	# advance_skybox_revolution() moves it from there.
	environment.sky_rotation = Vector3.ZERO
	# WHICH LIGHT THE AMBIENT COMES FROM, and the one place it is decided.
	#   * a SPACE map's cube faces are its ambient source, as they have always been — the daylight
	#     calibration of MAP_LOADER.md was measured with exactly that;
	#   * a day or night map keeps AMBIENT_SOURCE_COLOR, the map's own light-rule shadowColor. Its skybox is
	#     a BACKGROUND and a reflection source, not an ambient probe: the original lit a map by its two
	#     colours and nothing else (THE LIGHT RULE).
	# It is recorded on the Environment as well as written, because GraphicsSettings' Skybox row would
	# otherwise switch any Environment that has a Sky back to AMBIENT_SOURCE_SKY on its next pass.
	var ambient_source: int = Environment.AMBIENT_SOURCE_SKY if space else Environment.AMBIENT_SOURCE_COLOR
	environment.set_meta(GraphicsSettings.SKY_AMBIENT_SOURCE_META, ambient_source)
	environment.ambient_light_source = ambient_source
	environment.ambient_light_sky_contribution = AMBIENT_SKY_CONTRIBUTION
	# The sky is what a tank's paint reflects, so the radiance cubemap has to be generated whether or not
	# the ambient light reads it. Pinned rather than left at the Environment's REFLECTION_SOURCE_BG
	# default, which would stop generating it the moment something switched the background away from
	# the sky.
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	# Before GraphicsSettings, not after: its _apply_ambient_energy() memoises whatever energy it finds
	# on the Environment as the authored one, so the right value has to be there when it reads it.
	environment.ambient_light_energy = _authored_ambient_energy(environment, map_theme)
	_environment_sky_sources[environment.get_instance_id()] = source
	GraphicsSettings.apply_to_environment(environment, null)
	# After GraphicsSettings, not before: it owns the frame's tone-mapping chain, and the cube-face sky
	# material has to be handed the curve the frame is actually tone-mapped with, not the one this file
	# guessed. The panorama's material declares none of those uniforms and is unaffected — it is meant to be
	# tone-mapped, not a picture that has to survive the curve.
	_set_sky_uniforms(sky.sky_material as ShaderMaterial, environment)
	_set_sky_grade(sky.sky_material as ShaderMaterial, "" if space or themed else battle_theme)
	sync_sky_fog(environment)


## The no-sky branch: a map none of whose skies could be built (a skybox name that matches no folder, a face
## that will not read). It writes
## the same three things GraphicsSettings writes for "Skybox off" — a flat background from the map's
## own (theme-tinted) fog colour, BG_COLOR, and the colour ambient source — but unconditionally,
## because here there is no sky to switch back on.
##
## Environment.sky is cleared rather than left assigned. That matters: GraphicsSettings._apply_skybox()
## leaves an Environment with no Sky entirely alone, which is what keeps this flat background from
## being overwritten by the Skybox option on the very next call.
static func _clear_sky(environment: Environment, map_theme: String) -> void:
	environment.sky = null
	if environment.has_meta(GraphicsSettings.SKY_AMBIENT_SOURCE_META):
		environment.remove_meta(GraphicsSettings.SKY_AMBIENT_SOURCE_META)
	environment.background_color = GraphicsSettings.plain_sky_color(environment)
	environment.background_mode = Environment.BG_COLOR
	environment.background_energy_multiplier = 1.0
	environment.sky_rotation = Vector3.ZERO
	environment.fog_sky_affect = 0.0
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_energy = _authored_ambient_energy(environment, map_theme)
	_environment_sky_sources[environment.get_instance_id()] = SKY_SOURCE_NONE
	GraphicsSettings.apply_to_environment(environment, null)


## Which of SKY_SOURCE_* apply_skybox() last put behind [param environment] (SKY_SOURCE_NONE for an
## Environment it never touched). SKY_SOURCE_NAMES[source] is the name to print.
static func sky_source(environment: Environment) -> int:
	if environment == null:
		return SKY_SOURCE_NONE
	return int(_environment_sky_sources.get(environment.get_instance_id(), SKY_SOURCE_NONE))


## The skybox revolution speed of [param visual] (MapData.visual), in radians per second about the
## up axis, or 0 for a sky that stands still. Scanned over the 167 map JSONs: 164 carry 0 and
## madness/space, madness_old/space and silence_moon/space carry 0.015 — the original slowly turns
## the star field on those three, which is a conspicuous part of how a space map reads
## (skyscrapers/space and platform/space ask for 0, so this is per-map data, not a constant).
## The Environment's owner drives it: BattleScreen and tools/map_preview.gd call
## advance_skybox_revolution() each frame.
static func skybox_revolution_speed(visual: Dictionary) -> float:
	var value: Variant = visual.get(VISUAL_REVOLUTION_SPEED_KEY)
	var value_type: int = typeof(value)
	if value_type != TYPE_FLOAT and value_type != TYPE_INT:
		return 0.0
	return float(value)


## Turns [param environment]'s sky by [param speed] radians per second (skybox_revolution_speed())
## over [param delta] seconds. Environment.sky_rotation rather than a shader uniform, because two
## maps whose skybox names resolve to one folder share a single cached Sky and its material, while
## the rotation belongs to the screen that is showing the map. A speed of 0 does nothing at all.
static func advance_skybox_revolution(environment: Environment, speed: float, delta: float) -> void:
	if environment == null or is_zero_approx(speed):
		return
	var sky_angles: Vector3 = environment.sky_rotation
	environment.sky_rotation = Vector3(sky_angles.x, fposmod(sky_angles.y + speed * delta, TAU), sky_angles.z)


## Drops every built sky: the space maps' cube faces (six 1024×1024 textures each) and the winter-night
## panorama. MapLoader.clear_asset_cache() calls this. The pushed-warning keys are strings, not
## images, and stay — and so does the per-Environment sky_source() record, because an
## Environment goes on showing the Sky it was given after the cache that built it has been dropped.
static func clear_sky_cache() -> void:
	_sky_cache.clear()
	# The dynamic sky's generated noise goes with them (about 4 MB, rebuilt on the next day map).
	DynamicSky.clear_cache()


## Writes the ambient and the sun that draw the original's light rule (THE LIGHT RULE, at the top) for a map's
## [param light_color] and [param shadow_color]. The energies are multiplied, not set: apply() has put the
## day's on first, and a colour brighter than one goes into the energy.
static func _write_light(environment: Environment, sun: DirectionalLight3D, light_color: Color, shadow_color: Color) -> void:
	var ambient: Color = Color.BLACK
	var direct: Color = Color.BLACK
	for channel: int in 3:
		var shadow: float = shadow_color[channel]
		var facing: float = shadow + maxf(light_color[channel] - shadow, 0.0) * SUN_FIT_FACING
		ambient[channel] = _srgb_to_linear(shadow * LIGHT_SCALE)
		direct[channel] = maxf(_srgb_to_linear(facing * LIGHT_SCALE) - ambient[channel], 0.0) / SUN_FIT_FACING
	var ambient_energy: float = maxf(maxf(ambient.r, ambient.g), maxf(ambient.b, 1.0))
	environment.ambient_light_color = (ambient / ambient_energy).linear_to_srgb()
	environment.ambient_light_energy *= ambient_energy
	var sun_energy: float = maxf(maxf(direct.r, direct.g), maxf(direct.b, 0.001))
	sun.light_color = (direct / sun_energy).linear_to_srgb()
	sun.light_energy *= sun_energy


## The sRGB transfer curve, continued above one (a light multiplier of the original reaches two).
static func _srgb_to_linear(value: float) -> float:
	return value / 12.92 if value <= 0.04045 else pow((value + 0.055) / 1.055, 2.4)


## Godot's depth fog mixes in linear space and reaches [member Environment.fog_density] at
## fog_depth_end, while Alternativa blended [param fog_alpha] in gamma space; see
## FOG_ALPHA_EXPONENT for the measurements behind the conversion.
static func fog_density_for_alpha(fog_alpha: float) -> float:
	return clampf(pow(clampf(fog_alpha, 0.0, 1.0), FOG_ALPHA_EXPONENT) * FOG_DENSITY_SCALE, 0.0, 1.0)


## fog_density_for_alpha() backwards: the original's fogAlpha an Environment's [param fog_density] stands for.
static func fog_alpha_for_density(fog_density: float) -> float:
	return clampf(pow(maxf(fog_density, 0.0) / FOG_DENSITY_SCALE, 1.0 / FOG_ALPHA_EXPONENT), 0.0, 1.0)


# --- Ambient ------------------------------------------------------------------------------------


## The ambient energy the map authored: what apply() recorded for this Environment before
## GraphicsSettings could multiply it by NO_SUN_AMBIENT_SCALE. It cannot be read off the Environment
## (that value may already carry the multiplier), and an Environment apply() has never seen falls back
## to the same rule apply() starts every map from, DAY_AMBIENT_ENERGY (the night's own colours go through the light rule).
##
## The radiance-ratio compensation that used to sit here went with the two shader skies: a cube-face
## sky hands the radiance cubemap the plain decoded texel, which is exactly what the daylight
## calibration was measured with, so the authored pair is now always the right one to write.
static func _authored_ambient_energy(environment: Environment, map_theme: String) -> float:
	var remembered: Variant = _environment_ambient_energies.get(environment.get_instance_id())
	if typeof(remembered) == TYPE_FLOAT or typeof(remembered) == TYPE_INT:
		return float(remembered)
	return DAY_AMBIENT_ENERGY


# --- Skybox -------------------------------------------------------------------------------------


## The legacy skybox folder a battle's sky is read from, "" when there is none: [param skybox_name] as the map
## file spells it ("Mountains Night"), lower case with underscores, through LEGACY_SKYBOX_ALIASES — and its
## "_night" folder when [param night] darkens a day map on a theme that allows it and that folder exists.
## Public for the tools.
static func legacy_skybox_folder(skybox_name: String, battle_theme: String = "", night: bool = false) -> String:
	var folder: String = skybox_name.strip_edges().to_lower().replace(" ", "_")
	if folder.is_empty():
		return ""
	for alias: String in LEGACY_SKYBOX_ALIASES:
		folder = folder.replace(alias, String(LEGACY_SKYBOX_ALIASES[alias]))
	var themed: String = themed_skybox_folder(folder, battle_theme)
	if not themed.is_empty():
		folder = themed
	if night and theme_allows_night(battle_theme) and not folder.ends_with(LEGACY_SKYBOX_NIGHT_SUFFIX) \
			and _legacy_folder_exists(folder + LEGACY_SKYBOX_NIGHT_SUFFIX):
		folder += LEGACY_SKYBOX_NIGHT_SUFFIX
	return folder if _legacy_folder_exists(folder) else ""


## A skybox's own picture for a non-summer battle theme: "<folder>_winter", "<folder>_storm" or "<folder>_autumn"
## when that folder exists, else "". Such a picture already is the theme's sky, so
## apply_skybox() neither grades it nor swaps WINTER NIGHT's panorama in for it.
static func themed_skybox_folder(folder: String, battle_theme: String) -> String:
	if folder.is_empty() or battle_theme.strip_edges().is_empty():
		return ""
	var look: String = normalize_theme(battle_theme)
	if look == THEME_SUMMER or look == THEME_HALLOWEEN:
		return ""
	var themed: String = folder + "_" + look.to_lower()
	return themed if _legacy_folder_exists(themed) else ""


## Whether [param skybox_name] has its own picture for [param battle_theme] (themed_skybox_folder()).
static func has_themed_skybox(skybox_name: String, battle_theme: String) -> bool:
	var folder: String = skybox_name.strip_edges().to_lower().replace(" ", "_")
	return not themed_skybox_folder(folder, battle_theme).is_empty()


## The cached legacy Sky of a battle (legacy_skybox_folder()), null — and one warning per name — when no folder
## resolves or a face will not read.
static func _legacy_sky(skybox_name: String, battle_theme: String, night: bool) -> Sky:
	# A map that names no skybox at all (a standalone XML map: its atmosphere, if it has one, brings its own sky) has no
	# folder to look for and nothing to warn about; the flat background below stands in until a sky replaces it.
	if skybox_name.strip_edges().is_empty():
		return null
	var folder: String = legacy_skybox_folder(skybox_name, battle_theme, night)
	if folder.is_empty():
		_warn_once("MapEnvironment: skybox '%s' matches no folder below %s; the map gets no sky" % [
			skybox_name, _legacy_skybox_root()], "legacy:" + skybox_name.to_lower())
		return null
	var root: String = _legacy_skybox_root().path_join(folder)
	var cache_key: String = "legacy|" + root
	if _sky_cache.has(cache_key):
		return _sky_cache[cache_key] as Sky
	var images: Dictionary = {}
	for face: String in SKYBOX_FACES:
		images[face] = _face_image(root.path_join(String(LEGACY_SKYBOX_FILES[face])))
	var sky: Sky = _build_cube_sky(folder, images)
	_sky_cache[cache_key] = sky
	return sky


static func _legacy_skybox_root() -> String:
	var data_folder: String = _clean_folder(String(ProjectSettings.get_setting(LEGACY_SKYBOX_FOLDER_SETTING, "")))
	return "" if data_folder.is_empty() else data_folder.path_join(LEGACY_SKYBOX_SUBPATH)


## Whether [param folder] holds a skybox: its first face is enough to say so (a FileAccess test, so it also
## answers inside the data pack).
static func _legacy_folder_exists(folder: String) -> bool:
	var root: String = _legacy_skybox_root()
	return not root.is_empty() and FileAccess.file_exists(root.path_join(folder).path_join(String(LEGACY_SKYBOX_FILES["right"])))


## The battle theme's grade on a cube skybox (SKY_GRADE_TABLE); "" or a theme the table does not hold is the
## picture as it is. Written on every apply_skybox(), because one cached Sky serves every battle on its skybox.
static func _set_sky_grade(material: ShaderMaterial, battle_theme: String) -> void:
	if material == null:
		return
	var grade: Dictionary = SKY_GRADE_TABLE.get(normalize_theme(battle_theme), {}) if not battle_theme.is_empty() else {}
	material.set_shader_parameter(SKYBOX_SATURATION_UNIFORM, float(grade.get("saturation", 1.0)))
	material.set_shader_parameter(SKYBOX_GAIN_UNIFORM, float(grade.get("gain", 1.0)))


## The six-face Sky of [param images] ({face: Image}) behind SKYBOX_SHADER_CODE; null — and a warning naming
## [param label] — when any face is missing, so the map gets no sky rather than a half of one.
static func _build_cube_sky(label: String, images: Dictionary) -> Sky:
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = _skybox_shader()
	for face: String in SKYBOX_FACES:
		var face_image: Image = images.get(face) as Image
		if face_image == null:
			push_warning("MapEnvironment: skybox '%s' has no readable '%s' face; the map gets no sky" % [label, face])
			return null
		material.set_shader_parameter(SKYBOX_UNIFORM_PREFIX + face, ImageTexture.create_from_image(face_image))
	var sky: Sky = Sky.new()
	sky.sky_material = material
	# The six faces never change, so the radiance map (ambient light and reflections) is built once.
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	return sky


## The cached Sky of a single equirectangular picture at [param path] — WINTER NIGHT's sky
## (`WINTER_NIGHT_PANORAMA_PATH`, `assets/skyboxes/winter_night/README.md`) — behind a plain
## `PanoramaSkyMaterial`. No custom shader and no tonemap pre-inversion, unlike
## the cube skies: those exist to reproduce an ORIGINAL-GAME reference screenshot pixel for pixel, and
## this is a mood picture with no reference to match, so it is tonemapped by the frame exactly as any
## other Godot skybox would be. Null — and one warning — when the file will not load, so
## apply_skybox() can fall back to the map's legacy cube skybox.
static func _panorama_sky(path: String) -> Sky:
	var cache_key: String = "panorama|" + path
	if _sky_cache.has(cache_key):
		return _sky_cache[cache_key] as Sky
	var sky: Sky = null
	var texture: Texture2D = ResourceLoader.load(path) as Texture2D if ResourceLoader.exists(path) else null
	if texture != null:
		var material: PanoramaSkyMaterial = PanoramaSkyMaterial.new()
		material.panorama = texture
		sky = Sky.new()
		sky.sky_material = material
		# The picture never changes, so its radiance map (ambient light and reflections) is built once.
		sky.process_mode = Sky.PROCESS_MODE_QUALITY
	else:
		_warn_once("MapEnvironment: sky panorama '%s' did not load; this theme falls back to the map's legacy skybox" % path,
			"panorama:" + path)
	_sky_cache[cache_key] = sky
	return sky


## Everything a built sky material needs besides its own textures: the heading (cube faces only) and
## the tone-mapping chain SKYBOX_SHADER_CODE pre-inverts, read off [param environment] itself after
## GraphicsSettings has written it — so the curve the shader undoes is the curve the frame is
## tone-mapped with, even for a tool that overrides the tone mapper for a run. A uniform a material
## does not declare is ignored, so this is safe for all three sky materials.
static func _set_sky_uniforms(material: ShaderMaterial, environment: Environment) -> void:
	if material == null:
		return
	material.set_shader_parameter(SKYBOX_HEADING_UNIFORM, SKYBOX_HEADING_SIGN)
	if environment == null:
		return
	material.set_shader_parameter(SKYBOX_TONEMAP_CURVE_UNIFORM, _tonemap_curve(environment.tonemap_mode))
	material.set_shader_parameter(SKYBOX_TONEMAP_WHITE_UNIFORM, environment.tonemap_white)
	material.set_shader_parameter(SKYBOX_TONEMAP_EXPOSURE_UNIFORM, environment.tonemap_exposure)


## Puts [param environment]'s fog over its cube skybox, or takes it off: the sky is drawn mixed towards the fog
## colour by the map's own fogAlpha, as the original drew it (see SKYBOX_FOG_AMOUNT_UNIFORM). Read off the
## Environment, so the battle's theme, the night's haze and the player's Fog option are all in it; whoever owns the
## Environment calls it again when those change (BattleScreen does on GraphicsSettings.changed). A space map's
## cube faces are not its background and are left clear, and so is any sky that is not a cube skybox.
static func sync_sky_fog(environment: Environment) -> void:
	if environment == null or environment.sky == null:
		return
	var material: ShaderMaterial = environment.sky.sky_material as ShaderMaterial
	if material == null or material.shader != _sky_shader:
		return
	var amount: float = 0.0
	var ambient_source: int = int(environment.get_meta(GraphicsSettings.SKY_AMBIENT_SOURCE_META, Environment.AMBIENT_SOURCE_COLOR))
	if environment.fog_enabled and ambient_source != Environment.AMBIENT_SOURCE_SKY:
		amount = fog_alpha_for_density(environment.fog_density)
	var fog_color: Color = environment.fog_light_color
	material.set_shader_parameter(SKYBOX_FOG_COLOR_UNIFORM, Vector3(fog_color.r, fog_color.g, fog_color.b))
	material.set_shader_parameter(SKYBOX_FOG_AMOUNT_UNIFORM, amount)


## Which branch of SKY_TONEMAP_SHADER_CODE undoes [param tonemap_mode]. Reinhard and AgX have no
## inverse here, so they fall through to TONEMAP_CURVE_NONE (the sky is then lifted exactly as it was
## before the pre-inversion existed, which is visible but never wrong-coloured) and warn once.
static func _tonemap_curve(tonemap_mode: int) -> int:
	match tonemap_mode:
		Environment.TONE_MAPPER_FILMIC:
			return TONEMAP_CURVE_FILMIC
		Environment.TONE_MAPPER_ACES:
			return TONEMAP_CURVE_ACES
		Environment.TONE_MAPPER_LINEAR:
			return TONEMAP_CURVE_NONE
	_warn_once("MapEnvironment: tone mapper %d has no sky pre-inversion; the sky will render lifted" % tonemap_mode,
		"tonemap:" + str(tonemap_mode))
	return TONEMAP_CURVE_NONE


## One sky face, decoded by its content (GameDataImage: the release's pack holds the faces re-encoded under their old
## `.jpg` names) and by its name when no signature fits.
static func _face_image(image_path: String) -> Image:
	if not FileAccess.file_exists(image_path):
		return null
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(image_path)
	if not GAME_DATA_IMAGE.sniff(bytes).is_empty():
		var decoded: Image = GAME_DATA_IMAGE.decode(bytes)
		if decoded != null:
			return decoded
	var face_image: Image = Image.load_from_file(image_path)
	if face_image == null or face_image.is_empty():
		return null
	return face_image


static func _skybox_shader() -> Shader:
	if _sky_shader == null:
		_sky_shader = Shader.new()
		_sky_shader.code = SKYBOX_SHADER_CODE
	return _sky_shader


# --- Tone curve ---------------------------------------------------------------------------------


## The radiance a shader has to write for the frame to display [param display], for a neutral colour:
## the curve run backwards and then the exposure divided out, because Godot multiplies by the
## exposure *before* the curve. [param curve], [param white] and [param exposure] default to the
## frame's own (GraphicsSettings). This is the GDScript twin of SKY_TONEMAP_SHADER_CODE's
## tonemap_inverse(); the aurora's panorama runs through it.
static func tonemap_inverse(display: float, curve: int = -1, white: float = -1.0, exposure: float = -1.0) -> float:
	var wanted_curve: int = _tonemap_curve(GraphicsSettings.tonemap_mode()) if curve < 0 else curve
	var white_point: float = GraphicsSettings.tonemap_white() if white < 0.0 else white
	var exposure_value: float = GraphicsSettings.tonemap_exposure() if exposure < 0.0 else exposure
	var value: float = maxf(display, 0.0)
	var radiance: float = value
	if wanted_curve == TONEMAP_CURVE_ACES:
		# Grey reduces ACES to rrt(v · bias) / rrt(white · bias), so the inverse is one quadratic.
		radiance = _aces_rrt_inverse(value * _aces_rrt(white_point * 1.8)) / 1.8
	elif wanted_curve == TONEMAP_CURVE_FILMIC:
		var g: float = minf(value * _filmic_shoulder(white_point) + 0.01 / 0.30, 0.999)
		var qa: float = 0.88 * (1.0 - g)
		var qb: float = 0.6 * (0.10 - g)
		var qc: float = 0.20 * (0.01 - g * 0.30)
		radiance = (-qb + sqrt(maxf(qb * qb - 4.0 * qa * qc, 0.0))) / (2.0 * qa)
	return radiance / maxf(exposure_value, 0.001)


static func _filmic_shoulder(v: float) -> float:
	return (v * (0.88 * v + 0.10 * 0.6) + 0.20 * 0.01) / (v * (0.88 * v + 0.6) + 0.20 * 0.30) - 0.01 / 0.30


static func _aces_rrt(v: float) -> float:
	return (v * (v + 0.0245786) - 0.000090537) / (v * (0.983729 * v + 0.432951) + 0.238081)


static func _aces_rrt_inverse(y: float) -> float:
	var value: float = minf(y, 1.0 / 0.983729 - 0.001)
	var qa: float = 1.0 - value * 0.983729
	var qb: float = 0.0245786 - value * 0.432951
	var qc: float = -(0.000090537 + value * 0.238081)
	return (-qb + sqrt(maxf(qb * qb - 4.0 * qa * qc, 0.0))) / (2.0 * qa)


## Drops the sky-source and authored-ambient records of Environments that have been freed (one per
## battle at most).
static func _prune_environment_sky_sources() -> void:
	for id: int in _environment_sky_sources.keys():
		if not is_instance_id_valid(id):
			_environment_sky_sources.erase(id)
	for id: int in _environment_ambient_energies.keys():
		if not is_instance_id_valid(id):
			_environment_ambient_energies.erase(id)


## Forward slashes, no trailing slash, so one folder spelled two ways is one cache key.
static func _clean_folder(path: String) -> String:
	return path.strip_edges().replace("\\", "/").trim_suffix("/")


static func _warn_once(message: String, key: String) -> void:
	if _warned.has(key):
		return
	_warned[key] = true
	push_warning(message)


static func _rgb(value: int) -> Color:
	return Color8((value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF)
