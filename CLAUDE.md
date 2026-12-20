# CLAUDE.md

Project context for building a self-hosted, browser-based development environment
modelled on GitHub Codespaces.

---

## 1. Goal

A headless NixOS VM running under VirtualBox on a Windows host, exposing
per-project dev containers with `code-server` editors reachable from Firefox on
`https://localhost:<port>`, behind a client certificate.

The VM is reproducible from this git repo. The dev containers are disposable and
follow the standard Dev Container specification, so `devcontainer.json` files
remain portable to real Codespaces.

**Success criterion:** the VM can be deleted and rebuilt from the official NixOS
ISO plus this repo, with no manual configuration beyond the bootstrap sequence in
§7, and no loss of work.

---

## 2. Host environment — read before proposing anything

| Fact | Consequence |
|---|---|
| Host OS is Windows | No Nix, no `nixos-rebuild` from the host |
| Hyper-V, VBS, Memory Integrity, WSL2, Windows Sandbox all **deliberately disabled** | Do not suggest WSL2 or Docker Desktop. Both are unavailable by design |
| `bcdedit /set hypervisorlaunchtype off` is set | VirtualBox gets real VT-x. Preserve this |
| Type-2 hypervisor chosen so gaming performance is unaffected | Do not propose Hyper-V, or anything requiring it |
| Browser is Firefox / Gecko | User dislikes Electron. Never propose VS Code Desktop, Cursor, or any Electron editor as the primary interface |

Because there is no Nix on Windows, **images cannot be built locally.** This is
the single most important constraint driving §3.

---

## 3. Locked architectural decisions

These are settled. Do not re-open them unless the user explicitly asks.

### Distro: NixOS (stable 26.05 "Yarara")
Chosen over Ubuntu because the whole machine is declared in this repo rather than
converged toward by a script. Toolchains live in containers, so NixOS's FHS
incompatibility is a non-issue here.

### Provisioning: official minimal ISO + `disko` + `nixos-install --flake`
**Not** a custom ISO. **Not** a custom OVA. Both require a Linux+Nix builder,
which the host cannot provide. The official ISO never goes stale; a custom image
would need rebuilding on every config change.

### Containers: `@devcontainers/cli` + Docker
**Not** Coder self-hosted. Coder's own recommended path is the same CLI; its
added value (RBAC, quotas, audit, shared templates, Terraform provisioning) is
multi-user and worthless for a single developer, while costing a `coderd` +
Postgres footprint in a VM being kept lean.

Containers need no nested virtualisation — Docker on Linux is namespaces and
cgroups. Ubuntu/Debian/Alpine containers run natively on the NixOS kernel.

### Editor: `code-server` inside each dev container
Installed via a devcontainer feature or `postCreateCommand`. Consequence: language
servers and debuggers run on normal FHS userland, so **`nix-ld` is not needed**.

An optional hub `code-server` on port 8000 runs on the VM itself for repo
management and editing this flake.

### Networking: NAT + port forwards bound to `127.0.0.1`
**Never propose a host-only adapter.** `http://localhost` is a browser secure
context; `http://192.168.56.x` is not, which breaks the Clipboard API, service
workers, and several code-server features.

| Host | Guest | Purpose |
|---|---|---|
| `127.0.0.1:2222` | 22 | SSH / rebuilds |
| `127.0.0.1:8000` | 8000 | Hub code-server |
| `127.0.0.1:8001-8020` | 8001-8020 | Per-container editors |

Distinct ports, not subdomain routing — `*.localhost` resolution is inconsistent
across platforms and not worth debugging. *Amended 2026-11-16*: editors keep
distinct ports, but **forwarded ports inside a codespace** get subdomains,
`https://<port>.app.localhost:<editor port>/`, as Codespaces gives them
`<name>-<port>.app.github.dev`. The inconsistency is in OS resolvers; Firefox,
the browser §2 fixes, resolves `*.localhost` to loopback itself. Tools outside
Firefox keep `/proxy/<port>/`.

### Storage: two virtual disks
| Disk | Mount | Contents | On rebuild |
|---|---|---|---|
| `system.vdi` (~40 GB) | `/` | Nix store, OS | Delete freely |
| `persist.vdi` (~80 GB) | `/persist` | repos, Docker data, SSH keys, secrets | **Keep** |

Everything precious lives in exactly two places: `/persist`, and GitHub.

### Rebuild loop: driven from inside the VM
```powershell
ssh -p 2222 dev@localhost 'sudo nixos-rebuild switch --flake /persist/dev-vm#dev'
```
**Do not propose `--target-host`.** It requires Nix on the host machine.

---

## 4. Non-goals

- No X11, Wayland, or desktop environment in the VM. CLI only.
- Do not script VM creation or NAT rules. **The user does this in the VirtualBox
  GUI by choice.** Document the required settings; do not generate `VBoxManage`
  scripts unless asked.
- Do not Nix-ify the container-layer dotfiles (see §6).
- Do not add Coder, Kubernetes, envbuilder, or Podman.

---

## 5. Repository layout

As built. Differences from the original sketch are noted.

