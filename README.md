# nix-config

Felipe's personal NixOS/nix-darwin configuration. It follows a feature-first,
dendritic composition model: hosts
compose reusable profiles and features without duplicating policy.

## Hosts

| Host | OS | Role |
|---|---|---|
| `zaros` | NixOS, x86_64 | Desktop, gaming and development |
| `saradomin` | NixOS, x86_64 | Headless home server |
| `saradomin-zfs` | NixOS, x86_64 | Saradomin on the ZFS layout, until the reinstall of [docs/saradomin-zfs.md](docs/saradomin-zfs.md) |
| `saradomin-vm` | NixOS, x86_64 | Server VM variant |
| `macbook` | nix-darwin, Apple Silicon | Development laptop |

Zaros defaults to **Umbriel + Noctalia**, with **Noctalia Greeter** for login.
Hyprland (UWSM-managed) is also available at login. i3/Xorg and the Caelestia shell
stay available as optional imports.

To see what a host installs, run `make inventory HOST=zaros`. To see every
feature and the hosts that import it, run `make catalog`.

Saradomin's DNS architecture and router setup are documented in
[`docs/dns.md`](docs/dns.md).

## Architecture

The dependency direction is **host -> profile -> feature -> upstream module**.
Hosts own machine facts and explicitly import profiles and selected features;
profiles compose features and policy; features must not depend on profiles or
hosts. In each host directory, `default.nix` imports local files, profiles and
features. Start in `settings.nix` for the hostname, state version and other
general settings. Use a local topic file when related settings are easier to
edit together.

| Host | Local settings files |
|---|---|
| `zaros` | `desktop.nix` for monitors and the default session, `power.nix` for Wake-on-LAN and remote suspend, `backups.nix` for Restic paths, `system-disk.nix` for the Disko/Btrfs layout of the system disk, `data-disk.nix` for the Disko/Btrfs layout of the data disk, with the scratch and VM directories, `data-disk-services.nix`, which points services and the Nix build directory at its areas, and `vm.nix`, which boots both layouts in QEMU; [docs/installer.md](docs/installer.md) reinstalls the system disk |
| `installer` | `settings.nix` for the installer ISO: flakes, Disko, rsync, ZFS and SSH keys (`nix build .#installer-iso`); [docs/installer.md](docs/installer.md) reinstalls a host with it offline |
| `macbook` | `desktop.nix` for Firefox profiles and the shortcut to the personal profile |
| `saradomin` | `network.nix` for DNS and cluster access, `storage.nix` for ZFS (host ID, ARC limit, the `media` pool) and the media and download directories, `hardware.nix` for the HDD power setting, `disk.nix` for the installed ext4 layout, `zfs-disk.nix` for the Disko/ZFS layout of the SSD with its daily snapshots, which `saradomin-zfs` uses, and `disk-guard.nix`, which keeps each layout from activating over the other; [docs/saradomin-zfs.md](docs/saradomin-zfs.md) moves saradomin to ZFS |

`modules/flake/configurations.nix` explicitly constructs the NixOS and
nix-darwin configuration outputs from those hosts.

Features are grouped into eight topic domains: `ai`, `dev`, `shell`, `desktop`,
`apps`, `games`, `services`, and `system`. A feature stays cohesive and cross-platform
within its domain. Its excluded local `config/` directory is for internal
implementation files, manually imported by the discovered feature entrypoint.

`modules/profiles/` contains the `base`, `desktop`, `development`, `ai`, and `server`
compositions. `base` provides shared policy without optional system integrations;
`desktop` provides the desktop foundation and shared graphical applications,
and selects no session, shell or login manager;
`development` provides the programming workbench and Kubernetes tools without
selecting AI clients or language toolchains. `ai` composes Claude Code, Codex
and Herdr; OpenCode and GitHub Copilot CLI stay importable but unselected;
macbook and zaros explicitly import that platform
profile, which forwards its Home Manager composition. Hermes remains an optional
host selection, and ai-usagebar is not included. `server` provides headless
base/server policy. `server` does not
implicitly enable optional services: hosts select them through feature imports.

