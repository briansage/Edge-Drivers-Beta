# Agent Instructions

Fork of `Mariano-Github/Edge-Drivers-Beta`. A collection of SmartThings Edge driver
packages in Lua.

## Agent configuration

`.agents/` holds everything any agent can use. `AGENTS.md` is the index; read the file
a trigger names before doing that work.

| Trigger | Read |
|---|---|
| Adding or changing a fingerprint, or choosing a device profile | `.agents/rules/fingerprints.md` |
| Writing or reviewing driver Lua: handlers, sub-drivers, lifecycle events, default handlers | `.agents/skills/understanding-lua-libraries/SKILL.md` |
| Writing or changing a profile, capability, preference or `config.yml` | `.agents/skills/understanding-profiles/SKILL.md` |
| Changing the lint gates, formatting, or agent layout | `.agents/decisions.md` |

`.agents/skills/` holds skills, one `<name>/SKILL.md` each, invoked by a trigger in the
table above.
`.agents/reference/` holds material consulted on demand.

Keep this table current. Adding a file under `.agents/` means adding its trigger here,
in the same change.

## Driver changes

Use a standard capability where one fits; add a custom capability only when none does.

Ask before changing a profile YAML, adding a custom capability, or changing
`permissions` in `config.yml`. Devices already installed on the hub use them.

## Verification

Run `make check` after every edit. It passes when counts stay at or below the
baselines in the Makefile and there are no syntax errors.

```
make check         # the gate: lint + fingerprints
make lint-signal   # undefined globals, shadowing, dead branches
make lint-summary  # counts by warning code
make fingerprints  # fingerprints.yml against profiles
```

Both gates ratchet against a baseline in the Makefile. Lower `BASELINE` and
`FP_BASELINE` whenever a count drops, to lock the gain in.

The gates cover the drivers listed in `DRIVERS` in the Makefile. Before editing a
driver not on that list, add it and re-measure both baselines with it included:

```
make lint DRIVERS="<list> <new-driver>"          # set BASELINE to the warning count it prints
make fingerprints DRIVERS="<list> <new-driver>"  # set FP_BASELINE to the problem count
```

`make test` runs each gated driver's `src/test/test_*.lua` with plain `lua` from the
driver's `src/`, so those tests may only `require` the driver's own modules. Upstream
tests that use `integration_test` need the SmartThings lua_libs and fail under
`make test`; keep them out of gated drivers or rename them so the glob skips them.
`make check` is the local gate.

To make driver logic testable, put it in a module that does not require `st.*`. Its
test is a plain Lua script: it sets `package.path = "./?.lua;" .. package.path`,
requires the module, and checks behavior with `assert`.
`zigbee-light-multifunction-sage/src/test/test_send_limiter.lua` is the pattern.

GitHub Actions runs `make check` and `make test` on every pull request and every push
to `main` (`.github/workflows/ci.yml`).

Configuration lives in `.luacheckrc`. The Edge runtime is sandboxed Lua 5.3 and every
`st.*` module arrives via `require` at runtime, so `std = "lua53"` is the baseline.
Whitespace codes and unused arguments are filtered; framework handler signatures are
fixed at `(driver, device, cmd)`.

## Formatting

Format one file at a time, as part of work you are already doing in it:

```
make fmt-check FILE=path/to/file.lua
stylua path/to/file.lua
```

Settings in `stylua.toml` match the repo's existing style: 2-space indent, 120 columns,
double quotes.

## Tooling

| Tool | Version | Purpose |
|---|---|---|
| `lua` | 5.3.6 | the Edge runtime's language version, for running driver tests |
| `luacheck` | 1.2.0 | static analysis, wired to `make lint` |
| `stylua` | 2.6.0 | single-file formatting |
| `smartthings` | 3.0.1 | packaging, channels, hub install, logs |

`lua` is pinned in `mise.toml`; run `mise install`. The rest are in the `Brewfile`;
run `brew bundle`. The SmartThings CLI comes from the official
`smartthingscommunity/smartthings` tap.

## SmartThings CLI

Authentication is implicit: the first command needing it opens a browser.

Use non-interactive flags. Every command needed for deployment accepts them:

```
smartthings edge:channels:create --input channel.json
smartthings edge:drivers:package <dir> --channel <id> --hub <id>
```

Deploy with `make deploy DRIVER=<dir>`. It runs `make check`, accepts only drivers in
`DRIVERS`, and reads `CHANNEL` and `HUB` from `.env` in the repo root, copied from
`.env.example`:

```
CHANNEL=<channel id>
HUB=<hub id>
```

`.env` stays out of git. If `make deploy` reports them unset, ask for the IDs rather
than looking them up.

`smartthings edge:drivers:logcat` streams from the hub and belongs in a real terminal.

Other hub commands:

```
smartthings edge:drivers:installed --hub <id>
smartthings edge:drivers:switch <device-id> --hub <id> --driver <driver-id>
smartthings edge:drivers:uninstall <driver-id> --hub <id>
```

An unrecognized subcommand surfaces as a `TypeError: ... 'isAxiosError' in undefined`
stack trace. Read it as "no such command" and check `smartthings --help`.

## Account facts

- Capability namespace: `watchangel42614`, owner type `organization`.
- Custom capabilities under `legendabsolute60149.*` are readable across accounts and
  resolve from this fork's profiles as written. Forking one into `watchangel42614.*`
  is required only to change its definition.
- Deployment targets a channel owned by this account, with the hub enrolled in it.

## Git

Remotes: `origin` is the fork, `upstream` is `Mariano-Github/Edge-Drivers-Beta`. Keep
diffs against upstream small and scoped to the change at hand.

Global `~/.gitignore` may ignore dotfiles. Stage each dotfile that belongs in version
control by its exact path: `git add -f .luacheckrc`. Once tracked, it stays tracked.

## Known and Accepted Open items — *edit this list as open items are addressed*

These drivers are outside `DRIVERS`. Add a driver to the gate before fixing its item.

- `eaton-5-scene-keypad/init.lua` calls `bit32.replace` and `bit32.extract`. Confirm the
  Edge runtime provides `bit32` via `logcat` against real hardware, then either add it to
  `globals` in `.luacheckrc` or rewrite with Lua 5.3 operators (`& | ~ << >>`).
- `aeotec-nano-shutter/init.lua:60` declares `basic_report_handler` at global scope. Add
  `local`, and reference it through the subdriver's handler table.
- `zwave-smoke-alarm/src/init.lua:70` passes `self` to `update_preferences`. Pass `driver`,
  matching the call at line 91.
