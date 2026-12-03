# AGENTS.md

## Build & Rebuild

- Format all `.nix` files before committing: `alejandra .`
- Rebuild `nixos` host: `sudo nixos-rebuild switch --flake .#nixos --impure` (--impure required for vendor .deb at /home/kerby/.local/share/nixcfg-vendor/)
- The helper script `bin/nix-rebuild.sh` chains format → rebuild → git commit with generation metadata

There is no CI, no lint step, and no test suite. A successful `nixos-rebuild switch` is the only validation.

### Future fix — drop the `--impure` flag

Every rebuild needs `--impure` because `overlays/default.nix:7-9` sets the
`bitwig-connect-control-panel` package's `src` to an absolute path **outside the flake**:

    src = /home/kerby/.local/share/nixcfg-vendor/bitwig-connect-control-panel-1.0.deb;

Nix pure evaluation forbids absolute paths to files outside the flake, so a plain
`nixos-rebuild switch --flake .#nixos` fails: "access to absolute path ... forbidden
in pure evaluation mode". `--impure` lifts that restriction. The vendored `.deb`
lives in `~/.local/share/nixcfg-vendor/` (outside the repo by design; `.gitignore:2`
also ignores a `vendor/` copy). Annoying but not blocking.

To make plain (pure) rebuilds work, pick one:

1. **`pkgs.requireFile`** (recommended, least disruptive) — the standard NixOS idiom
   for non-redistributable software. Build prompts for the local path; stays pure.
   `bitwig-studio` itself is commonly packaged this way.
2. **Fixed-output hash** — `fetchurl` over `file://` + `sha256`. Pure *and*
   integrity-checked, but recompute the hash if the `.deb` ever changes.
3. **Track the `.deb` in the flake** — un-ignore `vendor/bitwig-connect-control-panel-1.0.deb`,
   commit it, reference via a relative path. Works but commits a binary to git.

Offending references: `overlays/default.nix:7-9` (the `src =` assignment) and
`pkgs/bitwig-connect-control-panel.nix:44` (`inherit src;`).

## Architecture

Flake-based NixOS + Home Manager config for the `nixos` laptop. Home Manager is used *only* as a NixOS module — there is no standalone `home-manager switch`.

Module layout:
- `hosts/<host>/` — NixOS system config per machine
- `hosts/common/` — shared system modules (neovim via nixvim, users)
- `hosts/features/` — optional system features gated by `lib.mkEnableOption` + `lib.mkIf cfg.enable`
- `home/kerby/` — user `kerby` home-manager profiles; `home.nix` is shared, `<host>.nix` per host
- `home/common/` — shared home-manager config
- `home/features/` — optional home features (same enable/disable pattern)
- `pkgs/` — custom derivations (vidplayvst, bitwig-fhs)
- `overlays/default.nix` — `additions` (pkgs/), `modifications` (empty), `stable-packages` (from `nixpkgs-stable`)

## Secret Safety

This repo has a pre-commit hook in `.githooks/pre-commit` that scans staged
additions for common API key patterns (OpenRouter, Tavily, GitHub tokens, AWS
keys, and generic `*_KEY=` assignments). It also verifies that sops-encrypted
files are actually age-encrypted before commit.

If you're cloning fresh, activate the hook:
```bash
git config core.hooksPath .githooks
```

To bypass when you know the match is a false positive (e.g. env var name in
comments, test fixture, regex example):
```bash
git commit --no-verify
```

Key import chain: `hosts/users/kerby.nix` → `../../../home/kerby/${hostName}.nix` → `../common` + `../features/**` + `./home.nix`

### SOPS Secrets