OpenCode, Claude Code, and Codex share the `playwright-mcp`, `linear-mcp` and `github-mcp`
Home Manager aspects through the native MCP registry. Linear connects directly
to `https://mcp.linear.app/mcp`; after activation, authorize it in OpenCode's
`/mcps` menu, Claude Code's `/mcp` menu, or with `codex mcp login linear`.
Authorize each client separately on each machine. Home Manager merges the
registered servers into Codex's writable `~/.codex/config.toml`, preserving
unrelated local settings.
GitHub runs the official Nix-packaged MCP server locally, without Docker. Its
launcher obtains a token at runtime from the active `gh` account on `github.com`;
credentials are never embedded in Nix configuration or the store. Run
`gh auth login --hostname github.com` in a private terminal if needed. Existing
GitHub/organization permissions still apply; no extra scopes are granted by this
configuration. GitHub Copilot CLI remains a package-only selection.
Zaros also imports `grafana-mcp`, which connects to
`https://grafana-mcp.ftm.dev.br/mcp` and authorizes through the same OAuth flow
as Linear (use `codex mcp login grafana` in Codex). A user-scope `grafana`
server in `~/.claude.json` hides
the managed one in Claude Code; remove it with
`claude mcp remove grafana -s user`, then authorize `plugin:hm:grafana`.

Zaros also imports `mapa-mcp`, which is for Orca bots only. It does not register
an MCP server. It installs a `mapa-mcp <bot>` launcher, which reads the bot's
service token from `/run/secrets/mapa-mcp/<bot>-token` and runs `mcp-proxy` in
stdio. The proxy connects to `https://mapa-mcp.ftm.dev.br/mcp` and sends the
token as a bearer. Each bot gets the launcher through
`orca bot tools add "/etc/profiles/per-user/felipe/bin/mapa-mcp <bot>" --name mapa --bot <Bot>`.
The token stays out of `programs.mcp`, because otherwise every Claude Code
session on the host would act as the bot. To add a bot, add its name to `bots`
in the aspect and a `<bot>-token` to `secrets/mapa-mcp.yaml`. The server side
is `MCP_SERVICE_TOKENS` in gielinor (ADR-107 in mapa-do-acerto).

On Linux, Playwright MCP attaches to the agent Chromium through the Playwright
MCP Bridge extension, which asks to confirm each connection. Zaros imports
`playwright-mcp-credentials`, which decrypts the extension's token from
`secrets/playwright-mcp.yaml` (key `extension-token`) to
`/run/secrets/playwright-mcp-extension-token`. A wrapper reads that file when
the MCP server starts and exports `PLAYWRIGHT_MCP_EXTENSION_TOKEN` to that
process only, so the extension connects without the confirmation page. Copy
the token from the extension's manage page and store it with
`sops edit secrets/playwright-mcp.yaml`. While the file is missing or the value
is empty, the confirmation page returns.

