# MiniOS API & Development Guide

This document describes how to write MiniOS toolkits, applications and package
repository entries.

## 1. Runtime model

MiniOS is split into two layers:

- **Core (`minios.efi`, max 4096 bytes)** flashed into the EEPROM. It provides
  the screen, input, file helpers, a small command table `D`, and loads scripts
  from disk.
- **Toolkits (`/toolkits/*.lua`)** and **packages (`/packages/*.lua`)** on a
  filesystem. They add commands to `D` and are loaded automatically at boot.

Boot order:

1. Core selects the filesystem: EEPROM data volume if valid, otherwise the
   first `filesystem` component, otherwise RAM.
2. Core loads `/boot.lua` if present.
3. Core runs every `/toolkits/*.lua` file with `lf`.
4. The shell starts at `P>`. When kernel command line dispatch is available,
   whole lines are passed to `X` (provided by `sh.lua`) first.
5. `pkg.lua` loads every `/packages/*.lua` file at boot.

Package installed from `minios-packages` live in `/packages`; version sidecars
are stored as `/packages/<name>.ver`.

## 2. Core globals

| Global | Signature | Description |
|---|---|---|
| `P` | string | Current path, including drive letter when `mount.lua` is active (e.g. `C:` or `C:/sub`). |
| `D` | table | Command table. Assign functions as `D.name = function(args) ... end`. `args` is the rest of the input line. |
| `W` | `W(text)` | Write text to the screen (handles `\n`, wrapping and scrolling; unicode-aware). Overridden by `sh.lua` for pipelines/redirection. |
| `L` | `L()` | Clear screen and reset cursor position. |
| `R` | `R(path)` | Read a whole file, returns string or `nil` when missing/unreadable. |
| `V` | `V(path, data)` | Write a whole file, returns `true` or `false`/`nil`. |
| `A` | `A(path)` | Normalize a path relative to `P`; resolves `.`/`..`; `mount.lua` also handles drive letters such as `C:/x`. |
| `I` | `I()` | Read a line from the keyboard (blocking). `sh.lua` adds history/line editing and TAB completion for commands, paths, `$ENV` and command arguments/options (`pkg`, `chat`, `mines`, `lang`, `ping -c`, `wget -f`, package names); ambiguous matches open a selection menu. |
| `fd` | `fd(type)` | Return the first component proxy of the given type, or `nil`. |
| `lf` | `lf(path)` | Load and run a Lua file on the current filesystem (with `A(path)`). |
| `fs` | table | Current filesystem proxy (`list`, `isDirectory`, `makeDirectory`, `open`, `read`, `write`, `close`, `remove`, `spaceUsed`, `spaceTotal`, `getLabel`). |
| `ram` | table | Built-in RAM filesystem, same API surface as `fs`. |
| `computer` | table | OpenComputers computer API (`pullSignal`, `uptime`, `totalMemory`, `freeMemory`, `energy`, `maxEnergy`, `address`, `getArchitecture`, `shutdown`, `beep`, ...). |
| `component` | table | OpenComputers component API (`list`, `proxy`, `invoke`, ...). |
| `unicode` | table | UTF-8 helpers (`len`, `sub`, `char`). |

Global `X(line)` is provided by `sh.lua`: it handles `;`, `|`, `>`, `>>`, `<`,
`&&`, `||`, variable expansion, aliases and pipeline capture. A command should
only use `W(...)` for its output so pipes and redirections keep working.

## 3. Command conventions

- Add commands directly to `D`:
  ```lua
  D.hello = function(a)
    W("hello " .. (a ~= "" and a or "world") .. "\n")
  end
  ```
- Diagnostics are intentionally short (2-4 letters), for example:
  `nf` (not found), `nd` (no directory), `ro` (read-only), `nw` (no network),
  `nm` (no match), `err`/`er`, `ok`, `nmi` (no memory info), `nra`/`no reactor`.
