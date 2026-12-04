# ApexTanki in Godot

A Tanki Online style tank game: Godot client (GDScript) and game server (C#, ASP.NET Core), version 1.1.3b.

## Layout

| Folder | Contents |
|---|---|
| `client/game` | The Godot project (`project.godot`) |
| `client/gamedata` | Tank models, weapons, prop libraries, sounds and textures the project reads |
| `server/src` | The game server (`server/Arena.sln`) |
| `server/maps` | Map XML files and previews, built into the server |
| `server/tests` | Server tests |
| `server/tools` | Scripts and data the garage catalogue is generated from |
| `server/deploy` | Linux deployment scripts |

Keep the folders where they are: the client and the server find each other's files through relative paths.

## Running the game

1. Install the .NET 10 SDK and Godot 4.7.2 (standard build).
2. Start the server: run `server/run_server.cmd` (or `dotnet run --project src/Arena.Server` inside `server`). It
   listens on `http://127.0.0.1:5000` and creates its database and signing key on the first start.
3. Open `client/game/project.godot`, let the editor import the assets, and run the project.

Bots need the server to find Godot: put `Godot_v4.7.2-stable_win64_console.exe` on the `PATH`, or set
`Bots:GodotExecutable` (see `server/README.md`). Before opening the server to other people, read its settings for a
public server: a `Jwt:Secret` of your own, and `Chat:OpenDevCommands` set to `false`.

The launcher, design documents, client developer tools and export presets are not included. `server/README.md` refers
to some of them.

## Assets and licences

Many assets derive from Tanki Online or other third-party sources, and no redistribution licence is established for
them. Rights remain with their owners.

- `client/game/assets/shot_effects_2019`: CC BY-NC 4.0, see `LICENCE.md` and `PROVENANCE.json` there.
- `client/game/assets/skyboxes/winter_night`: CC0 / public domain.
- `client/game/assets/halloween_atmosphere`: see `ATTRIBUTION.md` there.
- `PROVENANCE.txt` files in other asset folders record where those files came from.