```
flake.nix                      # nixpkgs 26.05 + disko + home-manager
flake.lock
hosts/dev/
├── configuration.nix          # top-level machine config
├── disko.nix                  # system.vdi  — SATA port 0
└── disko-persist.nix          # persist.vdi — SATA port 1, SEPARATE on purpose
paths.nix                      # where identity/key material live — paths, no values
modules/
├── persist.nix                # /persist wiring, host key persistence
├── tools.nix                  # the `rebuild`, `ssh-auth` and `github-app-login` commands
├── docker.nix                 # Docker + devcontainer CLI
├── code-server.nix            # hub editor, on a unix socket
├── codespace.nix              # launcher package + retention timer
├── editor-proxy.nix           # nginx + client certificates in front of every editor
├── vm-control.nix             # read-only control socket for the flake's codespace
├── codespace-auth.nix         # credential services for codespaces: signing, scoped GitHub tokens
└── home.nix                   # home-manager wiring + git identity units
home/dev.nix                   # home-manager: VM-layer dotfiles
templates/devcontainer.json    # default config for `codespace up --config template`
scripts/
├── codespace                  # launcher: up / new / rebuild / down / rm / list / logs
├── rebuild                    # rebuild [--pull] [--force]
├── ssh-auth                   # unlock the git key into the agent
├── editor-tls                 # makes the editor CA and certificates, once
├── vm-control                 # VM side of the control socket, one verb per request
├── vm                         # container side: plain sh + curl
├── git-sign-service           # VM side of commit signing (Python), one signature per request
├── git-sign-codespace         # container side: git's gpg.ssh.program, plain sh + curl
├── github-app-login           # authorise the GitHub App once, by device flow
├── github-token-service       # token broker: a token scoped to the caller's repository
├── git-credential-codespace   # container side: git's credential helper for https://github.com
├── gh-codespace               # container side: gh with a fresh scoped token per run
└── codespace-kiosk.ps1        # Windows-side Firefox kiosk launcher
docs/BOOTSTRAP.md              # the §7 sequence, for humans
docs/GITHUB-APP.md             # scoped GitHub credentials: phases 1–5 built and verified
docs/EDITOR-MTLS.md            # editor access by client certificate: design and tests
.github/workflows/build-ova.yml  # PHASE 4 ONLY — stubbed
```

Two files the sketch did not have, both earning their place:

- **`disko-persist.nix`** is separate so the persist disk can be left out of a
  reinstall. See §7.
- **`modules/codespace.nix`** separates the launcher layer from the container
  runtime in `docker.nix`.

---

## 6. Dotfiles — two separate layers, deliberately

**VM layer:** home-manager, declared in `home/dev.nix`. Shell, tmux, git config
for the VM itself.

**Neither layer holds your name or email.** Those live in a gitconfig fragment
at `/persist/git/identity`, which the VM's git config `include`s and the
launcher mounts into every container. One file, both layers, nothing personal
committed to a public repo, and no way for the two to disagree about who
authored a commit. `paths.nix` records the location and no values.

**Container layer:** *none, on this VM* (amended 2026-12-15). The dotfiles repo,
`AnimMouse/dotfiles-codespaces`, is now GitHub Codespaces only — its
`install.sh` exits outside a Codespace — and is no longer set as
`DOTFILES_REPOSITORY` here. Its signing setup could write `commit.gpgsign =
false` at the user level, beating the system's `true`. Everything below that
the dotfiles used to duplicate, `init.defaultBranch main` included, comes from
the launcher. `DOTFILES_REPOSITORY` remains for a user's own preferences; the
mechanism, for reference:

```bash
devcontainer up \
  --workspace-folder "$REPO" \
  --dotfiles-repository https://github.com/USER/dotfiles \
  --dotfiles-install-command install.sh
```

Target Debian/Ubuntu userland, **not** Nix. That portability is the entire point:
the same repo works here, in real Codespaces, and in any random container.

`install.sh` runs on every container create — keep it fast and idempotent.

**The container layer must stay optional here.** Anything needed for git to work
correctly — identity, signing, allowed_signers, the https→ssh rewrite — is
written by the launcher into the container's *system* git config, because the
launcher already knows which credential mode it chose and should not make
something downstream re-derive it and risk disagreeing. A codespace started
with no `DOTFILES_REPOSITORY` must commit as you, sign, and start new repos on
`main`.

Do not commit dot-prefixed files at the repo root alongside an install script;
some tooling auto-copies them without overwriting defaults, producing confusing
shell breakage. Store them undotted and symlink from `install.sh`.

---

## 7. Bootstrap sequence

Steps 1–2 are manual GUI work by the user. The repo must support 3 onward.

1. Create VM in VirtualBox GUI: 2 disks, NAT + port forwards from §3, attach ISO
2. Boot with a GUI window (headless gives no console to type at)
3. On the VM console:
   ```bash
   passwd                      # mandatory — sshd rejects empty passwords
   sudo systemctl start sshd   # enabled in config but NOT started at boot
   ```