- Keep the screen consistent on exit:
  - If you used direct GPU drawing, reset colors and call `L()` or
    `UI.clear()` before returning.
  - Restore normal text output and print a short final line if appropriate.

## 4. Screen and GPU

```lua
local g = fd("gpu")
local w, h = g.getResolution()
g.set(x, y, text)              -- 1-based coordinates, text can be a string
g.fill(x, y, width, height, " ")
g.copy(x, y, width, height, dx, dy)
g.setBackground(0x000000)      -- optional
g.setForeground(0xFFFFFF)      -- optional
```

- Coordinates are 1-based. `g.set` writes a string with the current
  background/foreground colors.
- A cell is one character; for wide/UTF-8 text use `unicode` helpers.
- Always query `getResolution()` and adapt instead of hardcoding 80×25.
- Full-screen apps typically keep a header line, content area and footer help
  line, and truncate lines with `line:sub(1, w)`.
- `UI` (provided by the `ui` package) is a small helper table:
  `UI.clear()`, `UI.line(c)`, `UI.ask(prompt)`, `UI.width()`, `UI.pause(msg)`.

## 5. Keyboard and timing

`computer.pullSignal(timeout)` returns multiple values:

```lua
local ev, addr, char, code = computer.pullSignal(timeout)
```

- `ev` is `"key_down"`, `"key_up"`, `"modem_message"`, `"touch"`, `"scroll"`, ... or `nil`
  on timeout.
- Mouse wheel: `ev` is `"scroll"` and the values are `addr, x, y, delta, player`
  (`delta > 0` scrolls up). `sh.lua` uses it to page through terminal history.
- For `key_down`, `char` is the character code (or Unicode code point for
  printable input; may be `0` for special keys) and `code` is the key code.
- **Check both `char` and `code`** for special keys to work on both real
  OpenComputers (LuaJ/3) and OC-Emulator:

| Key | Common codes |
|---|---|
| Enter | `code 28` / `code 156`, `char 13` / `char 28` |
| Backspace | `code 14`, `char 8` / `14` / `127` |
| Escape | `code 1`, `char 1` / `27` |
| Tab | `code 15`, `char 9` |
| Up / Down / Left / Right | `200 / 208 / 203 / 205` |
| Home / End | `199 / 207` |
| PageUp / PageDown | `201 / 209` |
| Delete | `211` |
| Space | `32` (or `code 57`) |

- Ignore `key_up` and other non-`key_down` events for menu/game controls.
- For fixed-speed games use a monotonic clock instead of relying on event
  arrival:
  ```lua
  local nextMove = computer.uptime() + 0.18
  while true do
    local wait = nextMove - computer.uptime()
    if wait > 0 then
      local ev, _, c, k = computer.pullSignal(wait)
      if ev == "key_down" then -- update direction / handle keys end
    end
    local t = computer.uptime()
    if t >= nextMove then
      nextMove = t + 0.18
      -- game step
    end
  end
  ```
  Never treat every signal as a tick: `key_up` and held-key repeats would
  otherwise accelerate the game.

## 6. Filesystem usage

```lua
local p = A("notes/a.txt")       -- resolve relative to current path
if not fs.isDirectory("/notes") then fs.makeDirectory("/notes") end
if V(p, "hello\n") then ... end
local data = R(p)
```

- `R`/`V` are wrappers around `fs.open/read/write/close`; they use the current
  filesystem (`fs`). If you need to work on another filesystem, use
  `component.proxy(address)` and call its filesystem methods directly, or use
  drive letters with `A` after `mount.lua`.
- Parent directories are not always created by low-level `open`; create them
  with `fs.makeDirectory` first when saving nested paths.
- `pkg` stores metadata in `/packages/.index` (cached repository index) and
  `/packages/<name>.ver` (installed version).

## 7. Component interaction