The `ai` profile also imports Herdr. It publishes its skill and a global rule
to OpenCode and Claude Code. Inside a Herdr pane (`HERDR_ENV=1`) outside Orca,
the rule has agents create worktrees with `herdr worktree create` and run
long-lived processes in sibling panes. In Claude Code, a `PreToolUse` hook
denies `git worktree add` in every Herdr pane, because Claude's
`WorktreeCreate` hook does not see worktrees made through Bash; inside Orca,
its reason points to an Orca worker (`orca orchestration worker-start`)
instead. Outside Orca, Claude creates and enters worktrees with
`EnterWorktree`, under `<repo>/.claude/worktrees/`, because entering a path
outside the repository asks for confirmation each time. A `PostToolUse` hook,
shipped as a plugin so that hooks other tools add to `settings.json` cannot
displace it, then moves Claude's pane into a Herdr workspace for the worktree, replacing
the idle shell Herdr opens there. `ExitWorktree` moves the pane back to the
main checkout's workspace. Claude hands delegated or parallel work to
subagents, isolated in their own worktrees when they change files, and removes
a subagent's worktree once its branch is pushed or abandoned. It starts a
separate agent session only when the user asks for one: `herdr agent start`
launches it in the root pane of a `herdr worktree create` workspace, and the
session that started it removes the worktree, closing the agent, once its
branch is pushed or abandoned. A subagent that works on
a path inside another Herdr worktree gets a read-only pane in that worktree's
workspace, which shows its prompt, tool calls and results live and closes when
it stops. Subagents never get panes in their parent's workspace, and a
worktree Claude creates for an isolated subagent has no Herdr workspace, so
that subagent gets no pane.

Zaros also imports Orca. With Claude Code enabled, it publishes a global rule
for sessions inside Orca (`ORCA_TERMINAL_HANDLE` set): Orca owns worktrees, the
agent that opens a pull request owns it until it is ready to merge, and merges
it only after another agent verifies it independently. Inside Orca, this rule
replaces the Herdr rule, even when `HERDR_ENV=1`: agents get worktrees from
Orca, never through `git worktree add`, `EnterWorktree` or
`herdr worktree create`. The Herdr rule applies only outside Orca; its
`git worktree add` guard still denies inside Orca, with a reason that names the
Orca worker.

Orca is an AppImage in a buildFHSEnv sandbox, and its agents inherit that
sandbox. To let the sandbox's glibc find `/etc/ld.so.cache`, bubblewrap mounts a
tmpfs with `ld.so.cache` and `ld.so.conf` links over glibc's `etc/`, in the
sandbox only. The store on disk does not change, but a Nix client reads store
contents through its own mount namespace. Only `${glibc}/etc` differs, but
inside Orca `nix store verify`, `nix-store --verify-path`,
`nix-store --verify --check-contents`, `nix store repair`, `nix-store --dump`,
`nix-copy-closure` and `nix copy` from the local store therefore see that glibc
path as modified, and `nix copy --to file://` writes the sandbox's version. The
rule tells agents to run these commands through
`systemd-run --user --pipe --wait --quiet --same-dir --`, which runs them in the
host namespace and keeps the working directory, so relative paths still
resolve. Repairing such a path breaks the running Orca: the repair replaces
the directory, the kernel detaches the sandbox's mount, and the `orca` CLI
then fails to find `libglib-2.0.so.0` until Orca restarts.

Platform profiles forward their Home Manager composition to the primary user
through `home-manager.sharedModules`. Hosts select a platform profile once; additional Home Manager imports are for
independently selected user-only features, not a second copy of the profile.

Generic SSH, programming and Kubernetes tooling do not provision secrets.
Hosts explicitly import `ssh-credentials`, `programming-credentials` and
`k8s-credentials` when they need the existing SOPS-backed integration. Credential
companions import their own SOPS prerequisite, as does Restic. The default base
and server compositions therefore work without system SOPS integration.

Shared inventory defaults merge per setting. For example, overriding
`my.infrastructure.ssh.hosts."github.com".IdentityFile` preserves the other
settings for GitHub and all unrelated hosts. The same holds for
`my.infrastructure.machines`, the network facts machines use to reach each other
(LAN and tailnet addresses, MagicDNS names, the Wake-on-LAN MAC). Hosts derive
values such as the Blocky listener, the tailnet route and `wake-zaros` from it
rather than repeating literals. The `openssh` feature authorizes
`my.infrastructure.ssh.authorizedKeys`, and `internal-ca` trusts the home-lab CA.

OpenClaw's configuration and flake dependency have been retired. Existing runtime
data and the encrypted legacy credential are preserved; their deletion or
revocation is a separate operation.

