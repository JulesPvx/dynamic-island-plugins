# Dynamic Island plugins

The official plugins of the Android app Dynamic Island. In the app: More plugins.

| Plugin | Shows | Data |
| --- | --- | --- |
| [Bus de Laval (TUL)](plugins/bus_laval.lua) | The next buses at the nearest stop | TUL and Pays de la Loire, ODbL |
| [Trains](plugins/trains.lua) | The departures of the station where you are | SNCF, through Train Nomade, ODbL |

## Propose a plugin

Open a pull request with one file in `plugins/`. Each plugin and each change is read by the developer of the app before it
is merged, and the app offers only what is merged.

- The file starts with `-- @name`, `-- @description`, `-- @author`, `-- @version` and `-- @access`.
- `@access` lists only what the plugin uses, with each site by name. `full` and `network` alone are not accepted.
- Change `@version` with each change. Keep `@name`: the app finds the installed plugin with it.
- `-- @icon` gives an icon as an SVG, that the app draws in one color. It can go on in the next comments, up to `</svg>`.
- `-- @api 2` is for a plugin that does not work in an app with an older `island.api`.

`python3 tools/catalog.py` checks all of it (it needs `luac5.2`).