```lua
-- Enumerate components of one type (address only)
for address in component.list("filesystem") do
  local p = component.proxy(address)
  -- ...
end

-- Enumerate every component: yields address, type
for address, typ in component.list() do
  local p = component.proxy(address)
  -- ...
end
```

Component methods can be missing depending on the game/mod version. Wrap
optional getters in `pcall` and probe common aliases:

```lua
local function call(p, name, ...)
  local m = p[name]
  if type(m) ~= "function" then return nil end
  local ok, r = pcall(m, ...)
  if ok then return r end
end
```

On real OpenComputers, methods on `component.proxy(address)` are callable
tables (`type(method) == "table"` with `__call`), while some emulators expose
plain functions. Check `if proxy.method then` and call/pcall it directly; do
**not** test `type(proxy.method) == "function"`, or the method will look
missing on real OC. The same applies to the computer's own `eeprom`
(`get`/`set`/`getLabel`/`setLabel`) and modem methods.

Useful component types and APIs:

- **Big Reactors / Extreme Reactors**
  - `br_reactor`: `getActive`/`isActive`, `setActive(bool)`,
    `getEnergyStored`, `getEnergyCapacity`, `getFuelAmount`,
    `getFuelAmountMax`, `getWasteAmount`, `getWasteAmountMax`,
    `getFuelTemperature`, `getCasingTemperature`, `getReactorHeat`,
    `getEnergyProducedLastTick`, `getNumberOfControlRods`,
    `getControlRodLevel(i)`.
  - `br_turbine`: `isActive`/`getActive`, `setActive(bool)`,
    `getRotorSpeed`, `getPowerProduced`, `getEnergyStored`,
    `getEnergyCapacity`, `getFluidAmount`, `getFluidAmountMax`, `getFluidType`.
- **Robot (`robot`)**
  - Movement: `move(direction)` where direction side constants are
    `down=0`, `up=1`, `back=2`, `front=3`; `turn(clockwise:boolean)`.
  - Actions: `swing(side)`, `use(side)`, `place(side)`, `drop(side, count)`,
    `suck(side, count)`.
  - Status: `name()`, `durability()`, `inventorySize()`, `getLightColor()`,
    `select(slot)`. Real OC does not expose `energy()`/`maxEnergy()` on the
    component proxy; read energy inside the robot/controller machine with
    `computer.energy()` / `computer.maxEnergy()` (the apps also fall back to
    `component.mods.getEnergy()` on emulator Mods devices).
- **Drone (`drone`)**
  - Movement: `move(dx, dy, dz)` sets a target offset; read
    `getOffset()`, `getVelocity()`, `getMaxVelocity()`,
    `getAcceleration()`, `setAcceleration(v)`.
  - Same agent actions (`swing`, `use`, `place`, `drop`, `suck`). Energy is
    read via `computer.energy()` / `computer.maxEnergy()` (not a drone
    component callback).
- **Microcontroller (`microcontroller`, or `mods` when its device type is
  `microcontroller`)**
  - `start()`, `stop()`, `isRunning()`, `lastError()`,
    `setSideOpen(side, open)`, `isSideOpen(side)`.
- **Inventory controller (`inventory_controller`)**
  - `getInventorySize(side)`, `getInventoryName(side)`,
    `getStackInSlot(side, slot)` (returns `{name,label,size,maxSize,...}`),
    `suckFromSlot(side, slot, count)`, `dropIntoSlot(side, slot, count)`.
- **Tank controller (`tank_controller`)**
  - `getTankCapacity(side)`, `getTankLevel(side)`,
    `getFluidInTank(side)` (returns `{name,label,amount}` or nil).
- **System**
  - `component.list("filesystem")` + `getLabel`/`spaceUsed`/`spaceTotal`,
    `component.list("gpu")`, `component.list("internet")`.

### MiniOS Chat server (`chat` package)

