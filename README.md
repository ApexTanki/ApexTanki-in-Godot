# ApexTanki in Godot

A Tanki Online style tank game: Godot client (GDScript), version 1.1.3b.

## Layout

| Folder | Contents |
|---|---|
| `client/game` | The Godot project (`project.godot`) |
| `client/gamedata` | Tank models, weapons, prop libraries, sounds and textures the project reads |
| `server/maps` | Map XML files and previews |

Keep the three folders where they are: the project reads the data through relative paths.

## Opening the project

1. Install Godot 4.7.2 (standard build).
2. Open `client/game/project.godot` and let the editor import the assets.
3. Playing online needs a compatible game server, which is not part of this repository. The client looks for it at
   `http://127.0.0.1:5000` (`[game]` section of `project.godot`).

The launcher, the server source code, developer tools and export presets are not included.

## Assets and licences

Many assets derive from Tanki Online or other third-party sources, and no redistribution licence is established for
them. Rights remain with their owners.

- `client/game/assets/shot_effects_2019`: CC BY-NC 4.0, see `LICENCE.md` and `PROVENANCE.json` there.
- `client/game/assets/skyboxes/winter_night`: CC0 / public domain.
- `client/game/assets/halloween_atmosphere`: see `ATTRIBUTION.md` there.
- `PROVENANCE.txt` files in other asset folders record where those files came from.
