# MiniOS

A tiny 4 KB EEPROM-bootable text OS for [OpenComputers](https://ocdoc.cil.li/)
and the [OC-Emulator](https://github.com/zip132sy/OC-Emulator).

MiniOS keeps a minimal core in the EEPROM (`minios.efi`, max 4096 bytes) and
loads its features from disk toolkits (`/toolkits/*.lua`) and packages
(`/packages/*.lua`).

## Layout

- `minios.efi` - the 4 KB core (shell, screen, input, files, command table)
- `minios-plugins/` - disk toolkits loaded from `/toolkits/`
  - `lang.lua` - Chinese/English switching (`lang [en|zh|toggle]`, F2 hotkey)
  - `net.lua` - internet, `wget`/`curl`, `ping`, `update`, `install`
  - `repl.lua` - Lua REPL (`lua`)
  - `files.lua` - `cp`, `mv`, `du`, `tree`, `stat`, ...
  - `sys.lua` - `clear`, `df`, `free`, `find`, `grep`, `date`, `calc`, ...
  - `nano.lua` - full-screen editor
  - `mount.lua` - drive letters (`R:`, `C:`, ...), `mount`
  - `text.lua` - `sed`, `cut`, `uniq`, `diff`, `hex`
  - `sh.lua` - line editing, TAB completion (commands, paths, `$ENV`, and command arguments/options such as `mines <easy|medium|hard>`, `lang <en|zh>`, `pkg <subcommand|package>`, `chat <subcommand>`, `ping -c`, `wget -f`; ambiguous matches open a selection menu), history, aliases, pipes, redirects, `&&`/`||`, mouse-wheel scrollback
  - `pkg.lua` - package manager
- `docs/API.md` - API and toolkit/package development guide

## Installing

1. Flash `minios.efi` into an EEPROM (it must stay at or below 4096 bytes).
   MiniOS needs a GPU, screen, keyboard and a filesystem (HDD/floppy/RAM).
2. Boot the computer and run:
   ```
   install
   ```
   This downloads every toolkit into `/toolkits/` and loads it.
3. To upgrade the core and toolkits later:
   ```
   update
   ```
   `update` downloads `minios.efi`, flashes the EEPROM, refreshes `/toolkits/`
   and reboots.

The default download source is the jump mirror `https://m.zip132sy.asia/`, with
raw fallback to this repository on Gitee and GitHub (for the `net.lua`
bootstrap, toolkits and core).

## Package manager

Packages and apps live in a separate repository:
[zip132sy/minios-packages](https://github.com/zip132sy/minios-packages).

```
pkg                     list packages (* installed, ^ update available)
pkg search <word...>    search package names and descriptions
pkg info <name>         details, dependencies and installed version
pkg install <name...>   install packages and resolve dependencies
pkg update              refresh index and automatically install all updates
pkg outdated            list installed packages with newer versions
pkg upgrade [name...]   update outdated packages (all when omitted)
pkg remove <name...>    uninstall packages
pkg installed           list installed packages with versions
pkg source              list package sources (custom + built-in reviewed + official)
pkg source add <url>    add a custom package source base URL
pkg source remove <n|url>  remove a custom source (by index or URL; built-in sources cannot be removed)
pkg source clear        remove all custom sources (built-in sources are kept)
```

A custom source is any `http://` or `https://` base URL that serves the same
`index.lua` + `pkgs/*.lua` layout as the official repository. Custom sources
are saved in `/packages/.sources`, are checked before the official source
(so they can add packages or override same-named packages), and their indexes
are cached under `/packages/.idx.<hash>`. Package entries may also point
`file` at a full `http(s)://` URL.

The reviewed-package source `https://m.zip132sy.asia/devkit/repo` (packages
approved through DevKit) is built in and works without `pkg source add`. It is
fetched automatically after the official source (so official packages take
precedence on same-named entries), is kept by `pkg source clear`, and cannot be
removed manually.

Installing an app automatically installs its missing dependencies; installed
up-to-date dependencies are skipped, and an outdated dependency asks before
being updated. Installed packages load automatically at boot from
`/packages/`.

## Language switching

Run `lang` to toggle between English and Simplified Chinese, `lang zh` /
`lang en` to select one explicitly, or press `F2` in any program. The
choice is saved in `/lang.txt`; all toolkits and packages follow it.

## Drive letters

`mount.lua` maps filesystems to letters (`mount` lists them and the current
letter is shown in the prompt, e.g. `C:`):

```
mount                 list bound letters and unbound filesystems
mount C               switch to drive C
mount E               bind and switch the next free filesystem to E
cd C:/toolkits        switch to C: and enter /toolkits
```

`R:` is the RAM filesystem, `C:` is the boot volume by default.

## Development

- Write toolkits in `minios-plugins/` or packages in the
  [minios-packages](https://github.com/zip132sy/minios-packages) repository.
- See [docs/API.md](docs/API.md) for core globals (`W`, `L`, `R`, `V`, `A`,
  `D`, `fd`, `lf`, `fs`, ...), screen/input conventions, component recipes
  (reactor, turbine, robot, drone), package format and app templates.
- Toolkits on disk do not have the 4 KB limit; only `minios.efi` does.

## Compatibility notes

- On real OpenComputers the user Lua sandbox hides `collectgarbage`, `io`,
  `package`/`require`, `os.exit` and `luajava`; toolkits must not require them.
  `sys.lua free` detects the LuaJ `freeMemory()` half-total stub and falls back
  to a Lua memory estimate.
- Keyboard input is checked for both `char` and `keycode` conventions so the
  same app works on real OC and OC-Emulator.