The social backend is a Cloudflare Worker with D1 storage at
`https://m.zip132sy.asia/chat` (fallback `https://minios-chat.1781163812.workers.dev`),
and a browser UI at `https://m.zip132sy.asia/chat/` (login/register, Markdown
feed, comments/likes, friends, blacklist, groups and private chat).
Post/comment/message content is Markdown (headings, **bold**, *italic*,
`code`, fenced blocks, lists, blockquotes, links, images); both the web UI and
the MiniOS `chat` app render it safely.
Requests are JSON; mutations use `POST`, reads use `GET`. Authenticated
requests send `Authorization: Bearer <token>`. `POST /register` and
`POST /login` return a unique `uid` and `token`; account names are unique
(case-insensitive) and login uses `account name + password`, with
`uid + password` accepted as a fallback when the account name is forgotten.
Guests (no token) can read public posts and comments, but all write/social
endpoints return `401 login required`. A block hides posts between the two
users and denies comments, likes, friend requests and private messages.

- Accounts: `POST /register {username,password}`, `POST /login` with
  `{username|account|uid, password}`, `GET /me`, `POST /me/rename {username}`,
  `GET /users?q=`, `GET /users/:uid`. New accounts default to the `User` role.
- Roles / nameplates: every user has `role` in `User | Admin | Owner`
  (returned by login/me/posts/comments/messages/users/friends/groups/admin APIs
  and rendered as a nameplate in the web UI).
- Owner bootstrap: `GET /setup/status` reports `needs_owner` and whether the
  `OWNER_ACTIVATION_CODE` Worker secret is configured; `POST /admin/claim-owner
  {code}` promotes the logged-in account to `Owner` once when no Owner exists.
- Admin console (Admin or Owner): `GET /admin/stats`, `GET /admin/users?q=`,
  `GET /admin/posts?q=`, `GET /admin/comments?q=`,
  `POST /admin/posts/:id/delete`, `POST /admin/comments/:id/delete`.
  Owner-only: `POST /admin/users/role {uid, role}` (role can only be `User`
  or `Admin`; there is exactly one `Owner`, created once via
  `/admin/claim-owner`; cannot change own role or assign a second Owner).
- Posts: `GET /posts?scope=all|public|friends|mine&limit=30&before=`,
  `POST /posts {content,visibility}`, `GET /posts/:id`,
  `POST /posts/:id/comments {content}`, `POST /posts/:id/like` (toggle),
  `POST /posts/:id/delete`.
- Friends: `GET /friends`, `POST /friends/request|accept|reject|cancel|remove {uid}`.
- Blacklist: `GET /blocks`, `POST /blocks/add|remove {uid}`.
- Settings: `GET /settings`, `POST /settings {hide_blocked_public}` (default
  `true`: hide blacklisted users from the `public` feed; settings off still
  blocks interactions and `all` feed already hides blacklisted users).
- Server status: `GET /status` (public: `online`, `db_ok`, `db_latency_ms`,
  `error_count`, `last_error_at`); `GET /admin/status` (Admin/Owner: detailed
  runtime/database metrics plus current settings).
- Registration limit: each IP may register at most `max_accounts_per_ip`
  accounts (default `2`, `0` disables the limit; excess returns `429`).
  `POST /admin/settings {max_accounts_per_ip}` (Admin/Owner, integer 0-1000)
  changes it live from the admin console.
- Groups: `GET /groups`, `POST /groups {name}`, `GET /groups/:id`,
  `POST /groups/:id/members/add|remove`, `GET|POST /groups/:id/messages`
  (`?after=<id>&limit=100` for polling), `POST /groups/:id/leave`.
- Private chat: `GET /chats`, `GET|POST /private/:uid/messages`
  (`?after=<id>&limit=100` for polling).
- Post visibility: `public` (server-wide, default), `friends` (all accepted
  friends) or `selected` (only listed accepted friends, passed as
  `audience: [uid...]` to `POST /posts`). Guests only ever see `public` posts.