4. From Windows Terminal: `ssh -p 2222 nixos@localhost`
5. Install. **Two entry points, because `disko --mode destroy,format,mount` is
   unconditional and a single target covering both disks would erase `/persist`
   on every reinstall — contradicting §3.**
   ```bash
   # first install only — erases BOTH disks
   sudo nix --experimental-features "nix-command flakes" run \
     github:nix-community/disko -- --mode destroy,format,mount \
     --flake github:USER/dev-vm#first-install

   # reinstall onto a fresh system.vdi — erases the system disk only
   #   ...#dev, then: sudo mount /dev/disk/by-label/persist /mnt/persist

   sudo nixos-install --flake github:USER/dev-vm#dev
   ```
   Prompts for a root password at the end. Do not skip it.

   Do not skip the disko step. Without it `/mnt` is a directory on the ISO
   overlay, `nixos-install` runs to completion anyway, and dies at the very end
   with `Failed to get blkid info (returned 512) for  on  ` — the blank fields
   being the only clue.
6. **Eject the ISO**, then reboot
7. `ssh-keygen -R "[localhost]:2222"` on the host, then SSH back in
8. `codespace up github.com/USER/project`
9. Open the printed URL in Firefox
10. Work, commit, push
11. `codespace down`

Expect 20–40 minutes for step 5, almost entirely downloads.

---

## 8. Known gotchas — encode these as fixes, not documentation

| Gotcha | Required handling |
|---|---|
| **Lockout.** A user with `isNormalUser` but no `hashedPassword`/`hashedPasswordFile`/`authorizedKeys` produces an unloggable machine after reboot | Config must declare auth. Add an assertion if practical |
| **known_hosts collision.** ISO and installed system share `localhost:2222` with different keys | Persist host keys to `/persist/ssh/`. Then it happens once, ever |
| **Git credentials.** Codespaces injects a token; nothing does that locally, so `git push` fails inside containers | No key in any form. git's credential helper and a `gh` shim ask the VM's broker per operation for a GitHub App token scoped to the codespace's repository; `GITHUB_TOKEN` is set as in Codespaces, `GH_TOKEN` left for the user to override with. An owner without the app: a PAT as `GH_TOKEN` in `/persist/codespace/secrets/<name>`, which both prefer — the Codespaces way. Never as `GITHUB_TOKEN`, which the launcher overwrites and git never reads; `up` warns. gitlab.com: the same helper answers with `GITLAB_TOKEN` from those secrets — no broker, the user's own PAT. (`GITHUB_AUTH=legacy`, forwarding the agent or mounting the key, was removed; `up` refuses a config that still asks for it) |
| **Secrets in a public repo.** Password hashes must not be committed | Nothing secret is committed or needed in the config: the editor CA, nginx's certificate and the browser's client certificate are generated on first boot into `/persist/tls` (root only) by `editor-tls.service`; the `.p12` passphrase is logged to the journal once. The editors themselves have no password |
| **No `devcontainer down`.** The CLI has `up`, `exec`, `build` — no down/stop | The `codespace` wrapper implements `down` via `docker stop` |
| **Docker image sprawl** | `virtualisation.docker.autoPrune.enable = true`, and Docker's `data-root` set to `/persist/docker` (a bind mount would need its source to exist before systemd mounts it) |
| **Firefox keybinds.** `Ctrl+Shift+P` opens a Private Window, not the command palette. `Ctrl+W` closes the tab and the editor with it. Firefox has no desktop PWA support | Document `F1` for the palette. Ship a kiosk launcher: `firefox --kiosk -P codespace https://localhost:PORT` |
| **Marketplace.** code-server uses Open VSX, not Microsoft's. No Pylance, no official C/C++ extension | Pick Open VSX equivalents in `devcontainer.json` `customizations` |
| **Turtle icon** in the VirtualBox status bar means Hyper-V leaked back and VirtualBox fell back to the Windows Hypervisor Platform API | Flag loudly to the user; performance drops 2–5× |

### Found while building 1–3 — all encoded as fixes