`import-tree` discovers Nix files under `modules/`, except paths matching
`*/config/*`. A feature is a single `<domain>/<aspect>.nix`, or a
`<domain>/<aspect>/` directory with the entrypoint `<aspect>.nix`, an optional
`checks.nix`, and everything else (helpers, scripts, data, images) in `config/`.
A feature registers the relevant `flake.modules.nixos.<aspect>`,
`flake.modules.darwin.<aspect>`, and/or `flake.modules.homeManager.<aspect>`
entry, named after its file; `checks.repository-structure` enforces the layout.
Flake-parts composition uses `config.flake.modules`; plain hosts consume the
final `self.modules`. Discovery is automatic, but registration and
activation/composition remain explicit.

`modules/flake-parts.nix` declares `flake.modules` like upstream flake-parts but
keys each registration, so an aspect imported along several paths (Neovim via
`base` and `development`, SOPS via every credential companion) is merged once.
Encrypted files are referenced as `secretsDir + "/<file>.yaml"`.

`modules/inventory/infrastructure.nix` is typed personal SSH, Kubernetes and
machine network data. It is inventory only, not generated host composition.

## Options and composition

`base` owns identity, core policy, theming, shell, Git, SSH, editor and CLI
defaults. `desktop` owns the graphical stack. Importing a registered feature
module activates it; automatic registration alone does not. Hosts opt into
optional integrations directly, while profiles compose shared selections:

```nix
imports = [
  self.modules.nixos.docker
  self.modules.nixos.wol
];

my.wol.interface = "enp12s0";
```

Typed options configure imported features, such as `my.wol.interface` and
`my.restic.paths`. Feature-specific options are available only when the module
is imported; removing a feature also means removing its settings. There is no
additional `my.<feature>.enable` selector. Enable flags remain appropriate for
optional subfeatures such as `my.ai.hermes.web.enable`. Custom AI settings share
`my.ai`: Hermes uses `hermes`. Hermes and Ollama remain explicitly selected optional features.