The `chat` package uses `chat` interactively or CLI subcommands (`register`,
`login`, `logout`, `whoami`, `feed`, `post`, `view`, `like`, `comment`,
`users`, `friends`, `addfriend`, `accept`, `reject`, `blocks`, `block`,
`unblock`, `groups`, `gnew`, `ginfo`, `gadd`, `gleave`, `gmsgs`, `gsend`,
`chats`, `pm`, `msgs`, `server`). Session is saved to `/chat.session`; a custom
server URL can be set with `chat server <url>` or `/chat.server`.

Typical component probe:

```lua
local addr, proxy
for a, t in component.list() do
  if t == "br_reactor" then
    addr, proxy = a, component.proxy(a)
    break
  end
end
```

## 8. Packages and repository

The package repository is [`zip132sy/minios-packages`](https://github.com/zip132sy/minios-packages).
Layout:

```
index.lua        -- metadata table
pkgs/<name>.lua  -- package payload
README.md
docs/API.md
```

`index.lua` returns a table:

```lua
return {
  myapp = {
    ver = "1.0",
    desc = "short description",
    file = "pkgs/myapp.lua",
    deps = { "ui" },
  },
}
```

Rules and conventions:

- A package file is ordinary Lua loaded with `lf` at install and at boot. It
  usually registers one or more commands in `D`.
- Start the file with a version header comment (used as fallback when a
  package was installed without `.ver`):
  ```lua
  -- myapp 1.0 - short description (adds: myapp; deps: ui)
  ```
- Declare dependencies in `deps`. `pkg` resolves dependencies in post-order
  so dependencies are installed and loaded first. Use `deps = { "ui" }` for
  screen helpers.
- Installed packages are written to `/packages/<name>.lua` and version to
  `/packages/<name>.ver`.
- `pkg install`:
  - skips dependencies that are already installed at the same version;
  - asks `update <dep> old -> new? (y/n)` when an installed dependency has a
    newer version in the index;
  - updates an explicitly listed outdated package directly.
- Version comparison compares dotted numeric parts (`1.10 > 1.2`).
- Other useful commands: `pkg list` (`*` installed, `^` update available),
  `pkg search <word...>` / `pkg find <word...>` (case-insensitive search in
  names and descriptions; all words must match),
  `pkg info <name>`, `pkg outdated`/`pkg check` (only check/print available
  updates), `pkg upgrade [name...]` (install updates manually),
  `pkg remove <name...>`, `pkg update` (refresh the index and automatically
  install every available update). Package downloads use cache-busting
  headers/query parameters; a package is only marked updated after its new
  file loads successfully, otherwise the old file is restored and `bad` is
  reported. A missing package name during
  `pkg install` prints `dep <name>` with a close-match suggestion when one
  exists (for example `dep rebot (robot?)`).

### Adding a package (contributor checklist)

1. Create `pkgs/<name>.lua` with the header comment, `D.<name>`, and cleanup
   on exit.
2. Add an entry to `index.lua` (`ver`, `desc`, `file`, `deps`).
3. Add a row to `README.md`.
4. Syntax check: `luac53 -p index.lua pkgs/*.lua` (or `load` in Lua).
5. Test with `pkg update` / `pkg install <name>` and exercise the command
   (including quitting and screen cleanup).

### Example package

```lua
-- hello 1.0 - print a greeting (adds: hello)
D.hello = function(a)
  if a == "" then
    W("hello from MiniOS\n")
  else
    W("hello " .. a .. "\n")
  end
end
```

### Full-screen app template

```lua
-- demo 1.0 - full-screen demo (adds: demo; deps: ui)
local g = fd("gpu")
if not g then return end
local W0, H0 = g.getResolution()

local function clr()
  if UI and UI.clear then UI.clear() else L() end
end
local function pk(t)
  local ev, _, c, k = computer.pullSignal(t)
  while ev and ev ~= "key_down" do ev, _, c, k = computer.pullSignal(t) end
  return c, k
end

D.demo = function()
  clr()
  W("demo: press q\n")
  while true do
    local c, k = pk()
    if c == 113 or c == 27 or k == 1 then break end
  end
  clr()
  W("demo: closed\n")
end
```

## 9. Compatibility & limits

- EEPROM core must stay **≤ 4096 bytes**; new functionality normally belongs
  in a toolkit on disk, not in the core.
- Real OpenComputers runs user code in a sandbox: `collectgarbage`, `io`,
  `package`, `require`, `os.exit` and `luajava` are not available. Do not
  depend on them in toolkits/packages. `collectgarbage("count")` is only
  available in emulator/standard Lua; detect with `pcall`.
- On real OpenComputers LuaJ, `computer.freeMemory()` returns `totalMemory/2`
  (a stub). Memory helpers should check `computer.getArchitecture()=="LuaJ"`
  and fall back to an estimate or the Lua heap.
- Avoid long busy loops without `pullSignal`/`computer.uptime` yields; screen
  apps should redraw on a timer or key event.
- Use `pcall` around component methods and filesystem calls that may fail on
  restricted hardware.
- Always restore screen colors and cursor state (`L()`/`UI.clear()`) when an
  app exits.

## 10. Related repositories

- MiniOS standalone repository: https://github.com/zip132sy/MiniOS
- Package repository: https://github.com/zip132sy/minios-packages
- Emulator repository: https://github.com/zip132sy/OC-Emulator
## 11. Language switching (i18n)

MiniOS ships a `lang.lua` toolkit that provides Chinese/English switching for
all toolkits and packages.

- `lang` or `lang toggle` - toggle between English and Chinese
- `lang zh` / `lang cn` - switch to Simplified Chinese
- `lang en` - switch to English (default)
- `lang status` - show the current language
- `F2` - global hotkey; `lang.lua` hooks `computer.pullSignal` and toggles the
  language while passing the key event through so full-screen apps redraw

The current language is stored in the global `LANG` (`"en"` or `"zh"`) and the
preference is persisted in `/lang.txt`. `lang.lua` is loaded from `/toolkits/`
at boot and installs `D.lang` / `D.language`.

Apps use a small local helper so they also work in English when `lang.lua` is
not present (`LANG` is nil and treated as English):

```lua
local function TR(en, zh, ...)
  local s = LANG == "zh" and zh or en
  if select("#", ...) > 0 then return string.format(s, ...) end
  return s
end

W(TR("hello from MiniOS\n", "来自 MiniOS 的问候\n"))
W(TR("Energy: %d / %d", "电量: %d / %d", e, em) .. "\n")
```

- Wrap every user-visible string with `TR(en, zh, ...)`; keep the English
  branch identical to the original text.
- Do not translate command names, key names, component identifiers, URLs,
  paths, protocol fields, or programmatic short diagnostic tokens.
- Keep format placeholders identical in both branches.
- Package index entries may include `desc_zh`; `pkg` displays and searches it
  when `LANG == "zh"`.
### UTF-8 display width helpers (Chinese text)

MiniOS renders CJK characters as 2 screen cells. `lang.lua` therefore exposes
global helpers that all toolkits and packages can use at runtime:

- `CHW(ch)` / `STRW(s)` - display width of one character / a string
- `CUTW(s, maxw)` - truncate a string to at most `maxw` display cells without
  splitting UTF-8 characters
- `PADW(s, n)` / `RPADW(s, n)` - pad left/right to `n` display cells

Use `CUTW(...)` instead of byte-based `:sub(1, width)` for every screen line,
status bar, help text and title. Also use `STRW` when calculating layout widths
(e.g. centering or right-aligning a Chinese label). The shell (`sh.lua`), the
core `W()` writer and `nano` advance the cursor by the display width of each
wide character, so adjacent CJK characters render without overlap or missing
halves.