API keys and secrets are managed via [sops-nix](https://github.com/Mic92/sops-nix)
using age encryption derived from SSH keys.

- **Edit a secret**: `cd ~/nixcfg && nix run nixpkgs#sops hosts/nixos/secrets/secrets.yaml`
  This opens the encrypted file in `$EDITOR`. On save, sops re-encrypts for all
  authorized recipients defined in `.sops.yaml`.
- **Add a new secret**: Declare it in `sops.secrets.<name>` in
  `hosts/nixos/configuration.nix` and add the key to `secrets.yaml` via the edit
  command above.
- **Add a recipient**: Generate an age public key from an SSH key, add it to
  `.sops.yaml`, then re-encrypt existing files with
  `nix run nixpkgs#sops -- updatekeys hosts/nixos/secrets/secrets.yaml`.
- **Decrypted paths**: Secrets appear at `/run/secrets/<name>`, owned by
  `root:root` with mode `0400`. Use `sops.secrets.<name>.owner` to change
  ownership (requires the user/group to already exist at activation time).
- **Key files**:
  - Admin age identity: `~/.config/sops/age/keys.txt` (derived from
    `~/.ssh/id_ed25519` via `ssh-to-age`)
  - Machine identity: `/etc/ssh/ssh_host_ed25519_key` (imported automatically by
    `sops-install-secrets` at boot)

Usage pattern for a systemd service that needs env vars:
```nix
sops.secrets."agent-env" = {};
systemd.services.my-service = {
  serviceConfig.EnvironmentFile = [ config.sops.secrets."agent-env".path ];
};
```

## Conventions

- State version locked to **24.11** for both NixOS and Home Manager. Do not bump without explicit instruction.
- Feature flags: `hosts/features/default.nix` aggregates system-level toggles; individual hosts enable them via `features.<name>.enable = true`
- `specialArgs.{inputs, outputs}` is passed to all NixOS modules — `inputs` and `outputs` are available in module arguments
- Custom packages are exported for 5 systems (`x86_64-linux`, `aarch64-linux`, `i686-linux`, `x86_64-darwin`, `aarch64-darwin`) but only `x86_64-linux` is actually used
- `allowUnfree = true` is set in the flake's package exports

## Declarative Configuration

**All changes to this machine's configuration must be made by editing Nix files
under ~/nixcfg/ and running `sudo nixos-rebuild switch --flake .#nixos`.** Never
edit files under ~/.pi/, ~/.config/, ~/.local/, or other runtime paths directly —
those are managed by Nix/home-manager and will be overwritten on the next rebuild.

### Agent Extensions

PI agent extensions live in `home/features/pi-agent/`:
- `default.nix` — home-manager module: manages ~/.pi/agent/extensions/ and settings.json
- `hermes-ssh.ts` — SSH bridge to the Raspberry Pi (Hermes). Activate with `pi --hermes`

To add a new extension: drop the `.ts` file in `home/features/pi-agent/` and add a
`home.file` entry in `default.nix`. Then rebuild.
### Model Topology

This machine has a four-tier model setup with thinking levels configured in `modelRoles` (`~/.omp/agent/config.yml`):

|Role|Model|Thinking|Cost/M out|When|
|---|---|---|---|---|
|`default`|DeepSeek V4 Pro (via Command Code)|default|~$0.20|Daily driver — capable via aggregated API|
|`slow`|Claude Sonnet 4.6|`:high`|$15.00|Occasional heavy lifting — reasoning ceiling far above Flash|
|`smol` / `task`|Qwen2.5-Coder-3B|`:minimal`|$0.00|Subagents, lightweight tasks, title gen, memory extraction|
|(manual)|Qwen2.5:14b-64k|default|$0.00|Free fallback when offline or out of credits|

Thinking levels trade latency and token cost for reasoning depth: `:minimal` is
fast and direct (good for subagent boilerplate), `:default` is balanced,
`:high` spends more tokens on chain-of-thought for hard problems.

**To invoke the slow model:** `pi --slow <prompt>` or `/role slow` inside a session.

### Usage Optimizer Skill

The skill at `~/.omp/agent/skills/usage-optimizer.skill.md` instructs agents to
periodically check OpenRouter spend and rebalance the model topology if the
actual usage pattern doesn't match expectations. The monthly budget is $5 on
OpenRouter; the optimizer keeps premium model spend in check by routing
lightweight work through the free local/tunneled models.

### Rebuild Checklist
1. `alejandra .` (format all .nix files)
2. `sudo nixos-rebuild switch --flake .#nixos --impure`
3. Fix any errors before making further changes

### Temporary workarounds — check these whenever you rebuild

Each entry is a deliberately disabled check or suppressed warning that must be
removed once upstream catches up. The Nix code carries the same note next to
the setting.

- **`stylix.enableReleaseChecks = false`** (`hosts/common/default.nix`, added
  2026-12-01). `nixos-unstable` reports `system.nixos.release = 27.05` (and
  home-manager 27.05) while stylix's `stylix/release.nix` still declares
  `release = "26.11"`; the option is `readOnly`, so it cannot be aligned
  locally without pinning the system to 26.11. Stylix bumps that value only
  after each NixOS release (25.11 on 2025-05-20, 26.11 on 2026-06-02).
  - **Check now**: `curl -s https://raw.githubusercontent.com/danth/stylix/master/stylix/release.nix | grep default`
  - **Or just rebuild**: the block now defines `config.warnings` so evaluation
    itself prints "stylix now declares release …, matching NixOS" the moment
    the values agree. If that line appears, delete the option + its comment,
    rebuild, and remove this bullet.

## Homelab Infrastructure Context

This NixOS machine is part of a broader homelab. Key nodes (all on the same LAN `192.168.1.0/23`):

| Machine | LAN IP | Tailnet IP | Purpose |
|---|---|---|---|
| **NixOS** (this workstation) | 192.168.1.66 | 100.65.223.26 | Development workstation, Pi coding agent host |
| **Proxmox VE** (pve.internal) | 192.168.1.200 | 100.89.21.38 | Hypervisor hosting LXC containers |
| **CT 101** (`immich`) | 192.168.1.103 | — | Immich photo management |
| **CT 102** (`huly`) | 192.168.1.250 | — | Huly workspace (Docker Compose, 14 containers) |
| **CT 103** (`open-webui`) | 192.168.1.107 | — | Open WebUI (Ollama frontend) |
| **CT 104** (`gateway`) | 192.168.1.106 | 100.73.99.43 | Caddy reverse proxy + Tailscale, serves `media`/`tasks`/`chat`.fruitfruit.studio |
| **Raspberry Pi** | 192.168.1.67 (also .66) | 100.102.201.53 | Hermes agent, Caddy for Pi-local services (kanban, now, cms, work) |
| **Mac (bomjardim)** | — | 100.117.4.49 | Ollama server (Qwen3.6:35b) |
| **VPS (hostinger)** | 82.29.178.198 | 100.127.153.41 | PeerTube + Docker services via Traefik |

**Reverse proxy architecture** (2026-07-01 onwards):
- **Gateway CT 104** (Caddy + Tailscale, `100.73.99.43`) handles `media.*`, `tasks.*`, `chat.*.fruitfruit.studio` on the Proxmox side
- **Pi Caddy** handles `now.*` (:3120), `kanban.*` (:9119) and `work.kerbyandnaomi.com` (:3001) — the only three site blocks in `/etc/caddy/Caddyfile` as of 2026-10-22. `cms.*`, `qa.work.kerbyandnaomi.com` and `export.media.*` were stale names pointing at the Pi with no site block and were removed (block + Route53 record) on 2026-10-22.
- Route53 DNS-01 TLS for all domains via the `acme-dns-route53` IAM policy, creds at both `/etc/caddy/route53.env` (Pi) and `CT 104:/etc/caddy/route53.env`
- All `*.fruitfruit.studio` A records point to the relevant Tailscale IP (tailnet-only access)

**Pi no longer reverse-proxies for Proxmox services** — if the Pi goes down, `media`, `tasks`, and `chat` remain reachable.