The optional [Craft suite](docs/artcraft.md) comes from the auto-updated
[`artcraft-flake`](https://github.com/FelipeMalacarne/artcraft-flake) input.
Import the Home Manager `artcraft` aspect and select apps with
`programs.artcraft.apps.<app>.enable`; every app defaults to disabled, and
Zaros selects only FilmCraft with `programs.artcraft.mcp.enable`. Pick up new
releases with `nix flake update artcraft`.

The Home Manager `chronicle` aspect installs the
[Chronicle](https://github.com/FelipeMalacarne/chronicle) CLI from the
`chronicle` input. Its NixOS companion `chronicle-agent` runs `chronicle agent`,
the Microbot control agent, as a lingering `chronicle-agent` user service,
configured through `my.chronicle.agent`; the Zitadel machine user's client
secret comes from SOPS (`secrets/chronicle-agent.yaml`) and reaches the agent
only as a file path. A host imports it once that secret exists;
[`docs/chronicle-agent.md`](docs/chronicle-agent.md) covers the settings, the
headless runtime and the steps to enable it.

A host selects a desktop session by importing its aspect: `hyprland`, `umbriel`
or `i3`. Each imported session adds itself to `my.desktop.sessions`, and
`my.desktop.defaultSession` must be one of them. Zaros imports `hyprland` and
`umbriel` with default `"umbriel"`. Each compositor maps that default to its native login
identifier: `umbriel`, `hyprland-uwsm`, or `none+i3`.

A host selects a shell by importing `noctalia` or `caelestia`. The imported shell
sets `my.desktop.shell`, which stays `none` when no shell is imported, and two
imported shells fail evaluation. The shell is independent of the login manager. Providers own their commands, packages, settings and startup.
Noctalia supports both Wayland compositors: Hyprland's startup Lua launches the
configured binary once through `uwsm app`; Umbriel's native autostart launches
the same binary once directly. There is no shared Noctalia systemd startup unit.
Caelestia uses its official HM unit scoped to the Hyprland UWSM target and is not
supported with Umbriel. An X11-only selection must not import a shell.

Umbriel's `start-umbriel` owns `umbriel.service` and `umbriel-session.target`;
do not wrap it in UWSM. Hyprland retains its UWSM lifecycle. The shell owns idle:
Noctalia locks after 180 seconds and turns displays off after 240 seconds through
its native compositor backends, and pauses both while an application holds an
`org.freedesktop.ScreenSaver` inhibit, as browsers do during video playback.
Hypridle and Swayidle are not used: they ignore those D-Bus inhibits, which
Noctalia owns. Portals route per desktop (`umbriel;gtk`, `hyprland;gtk`)
with GTK as the common fallback.

Monitor facts live in `hosts/zaros/desktop.nix`. Umbriel matches the exact
make/model/serial in `match.waylandDescription`, not connector names. The main
identity is `Samsung Electric Company Odyssey G61SD HNBYB00003` (live Wayland
probe on DP-4); the portrait secondary is
`Samsung Electric Company LS27A600U HNMW900149` (historically confirmed,
currently disconnected). Its 90-degree rotation and workspaces 6-9 remain
declared. The original XRandR outputs DP-1 and HDMI-A-1 stay separate, with
existing modes, refresh rates and positions preserved.

Monitor requirements follow the selected sessions: Wayland-only hosts need no
XRandR connector and may use HiDPI scaling; i3 selections still require their
XRandR identity and scale 1.

Zaros declares its named workspaces under each `my.desktop.monitors` entry in
`hosts/zaros/desktop.nix`. Hyprland, Umbriel and i3 use the workspace number for
their native workspace ID and for the shortcuts. Mod+number focuses a workspace,
and Mod+Shift+number moves the current window there. The primary monitor has
Browser, Editor, Agents, Games and Utility. The secondary has Chat, Media,
Status and Spare.

The host also declares shared launcher shortcuts in Home Manager under
`my.desktop.launchers`. Mod+Shift+A opens the Herdr desktop entry in the
configured terminal. Mod+Shift+D opens the Discord web app through its existing
desktop entry.

Desktop application bindings and Dolphin share
`my.desktop.terminalCommand` and `my.desktop.terminalDesktopId`; override both
together when selecting a different compatible terminal.

Adding a provider requires a provider aspect whose NixOS half sets the option and
forwards its Home Manager half, a command registry entry, a host import, and
variant checks.

Noctalia uses the native v5 package and `programs.noctalia` Home Manager module.
Reusable UI preferences live in
`modules/features/desktop/noctalia/config/settings.toml`. Nix reads that baseline
and supplies a Stylix-derived palette, dynamic fonts, opacity, home-directory
paths, and initial wallpaper to produce `~/.config/noctalia/config.toml`. Startup
and keybindings use the same configured package and the `noctalia msg` interface.
Its `idle.behavior` settings own idle timeouts.

The old v4 JSON settings and QML plugins are not compatible with v5. The built-in
screenshot widget replaces the old screenshot plugin, but recording, model usage,
KDE Connect, Docker, and Tailscale widgets need separately selected native plugins.
Use `noctalia config export` for the merged v5 TOML settings. GUI changes are stored
in `~/.local/state/noctalia/settings.toml` and override the declarative settings.
The feature uses `bar.default` to merge with existing GUI bar settings rather
than create a second bar. Saved wallpaper paths also take precedence, including
per-monitor paths; an old path to a missing file must be updated in the UI or with
`noctalia msg wallpaper-set <path>`.
Do not reuse the old JSON export as v5 configuration.

### Noctalia UI workflow

Edit preferences in Noctalia's settings UI; changes apply immediately and persist
across rebuilds in the writable settings override. No rebuild or export is needed
just to keep using those changes. To capture them as the repository's baseline:

```sh
make noctalia-export
git diff -- modules/features/desktop/noctalia/config/settings.toml
make check
```

The exporter uses the pinned shell's `config export merged`, not the full defaults
dump. It validates a cleaned temporary file before atomically replacing the TOML
baseline. It never activates the system, reloads Noctalia, or changes the live
settings override. Subsequent builds use the new baseline; existing GUI overrides
still win until you reset those preferences in the UI.

The shared export excludes Nix-managed values, monitor/device identifiers,
desktop/lock-screen widget placements, wallpaper paths, calendar accounts, and
plugin-specific configuration. Those local settings stay on the machine; enabled
plugin IDs and reusable core preferences are retained. Known obsolete native
settings are cleaned, and a `main`/`default` duplicate bar is rejected rather than
silently exported. Review the diff before committing: custom commands, labels,
and retained widget/provider settings can still contain private information.

### Login manager

Zaros explicitly imports `self.modules.nixos.noctalia-greeter`; the desktop
profile imports neither Greeter nor SDDM. Greeter forwards the native default
session and discovers all retained sessions. i3 uses a scoped X11 helper that
passes the generated NixOS `xserverrc` explicitly to installed `startx`; its
projected session entry wraps the original legacy WM argument with `sessionData.wrapper` and
`DESKTOP_SESSION=none+i3`, preserving Home Manager and NixOS session setup.
i3 owns its XRandR topology, so it does not depend on SDDM's setup script.

Login requires authentication: no autologin or greetd `initial_session` is
configured. Appearance sync from Noctalia's UI also requires administrator
authentication through the packaged Polkit policy and `secure-sync-v1` helper.
`passwordless-sync-users` stays empty. Greeter theme, palette and wallpaper are
intentionally left sync-controlled rather than pinned by Nix; keyboard and
monitor facts remain declarative. Selecting another shell does not remove Greeter.

To revert to SDDM, replace Zaros's explicit `noctalia-greeter` import with
`self.modules.nixos.sddm` and choose the desired sessions/default. Do not enable
both login managers. This is a configuration change, not permission to deploy.

## Language toolchains

Each language stack is one package list in
`modules/features/dev/toolchain/config/toolchains.nix`: `go`, `laravel`,
`node`, `python`, `elixir` and `cloud`. The list feeds two outputs.

- The Home Manager aspect `toolchain-<name>`. A host installs a stack by importing
  it into its user, as zaros and macbook do.
- The dev shell `devShells.<system>.<name>`. Run `nix develop .#laravel`, or
  reuse a stack in another flake:

```nix
devShells.default = pkgs.mkShell {
  inputsFrom = [ inputs.nix-config.devShells.${system}.laravel ];
};
```

A consuming flake also locks this repository's inputs, so its `flake.lock` grows
by about 78 nodes.

## Setup and secrets

The encrypted file is `secrets/secrets.yaml`, managed by SOPS and age. Bootstrap
the host key without putting it in shell history or printing it:

```bash
sudo install -d -m 700 /var/lib/sops-age
sudoedit /var/lib/sops-age/keys.txt
sudo chmod 600 /var/lib/sops-age/keys.txt
make secrets
```

The key must match `.sops.yaml`. Checks never decrypt secrets.

## Safe commands

Use `nix develop path:.` for the native validation tools (Make, Nix, formatter and
linters). Per-system package policy is declared in the flake; validation does
not need `NIXPKGS_ALLOW_UNFREE` or whole-flake `--impure` evaluation.

```bash
make fmt             # pinned treefmt formatter
make fmt-check       # formatting check
make eval-check      # fast, no-build evaluation check
make check           # full flake check and relevant builds
make inventory HOST=zaros  # aspects and packages one host installs
make catalog         # every aspect and the hosts that import it
make build-all       # all NixOS closures (Linux only)
make build-darwin    # MacBook closure
make build HOST=zaros
```

`make build-all` and `make build-darwin` build
`packages.<native-system>.host-closures`, derived from the explicit configuration
outputs. Adding a host does not require editing another Make host list.

On Darwin, Firefox uses its upstream native profile directory under
`Library/Application Support/Firefox`, rather than Linux's `.mozilla/firefox`.
No browser data is migrated by this refactor: review existing profiles before
activation.

SketchyBar's CPU helper is built from source as `packages.aarch64-darwin.sketchybar-helper`;
the generated startup configuration never compiles inside the linked config directory.
Darwin hotkeys keep `alt+shift+w` for quit and `alt+shift+x` for warp-next;
top-edge resize uses `alt+ctrl+w`, and x-axis mirror uses `alt+ctrl+shift+x`.

Activation commands remain guarded: `switch`, `test`, and `boot` require the
local hostname unless `DANGEROUS_ALLOW_LOCAL_CROSS_HOST=1` is explicit, while
rollback is always local-host-only. Direct deployment commands are:

```bash
sudo nixos-rebuild switch --flake .#zaros
darwin-rebuild switch --flake .#macbook
```

## Extending it

Add a feature entrypoint under the appropriate `modules/features/<domain>/`,
register its module, and compose it in a profile or host. Its import should
activate the feature; add typed options for configurable settings rather than
a second activation selector. Put large implementation files in a
feature-local `config/` directory and import them from the entrypoint. Add a
desktop provider by implementing its aspect, shell command registry entry, and
completeness assertion. Add a host directory under `hosts/`, then update
`modules/flake/configurations.nix` and its behavioral expectations. Native closure
checks, the build selector and directory/output consistency follow automatically.

Keep feature checks beside their feature, using excluded implementation files
under `config/` where useful. `modules/checks/lib.nix` gives every perSystem
module `fixtures` (synthetic NixOS configurations from `modules/checks/config/`),
`evalHome` (Home Manager modules for a throwaway user) and `mkAssertCheck`, which
takes `{ assertion; message; }` records and reports every failure at once.
`modules/checks/host-policy.nix` owns rules about concrete hosts, such as servers
staying headless and free of GPU workloads; it does not restate values a host
sets. Do not hide required integrations by adding them to every fixture.

## Issue backlog

Open work lives in the `nix-config` project in Linear (team `FEL`), with Linear
priority (formerly `P1`–`P3`) and the labels `needs-decision` or `deferred`. Each
issue records evidence, scope, acceptance criteria and approval boundaries; an
issue does not authorize deployment, credential changes, destructive storage work
or live tests. The GitHub issues #2–#29 were migrated there and closed; the former
Markdown backlog is in git history before its removal.

## Validation and deferred work

Use `make eval-check` for evaluation, `make fmt-check` for formatting, and
`make check` or `nix flake check path:.` for full validation. There is no CI;
run the checks locally before switching. Native graphical
session, backup/restore, deployment and security-runtime checks remain
operational follow-ups. Password-hash ownership, SSH/firewall policy, broad
Tailscale trust, Disko device safety, Darwin SOPS bootstrap and backup/restore
verification are deliberately deferred.

The Linux checks include `desktop-sessions` (variants built by importing aspects, plus
rejections for two shells and for an X11-only selection with a shell),
`umbriel-config` (generated TOML validated by the native CLI), and
`greeter-sessions` (actual upstream discovery/argv/environment code and installed
`startx` server selection with mocked xinit/Xorg, including declarative server
arguments, seat/VT, Xauth and client routing). These checks do not launch a
compositor, Xorg, or a physical login session. Existing shell-provider, Lua and TOML-export checks
remain in place.

Real NVIDIA rendering, login, both physical monitors, suspend/resume, gaming,
Xwayland and portal capture remain deferred pending explicit approval. A future
activation should be a controlled next-boot trial with a known-good generation
and TTY recovery available, not a live greeter restart. Building does not authorize
`boot`, reboot, logout, activation or any service restart.