| Gotcha | Handling |
|---|---|
| **`/dev/sdX` is not stable.** Letters follow probe order, not SATA port, and differ between the ISO and the installed system | Address disks by `by-path`. Never by letter, never by `by-id` |
| **`disko --mode destroy,format,mount` is unconditional** — one target covering both disks erases `/persist` on every reinstall | Two `diskoConfigurations`: `#dev` (system only) and `#first-install` (both) |
| **Skipping disko still "works".** `nixos-install` runs to completion on an unmounted `/mnt` and dies on the bootloader with blank fields in the error | Pre-flight `findmnt /mnt` in BOOTSTRAP; troubleshooting entry for the exact message |
| **`devcontainer up` has no `--publish`** and `appPort` only exists in the project's own config | The editor listens on a unix socket in `/run/editors/<port>/`, bind-mounted into the container at `/mnt/editor`; one static nginx config picks the directory by `$server_port`. No per-codespace proxy unit, so nothing to start, restart or rate-limit |
| **No third-party code-server feature resolves on ghcr** (`devcontainers-extra`, `-contrib`, `-community`, `itsmechlark` all return no manifest) | Install it after every `up` with the official script, `--method standalone`. Only `devcontainers/*` features are dependable |
| **`code-server` with no path argument** opens no folder: empty tree, terminals in `$HOME` | Pass `remoteWorkspaceFolder` from `devcontainer up`'s stdout JSON |
| **The CLI refuses to guess a `devcontainer.json`** and most repos have none | Generate one into `/persist/codespace/<name>/` and pass `--override-config` — from `templates/devcontainer.json` by default, or `--config plain`/a path. `--override-config` also replaces a repo's own config, which is what makes `--config` work for any repo. Never write into the checkout |
| **`--override-config` still puts the feature lockfile in the checkout.** The CLI resolves `devcontainer-lock.json` beside the config the repo *would* have, `.devcontainer/`, and (0.87.0) writes one by default whenever features are listed — so a generated config with a feature dies on `ENOENT` before any container exists, or writes into the checkout if the directory happens to exist | `--no-lockfile` alongside `--override-config`, and only there. A repo's own config keeps its lockfile |
| **Features look slow, but only once.** The first build of the template took about a minute — `node` alone 23 s, `claude-code` 13 s, exporting the image 18 s — which reads as an argument for installing in `postCreateCommand` instead. Measured, it is not: BuildKit caches feature steps across codespaces, not just within one, so a *different* codespace on the same template built in 0.2 s, and created in 33 s against 30 s for `plain`. A `postCreateCommand` install is never cached and is paid on every create and rebuild | Keep tools that every codespace needs as features. The weekly prune keeps tagged images and only drops build cache older than 7 days, so the worst case is one more one-minute build |
| **`--mount` rejects `readonly`** — it is validated as `type/source/target/external` only | Mount single non-secret files — the public key, identity, allowed_signers — never a directory holding a private key, and never `~/.ssh` or the host keys |
| **`--remote-env` and `--secrets-file` do not persist.** They apply to that invocation's user commands, not to the container environment — but `--secrets-file` *does* reach them, including the dotfiles `install.sh`, and takes a path so no value lands on a command line | Use both: `--secrets-file` for create time, and a `0600` `~/.codespace-secrets` sourced from `/etc/profile.d` for every shell after. The editor inherits it by being started from a login shell, so nothing needs `docker exec -e` |
| **The dotfiles clone runs inside the container, first**, before any credential this repo sets up exists — a private repo fails and `up` still reports success | Nothing in the container can authenticate it, so use `DOTFILES_REPOSITORY=/persist/dotfiles` (a local snapshot, below) or a public URL |
| **A dotfiles repo mounted into containers is a cross-container hole.** `install.sh` runs on every create and mounts cannot be read-only, so one shared, writable copy — the repo itself, or a clone in `/persist/refs` — lets one compromised codespace plant a script every later one runs. A symlink into refs does not help: it is resolved inside the container, where `/persist` does not exist | `DOTFILES_REPOSITORY` may be a git repo on the VM (`/persist/dotfiles`): at create the launcher clones its committed HEAD (`git clone --bare --depth 1 file://…`) into `/persist/codespace/<name>/dotfiles.git`, mounts that at `/mnt/dotfiles`, and the CLI clones from there. Each codespace can change only its own snapshot. No network, no credential |
| **nixpkgs bash has no `compgen`** — built without programmable completion, so it returns 127 and the branch silently reads false. shellcheck does not catch it | Glob into an array and test `[ -e "${arr[0]}" ]` |
| **`pgrep -f` inside `sh -c` matches itself**, because the pattern is in the shell's own command line. Bracketing the first character is *not* enough: a pattern like `code-server.*--bind-addr` still matches when some other part of the same command line supplies `code-server` (e.g. `/tmp/code-server.args`) and `.*` bridges to the bracketed pattern text | Do not infer "is it running" from a process listing at all. Ask the thing itself — an HTTP probe of the endpoint — which is also the property actually worth knowing |
| **`docker system prune` deletes stopped containers**, and `codespace down` stops rather than removes — so an idle codespace vanished, showing as `stopped` → `absent` in `codespace list`. `--filter until=168h` does *not* fix this: `until` matches container **creation** time, not last use, so a codespace used daily was reaped for merely being a month old | Exempt them from the prune entirely — `autoPrune.flags = [ "--filter" "until=168h" "--filter" "label!=codespace" ]`, matching the launcher's `--id-label`. Retention is a separate concern with a real clock: `codespace gc`, on a daily timer, drops containers idle past `RETENTION_DAYS` (default 30, as in real Codespaces). Last use is recorded by the launcher, never inferred — `.Created` is the wrong event and `.State.FinishedAt` is bumped by every VM shutdown |
| **Every container unpacked its own 676 MB code-server** — most of its container layer, and 4.5 s of each create — from a tarball cache mounted read-write into all of them. Containers have passwordless sudo and the installer reused a cached tarball unchecked, so one compromised codespace could plant an editor for every later one. The CLI's `--mount` cannot be read-only | The launcher unpacks each version once on the VM into `/persist/codespace/code-server/<v>/`, under a lock, by rename from a staging directory, and makes it and its parent **immutable** (`chattr +i`): changing that needs `CAP_LINUX_IMMUTABLE`, which Docker does not grant, so container root cannot modify, delete or plant files there. Mounted at `/mnt/code-server`; each container links one version at create. `gc` drops versions no codespace recorded using, keeping the newest. The bit is applied with `find ! -type l -exec chattr`, not `chattr -R`, which fails on every symlink and exits non-zero; a symlink inside an immutable directory cannot be replaced anyway. A privileged (docker-in-docker) container could lift the bit, but is root on the VM anyway |
| **A subshell on the left of `\|\|` runs with `set -e` off**, even in a `set -euo pipefail` script, and returns its last command's status — a failed `mv` in the code-server unpack went on to report success | Every step in such a subshell carries its own `\|\| exit 1`, and the result is checked afterwards — the binary is there, the bit is set — rather than trusted |
| **Anything in `install.sh` that waits for input hangs the container create forever.** The tooling runs it with a tty, so `ssh-keygen` on an encrypted key prompts — and with stderr discarded the prompt is invisible. It looks like `codespace up` stopping dead at "Executing command ./install.sh..." | Force every `ssh-keygen` non-interactive: `-P ""`, `SSH_ASKPASS_REQUIRE=never`, stdin closed. Never configure signing with a key that cannot be used without a prompt |
| **Reference checkouts.** In real Codespaces `/workspaces` persists, so cloning a repo beside the project for reference works; here it would vanish | `/persist/refs` is mounted at `/workspaces/refs` in every container — same shape, survives, shared. `CONTAINER_REFS=0` disables it |
| **Docker's named-volume namespace is flat and global to the daemon.** Two `devcontainer.json` files naming the same `source=` get the *same* volume, mounted into both containers at once, with no coordination and no warning. Copying a config into a second repo is all it takes | `${devcontainerId}` in the volume name for anything holding real state — it is unique per dev container on a host and stable across rebuilds, so persistence survives but collision cannot happen. A fixed name only where sharing is the intent, as with the Nix store, and then said so in a comment |
| **Only `/workspaces/<name>` is a mount.** A sudo-created sibling under `/workspaces`, or anything in `$HOME`, lives in the container layer and dies with it — while looking exactly like the real workspace | `/workspaces` stays root-owned so a plain clone there fails rather than silently landing in the container. `rebuild` and `rm` list non-mount entries under `/workspaces` before discarding the container |
| **`git config --global` cannot work on this VM** — home-manager owns `~/.config/git/config` as a symlink into the read-only store, so it fails with `could not lock config file`. git's own "please tell me who you are" advises exactly that command | Seed `/persist/git/identity` on first boot with comments only — no placeholder values, so an unedited VM has no identity rather than a fake one — and put the `git config -f` commands that do work in those comments |
| **A shared editor password is no boundary.** Every container's code-server ran with the hub's password in its environment, and every container could reach the hub on `172.17.0.1:8000` — a shell on the VM with sudo | nginx requires a client certificate from the VM's own CA (`modules/editor-proxy.nix`); every editor listens on a unix socket, so nginx is the only way in, and runs `--auth none` |
| **A client certificate rides on a hostile page's requests too.** With no password left, code-server's Origin check is the only guard, and it covers websockets only: its `/proxy/<port>/` route passed a cross-site POST straight to an app in the container. Tested. socat cannot see HTTP to stop it | nginx refuses any request whose `Sec-Fetch-Site` is not `same-origin`, `none` or absent. `same-site` too: ports do not separate sites, so another editor's page is same-site |
| **code-server takes its Origin-check host from `Forwarded`, then `X-Forwarded-Host`, then `Host`.** nginx's recommended proxy headers set `X-Forwarded-Host` without the port, refusing every websocket; passing a client's own value through would let it steer the check | No `recommendedProxySettings`. `Host $host:$server_port` (not `$http_host`, which the build-time gixy lint rejects), and both forwarding headers cleared |
| **Linux clears the setgid bit on any `chmod` by a user outside the directory's group.** The launcher's `mkdir` + `chmod 2750` under the setgid-nginx `/run/editors` silently dropped it, so the socket got the container user's group and nginx could not connect | `sudo install -d -o dev -g nginx -m 2750` — exact, and repairs an existing directory in place without replacing the inode a running container has mounted |
| **`/run` is a tmpfs, and docker will not start a container whose bind-mount source is missing.** After a VM reboot `/run/editors/<port>` is gone | The launcher recreates it on every `up`, before `devcontainer up` starts the container. The hub's is recreated by its unit's `ExecStartPre` too, since tmpfiles is not ordered before it on a switch |
| **`code-server` run from inside a code-server terminal does not start a server.** `VSCODE_IPC_HOOK_CLI` makes it hand its arguments to the running editor and exit, silently | Test with `env -u VSCODE_IPC_HOOK_CLI /usr/local/bin/code-server …`. The `code-server` on a terminal's PATH is the remote-CLI shim, not the server |
| **A passphrase-protected key cannot be used where nothing can prompt** — and ssh reports it as `Permission denied (publickey)`, identical to an unregistered key | A user ssh-agent (`services.ssh-agent` + `users.users.dev.linger`) at the stable `/run/user/1000/ssh-agent`. The VM's signing service uses it, so `ssh-auth` after a reboot is needed to sign. Neither the key nor the socket goes into a container. `up` checks the agent and the key with `ssh-keygen -y -P ""` and says to run `ssh-auth` rather than letting the commit fail opaquely |
| **sshd reads authorized_keys files as the user**, not as root (`temporarily_use_uid` in OpenSSH's `auth2-pubkey.c`). A key file in a root-only `0700` directory is unreadable to it, so key login fails with the same `Permission denied (publickey,…)` as a wrong key | `/persist/ssh` is `0711 root`: `dev` can traverse to `authorized_keys.dev` without listing the host keys beside it, which stay `0600 root`. StrictModes is satisfied — every path component is root-owned and not group- or world-writable |
| **The VM kernel has no legacy iptables tables** (6.18, `CONFIG_NETFILTER_XTABLES_LEGACY` unset), while the `docker-in-docker` feature switches to `iptables-legacy` on every Debian/Ubuntu except `resolute`. A container borrows the kernel, so the inner `dockerd` dies on its first chain, the init script gives up after five tries, and `up` still reports success | The launcher (`fix_dind_iptables`) points `iptables`/`ip6tables` at the `-nft` binaries (same syntax, nftables backend) and restarts `dockerd` through the feature's own `docker-init.sh`, after waiting out the entrypoint's retry loop by the container's start time. Success is `docker info` answering, never a process listing. Launcher, not `postCreateCommand`: real Codespaces still has the legacy tables |
| **The `docker-in-docker` entrypoint mounts a tmpfs over `/tmp`** whenever `/tmp` is not already a mountpoint, hiding anything bind-mounted beneath it — the agent socket at `/tmp/ssh-agent.sock` vanished while `docker inspect` still listed it, so the launcher configured agent mode against nothing | Plumbing goes in `/mnt`, which no image or feature claims; user-facing paths such as `/workspaces/refs` stay where Codespaces puts them. (The agent socket that hit this is gone with `GITHUB_AUTH=legacy`; the rule stands for every mount) |
| **A codespace can edit the request for its own permissions.** `customizations.codespaces.repositories` lives in a `devcontainer.json` the container can write — the checkout, or an override the launcher copied from it — so honouring it at the next `up` would let a compromised codespace widen its own token to every repository of the owner | A request is not a grant. `up` shows anything new or widened and asks; with no terminal it is left out and said so. Approvals live in `/persist/codespace/<name>/repositories.approved`, out of the container's reach, and are replaced by what was granted each time |
| **A scoped token carries one set of permissions for all its repositories.** Merging the requests into one token gives a repository asked for read-only the write another one asked for | One token per permission set. The credential helper sets `credential.useHttpPath` so git names the repository, and the broker returns the token covering it — a named entry before an `owner/*` one. The `gh` shim names it too, found as gh finds it (`-R`/`--repo`, `$GH_REPO`, a `gh api repos/<owner>/<name>` path, the current directory's `origin`), falling back to the default token when the codespace is not entitled to it. Before that, `gh` always got the codespace's own repository's token, and every approved repository answered "Resource not accessible by integration" while git reached it. `GITHUB_TOKEN` in the environment still carries the own repository's, for tools that read it |
| **tmpfiles `C+` is not re-run by `nixos-rebuild switch`.** The credential clients copied into `/run/codespace-auth` stayed at their boot-time versions after a rebuild — the phase 4 broker answered the phase 3 helper, which never named a repository, so every repository got the source repository's token | `codespace-auth-clients.service`, a oneshot whose `ExecStart` names the store paths, so a changed client changes the unit and the switch restarts it. Replaced by rename, never in place. Anything in `/run` that must track the config goes in a unit, not tmpfiles |
| **`devcontainer read-configuration` needs docker** — it looks for an existing container first, and exits 1 with nothing on stdout when `docker ps` fails | Fine on the VM. To test it elsewhere, `--docker-path` a stub that exits 0; a stub earlier on `PATH` is not used |
| **`docker exec` starts processes with umask `0000`**, while PID 1 has `0022`, and a stock image's `/etc/profile` sets none — so the editor, every terminal, git and agents in a codespace made files `0666` and directories `0777`, in the bind-mounted checkout too: the flake root rebuilds from was writable by any local account on the VM. `/etc/gitconfig`, written by the launcher's root `docker exec`, came out `0666` as well, and git keeps a config file's mode on every rewrite | `umask 022` first in `/etc/profile.d/codespace.sh`, in the editor's start command (recorded in `/tmp/code-server.args`, so an editor started under `0000` is replaced at the next `up`) and in the launcher's root `docker exec` blocks that write files; the system gitconfig is `chmod 0644`ed on every `up`. `vm leftovers` counts world-writable files left in `/persist/dev-vm`, `repos` and `refs` |
| **`git config --global user.email` is empty in a codespace, yet commits are authored correctly.** The identity is an `include.path` — in `/etc/gitconfig` from the launcher and in `~/.gitconfig` from the dotfiles — and git follows includes only when searching every scope: naming one file (`--global`, `--system`, `--file`) skips them unless `--includes` is added. An agent checking `--global` concluded there was no identity | Not a config fault; the include is what keeps one identity file for the VM and every container (§6). Look the identity up with `git config user.email` / `user.name`, no scope flag — what git itself uses when it commits — or with `--includes` if one scope is really meant |
| **`/proxy/<port>/` strips its prefix before the app sees the request, while the browser keeps it** — so any absolute path an app builds (`/assets/…`, a redirect to `/login`, Vite's HMR websocket) escapes to code-server. And a proxied app runs on the editor's origin, where its scripts can drive code-server | Each forwarded port on its own hostname: code-server's `--proxy-domain '{{port}}.app.localhost:<editor port>'` — with the port, because code-server matches the Host header including it — and `*.app.localhost` on nginx's certificate (`*.localhost` would not do: Firefox wants two labels after a wildcard; the CA's `localhost` name constraint covers subdomains, so nothing is re-imported). Clicking from the editor to an app is cross-site, so for app hostnames only nginx admits user-clicked GET/HEAD navigations (`Sec-Fetch-User: ?1`). The 26.05 module's `services.code-server.proxyDomain` is declared but never passed to code-server — the hub uses `extraArguments` |
| **One leaked token's revocation cut every codespace and the VM off GitHub.** An agent reported its codespace's scoped token to `POST /credentials/revoke`, GitHub's leaked-secret endpoint, which revoked the whole app authorisation the token came from: the account token, the refresh token and every codespace's token. The broker then kept serving its cached, dead tokens for up to 8 hours and could not refresh | Never send this app's tokens to `/credentials/revoke`. One token is revoked with `DELETE /applications/{client_id}/token`, as the broker does on `rm`/`rebuild`/`gc` — on the VM, `codespace rm`/`rebuild` the codespace. If it happens anyway: `github-app-login`, which now also clears the broker's cached tokens (`account.json` and one file per container in `/run/codespace-auth-state`; `entitlements/` stays) |
| **A credential helper that answers nothing lets git prompt — and in code-server that is a GitHub sign-in popup.** For a repository the codespace is not entitled to, the broker refuses and the helper said why and returned nothing; git took that as "ask someone else" and ran `GIT_ASKPASS`, which code-server points at the editor's askpass, so "The extension 'GitHub' wants to sign in" appeared and held the command until cancelled. Portable-Codespaces never hit it because its helper always hands over its one token and GitHub answers "not found" | For github.com, no token means `quit=1`: git stops at once, no further helpers, no prompt, with the broker's reason above its own error. A github.com credential comes only from the broker or `GH_TOKEN`, so a prompt never helps. gitlab.com without `GITLAB_TOKEN` still answers nothing, leaving git's prompt available |
| **A volume over `/nix` goes stale against the image.** Docker seeds a volume from the image only while it is empty, and a single-user Nix keeps its profile in `$HOME` (`~/.local/state/nix/profiles`), which comes from the image. The `nix` feature installs the newest Nix on every image rebuild, so the first rebuild that moved it (2.35 → 2.36, with the feature 1.4.0 → 1.4.1) left the profile pointing at store paths the old volume hid: `nix: not found` in `postCreateCommand` | The dev-vm codespace pins the feature's Nix (`"version"`) and its features in `devcontainer-lock.json`, so a rebuild installs the same store paths. `postCreateCommand` checks for `nix` first and names the reset: `codespace rm dev-vm`, `docker volume rm dev-vm-nix-store`, `codespace up dev-vm`. Upgrading Nix is that, after changing the pin |
| **A codespace name starting with a dot is invisible to the launcher.** Its state directory is walked with `"$STATE"/*/`, and globs skip dot-names — so it is missing from `list` and `gc`, port allocation can hand its port to another codespace, and `gc` does not count its code-server version as used. GitHub allows such repos (`.github`). The template's `/workspaces/.persist` volume would also collide with a checkout of that name | `reject_reserved` refuses any leading-dot name, alongside `refs`, checked against the resolved name so a URL ending in `/.github` is caught too. The same goes for every name the launcher owns in its state: `config`, `secrets`, `all` (the shared secrets, `secrets/all`) and `code-server` (the immutable editor store) — `RESERVED` in the launcher |

---

## 9. Build order

**Phase 1 — bootable machine. DONE, proven on hardware.** `flake.nix`,
`disko.nix`, `configuration.nix` with users/SSH/persist. Installs from the ISO,
reboots, accepts SSH, and `/persist` survived a full `system.vdi` delete and
reinstall with the marker file intact and no host-key change.

**Phase 2 — container plumbing. DONE, running on the VM.** Docker, devcontainer
CLI, the `codespace` launcher, port allocation, hub editor. A dev container comes
up and its editor is reachable in Firefox, for repos with and without a
`devcontainer.json`.

**Phase 3 — personalisation. DONE.** home-manager (`home/dev.nix`), GitHub auth
and commit signing over SSH, the portable container dotfiles repo, and the
Windows kiosk launcher.

**Phase 4 — optional, not started.** GitHub Actions building an OVA via
`nix build .#vbox` so recreates drop from ~30 minutes to ~2. Phase 1 is now
proven, so the precondition is met.

### Decisions taken during 1–3 that amend the sections above

- **Disks are addressed by SATA slot** (`/dev/disk/by-path/pci-0000:00:1f.2-ata-N`),
  never `/dev/sdX`. The kernel assigned letters in probe order, not port order,
  and differently on the ISO than on the installed system — which pointed both
  the partitioner and `grub-install` at the wrong disk. Not `by-id` either: that
  encodes the `.vdi`'s serial, which changes every time `system.vdi` is recreated.
- **BIOS/GRUB, not UEFI.** Chosen because VirtualBox's EFI loses its boot
  entry, which drops a headless VM at the EFI shell with no clean way out.
  *Revisited*: the lost entry alone has a known fix — install the loader to
  the removable fallback path (`\EFI\BOOT\BOOTX64.EFI`, `efiInstallAsRemovable`
  or `canTouchEfiVariables = false`), which firmware finds without one — so it
  is not what keeps BIOS. What does: UEFI offers this VM nothing it needs
  (systemd-boot is cosmetic, Secure Boot guards against nothing here, and
  disko already uses GPT under BIOS), while switching costs a reinstall
  onto a new layout and swaps a boot path proven through a full wipe for an
  untested one, whose failures land in the EFI shell rather than at GRUB's
  rescue prompt. Revisit for a TPM-unlocked encrypted `/persist`.
- **Two disko entry points** (§7).
- **Docker uses `data-root`, not a bind mount** of `/var/lib/docker`. A bind
  mount needs its source to exist before systemd mounts it; `dockerd` creates
  `data-root` itself.
- **Containers get files from `/persist/git`, not `/persist/ssh`,** and not
  read-only. The CLI validates `--mount` as `type/source/target/external` and
  rejects `readonly`; `/persist/ssh` holds root-owned host keys that containers
  cannot read and should not have. *Amended*: only the public key, identity and
  allowed_signers, one file each — never the directory, which holds the
  private key.
- **One SSH key does authentication and signing.** No PAT. `gh` is installed for
  the API only. *Amended after Phase 3, below*: the key never enters a container — it signs on the VM, and
  containers authenticate with GitHub App tokens scoped to their repository.
  *Amended again by phase 5*: the VM authenticates with the app too — git
  over https and `gh` on the account-wide token from the same broker — and
  uses the key only to sign. The key stays registered on GitHub as an
  authentication key while the Windows host's Git Bash logs in with it; once
  Windows has its own, this one becomes signing-only, and a leak of it can
  push nowhere.

### Work after Phase 3 — on the VM, from the dev-vm codespace

HANDOFF.md "Built since the move" maps each piece to its files. The decisions
that amend the sections above:

- **Editors are behind nginx with a client certificate**, not a password
  (docs/EDITOR-MTLS.md). Every editor, the hub included, listens on a unix
  socket; URLs are `https://`. The per-codespace socat proxy units are gone.
- **Credentials reach containers through `/mnt/github`**, one shared directory
  of sockets (signing, tokens). Services identify the caller by the kernel —
  `SO_PEERPIDFD`, then the process's cgroup names its container — never by
  anything in the request, so no per-codespace units are needed.
- **Scoped GitHub App tokens** (docs/GITHUB-APP.md): no agent and no key in containers.
  git uses a credential helper and gh a shim, both asking the VM's broker per
  operation; `GITHUB_TOKEN` is set as in Codespaces and `GH_TOKEN` is left free
  for a PAT override, which both honour. Organisations must install the app.
  Phase 4 added Codespaces parity: `customizations.codespaces.repositories`
  (same owner only, approved on the VM), read-only tokens where you cannot
  push, and revocation when a container goes. **The only mode** since
  `GITHUB_AUTH=legacy`, `GIT_SSH_MODE` and `GIT_SIGNING` were removed; an owner
  without the app gets a PAT as `GH_TOKEN` in that codespace's secrets.
- **Shared, read-only-by-immutability state** replaces anything a container
  could write and every other container would later run: code-server
  (`chattr +i`), dotfiles (a snapshot per codespace). The CLI cannot mount
  read-only, so this is the pattern.
- **`--config`** chooses a codespace's devcontainer.json; the template at
  `templates/devcontainer.json` is the default for repos without one.

---

## 10. Working agreements

- Prefer NixOS modules over `system.activationScripts` or hand-written units.
- Pin nixpkgs in `flake.lock`. Never use `nixos-unstable` without being asked.
- Verify option names against the installed nixpkgs (`nix repl`, or
  `search.nixos.org` for 26.05) rather than from memory. `services.code-server`
  options have shifted across releases.
- Every module gets a comment explaining *why*, not what.
- A new path on `/persist` goes in `cmd_leftovers`' in-use lists (`scripts/vm-control`);
  a removed one gets a named leftover entry there, with the command that clears it.
- If a decision in §3 looks wrong given something newly discovered, say so
  explicitly and explain the tradeoff. Don't silently substitute an alternative.
