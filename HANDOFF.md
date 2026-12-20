# HANDOFF — moving development onto the VM

This repo was built and verified from a **GitHub Codespace**, not from the VM it
describes. Everything through Phase 3 is done; Phase 4 is untouched. Since the
move, work continues from the dev-vm codespace on the VM itself — see "Built
since the move" below. This file is what you need to carry on.

Read `CLAUDE.md` for the design and the gotcha list — it is the authority and is
current. This file only covers what *changes* when the workbench moves.

---

## Where things stand

| | |
|---|---|
| HEAD at handoff | `bb6607f` — where things stood when work moved off the Codespace. `git log` for now; changes are committed straight to `main` and pushed |
| Phases 1–3 | Done. Installed, booted, and in daily use on the VM |
| Phase 4 (OVA in CI) | Not started. `.github/workflows/build-ova.yml` is a dispatch-only stub |
| nixpkgs | `nixos-26.05` pinned at `fa1373130d` (2026-10-31: kernel 6.18.60, Docker 29.9.2); disko `cedd626e11`; home-manager `24f2190587`. Applied and rebooted into |
| Sibling repo | `AnimMouse/dotfiles-codespaces` — **GitHub Codespaces only since 2026-12-15**, no longer this VM's `DOTFILES_REPOSITORY`; the launcher sets everything git needs, `init.defaultBranch` included |
| GitHub credentials | [docs/GITHUB-APP.md](docs/GITHUB-APP.md): phases 1–3 **built and verified** — commit signing on the VM, a GitHub App token broker, and `GITHUB_AUTH=app` (no SSH credential in containers). Phase 4 (parity, §4.7) **built and checked on the VM**, two edges open; `app` is now the only mode — legacy removed. Phase 5 (the VM itself on the app) **built and checked** — the VM only signs with the key; making it signing-only on GitHub waits on Windows having its own. Token permissions match a real codespace's, default and maximum (§4.6) |
| Editor access | By client certificate, through nginx — [docs/EDITOR-MTLS.md](docs/EDITOR-MTLS.md). In daily use; the remaining Firefox checks are its §5 |

**Nothing in this repo is personal.** Your name, email and keys live on
`/persist`, never in git. `paths.nix` records the locations and no values.

### Built since the move

Each item is a module or launcher change with its own commit and a CLAUDE.md §8
row where something was learnt the hard way.

| What | Where | In short |
|---|---|---|
| VM control socket | `modules/vm-control.nix`, `scripts/vm{,-control}` | `vm status`, `vm build`, journals, `vm leftovers` — read-only, for the flake's codespace |
| Editor access by client certificate | `modules/editor-proxy.nix`, `scripts/editor-tls` | nginx + mTLS + Fetch Metadata; editors on unix sockets with no password |
| `--config repo\|template\|plain\|<path>` | launcher, `templates/devcontainer.json` | which devcontainer.json; the template carries gh, Node, Claude Code on a volume |
| Shared code-server | launcher | unpacked once per version, immutable, mounted at `/mnt/code-server` |
| Dotfiles from the VM | launcher | `DOTFILES_REPOSITORY=/persist/dotfiles`, snapshotted per codespace |
| Faster creates | launcher | no `apt-get update` for `APT_MIRROR`; a plain create went from ~21 s to ~7 s |
| Commit signing on the VM | `modules/codespace-auth.nix`, `scripts/git-sign-*` | `GIT_SIGNING=vm`; the key never enters a container |
| GitHub App token broker | `scripts/github-app-login`, `scripts/github-token-service` | tokens scoped to the caller's repository, caller known by its container |
| `GITHUB_AUTH=app` | launcher, `scripts/git-credential-codespace`, `scripts/gh-codespace` | https with scoped tokens; `GITHUB_TOKEN` set, `GH_TOKEN` left for a PAT |
| Legacy removed (2026-11-15) | launcher, `modules/home.nix`, docs | `GITHUB_AUTH=legacy`, `GIT_SSH_MODE`, `GIT_SIGNING`, `github-known-hosts` and pre-migration container handling gone; a config still saying `legacy` is refused. An owner without the app gets `GH_TOKEN=<a PAT>` in `/persist/codespace/secrets/<name>`, as in real Codespaces; `up` warns about `GITHUB_TOKEN` in a secrets file, which git never reads (docs/GITHUB-APP.md §8) |
| `vm leftovers` | `scripts/vm-control` | checks rather than assumes: files removed features left on `/persist`, launcher settings no longer read, containers whose mounts predate a change, the old password's journal, world-writable files in the checkouts — then anything on `/persist` the repo does not use. Names only; prints each fix, deletes nothing. New `/persist` paths go in its in-use lists (CLAUDE.md §10) |
| Secrets in one directory | launcher, `modules/vm-control.nix` | `/persist/codespace/secrets/all` for every codespace, `secrets/<name>` per codespace, `0700`, denied to vm-control as one path. Per-codespace files used to sit in each state directory, readable through the socket. Secrets at an old path stop `up` with the `mv` to run. `config`, `secrets`, `all`, `code-server` reserved as codespace names |
| umask 022 in codespaces | launcher | `docker exec` gave every process umask `0000`, so files were `0666` and directories `0777` — the flake checkout included, and `/etc/gitconfig`. Set in `/etc/profile.d/codespace.sh`, the editor's start and the launcher's root writes; the system gitconfig `chmod 0644` on every `up` (CLAUDE.md §8) |
| `/persist/secrets` dropped | `modules/persist.nix` | a spare root-only directory from phase 1 that nothing used |
| IPv6 in containers | `modules/docker.nix` | a ULA /64 on Docker's default bridge, NATed to the VM's IPv6 (VirtualBox 7.1.6+ NAT gives the VM IPv6 by default). Compose networks stay IPv4-only unless their file enables IPv6 |
| `gh` on approved repositories | `scripts/gh-codespace` | the shim names the repository to the broker, found as gh finds it, so `gh` reaches every repository approved through `customizations.codespaces.repositories`, not only the codespace's own. Before, those answered "Resource not accessible by integration" while git worked |
| Recovery from a revoked authorisation | `scripts/github-app-login`, `paths.nix` | `github-app-login` also drops the broker's cached tokens, so after one leaked token took the whole app authorisation down (CLAUDE.md §8), re-authorising is the only step |
| `rm --repo` takes the volumes too, after asking | launcher | as Portable-Codespaces: one flag for everything a rebuild cannot bring back — checkout and volumes — listed with a `[y/N]` before anything is touched (no terminal: nothing deleted). `--volume` is gone. A plain `rm` keeps both and records the volumes in `/persist/codespace/.removed-volumes/`, so `--repo` works later too |
| Fail fast on a repository not entitled | `scripts/git-credential-codespace` | the helper answers `quit=1` when it has no github.com token, so git stops with the broker's reason instead of falling through to code-server's askpass and a "wants to sign in using GitHub" popup |
| GitLab over https | `scripts/git-credential-codespace`, launcher | the codespace's credential helper also answers for `https://gitlab.com`, with `GITLAB_TOKEN` from its secrets; nothing without it. gitlab.com only — no self-hosted host yet |
| Forwarded ports on their own hostnames | launcher, `modules/{code-server,editor-proxy}.nix`, `scripts/editor-tls` | `https://<port>.app.localhost:<editor port>/` via code-server's `--proxy-domain`, as Codespaces' `<name>-<port>.app.github.dev`: apps get their own root and their own origin. `*.app.localhost` on nginx's certificate, reissued automatically; app hostnames admit user-clicked navigations. CLAUDE.md §3 amended |
| The VM on the app | `home/dev.nix`, `scripts/github-token-service` | the VM's git over https and `gh` on the account-wide token from the broker; the key only signs |
| Codespaces parity for tokens | launcher, `scripts/github-token-service`, `scripts/git-credential-codespace` | other repositories from `customizations.codespaces.repositories`, approved at `up`; one token per permission set; read-only where you cannot push; revoked on `rm`/`rebuild`/`gc`; `app` the default |
| Codespaces' own permissions | launcher (`SOURCE_PERMISSIONS`, `APP_PERMISSIONS`) | defaults and ceiling probed from a real codespace's token: workflows write by default, read on CI, deployments, discussions, pages; packages read by request. The app was raised first (docs/GITHUB-APP.md §4.1) |
| Credential clients by unit | `modules/codespace-auth.nix` | `codespace-auth-clients.service` replaces tmpfiles `C+`, which a switch never re-ran (CLAUDE.md §8) |
| 20 codespaces | launcher, `modules/editor-proxy.nix`, `hosts/dev/configuration.nix` | ports 8001–8020; the VirtualBox forwards for 8011–8020 are added by hand |
| `/workspaces/.persist` | `templates/devcontainer.json` | a per-codespace volume outside the checkout that a rebuild keeps; the same path survives in real Codespaces |
| Smaller fixes | launcher, `modules/persist.nix` | `rm --repo` refuses before removing anything; key login via `/persist/ssh` (0711); pre-nginx containers refused with the rebuild to run; leading-dot codespace names refused; no jq error for a codespace with no repo |

### Next

- **Delete `/persist/git/known_hosts`** once nothing mounts it. 13 codespaces
  still do, harmlessly — GitHub's public host keys, read by nothing — and
  docker would not start them with the file gone. Each mount goes at that
  codespace's next `codespace rebuild`; `vm leftovers` says "not yet" until
  then, and the plain `rm` after.
- **Phase 4 of the GitHub App plan — two edges left**: whether a revoked
  scoped token is really dead (the broker now logs 204 apart from 404), and
  read-only planning against an organisation repository you can only read.
  docs/GITHUB-APP.md §4.7.
- **Deferred: `codespace revoke <name>`** — revoke one codespace's tokens at
  GitHub and drop them from the broker's cache, without a rebuild. The broker
  already takes `POST /revoke?container=` from the VM (what `codespace rm`
  uses), so it is a few lines in the launcher, no new socket. Wanted because a
  leaked scoped token sent to GitHub's `/credentials/revoke` instead took the
  whole authorisation down (CLAUDE.md §8, docs/GITHUB-APP.md §5).
- **The key's last authentication role** (GitHub App phase 5): Git Bash on the
  Windows host logs in with the same key, so it is still an authentication key
  on GitHub. Give Windows its own key, then delete this one from GitHub's
  Authentication keys and check `ssh -T git@github.com` is denied from the VM.
- **The kiosk launcher** has never launched Firefox. Its profile check runs
  `firefox -P`, which may open Firefox's profile manager instead.
- **NixOS 26.11.** 26.05 stops getting fixes around the end of December.
  Once 26.11 has had a week or two: change both release names in `flake.nix`,
  `nix flake update`, fix what evaluation reports, `vm build`, rebuild, reboot.
  Leave both `stateVersion`s at `"26.05"`. Update CLAUDE.md §3 after, and
  un-pause Dependabot (drop `open-pull-requests-limit: 0`). The Docker
  restart stops every running codespace.
- **Lock updates within 26.05**, by hand for now, roughly monthly: `nix flake
  update`, build, `vm build` for the diff, `rebuild`, and reboot when the
  kernel moved. Dependabot (`.github/dependabot.yaml`) is configured but
  **paused** (`open-pull-requests-limit: 0`): it treats `nixos-26.05` as a
  version and its first PR (#1, closed) moved nixpkgs to 26.11 alone, and the
  nix ecosystem rejects an `ignore` on branch names. Remove the limit as part
  of the 26.11 upgrade below; close any later PR that touches `flake.nix`.
- **Phase 4 of the build order**: the OVA in CI, untouched.
- **No CI gate, by choice.** Considered and postponed: the build already runs
  shellcheck, flake8 and gixy, and what has actually broken is VM runtime
  behaviour that only `vm build` and a real `rebuild` catch, with generations
  to roll back. If it comes back, the cheap win is unit tests for the
  launcher's jq and the broker's planning as flake `checks`.
- **Idea, unbuilt: signing for real Codespaces and Sprites** from a Cloudflare
  Worker holding a separate signing-only key. Real Codespaces does not need it
  (its GPG verification signs already); for Sprites it would need a bearer
  secret per environment, bound to a GitHub token check.

---

## What the move actually changes

The Codespace could build and evaluate everything, but it could not *run* the
system. That asymmetry shaped how things were tested, and it disappears now.

### Things that were never tested, and now can be

These were built from documentation and inspection only:

- **Every systemd unit.** The Codespace had no systemd at all (PID 1 was
  `docker-init`). `code-server`, `code-server-password`, `codespace-proxy@`,
  `git-allowed-signers`, `git-identity-template`, `github-known-hosts` were all
  verified by reading the generated unit files, never by running them. All of
  them have now run clean on the VM — see below — but only on the happy path.
- **The Windows side:** `scripts/codespace-kiosk.ps1` parses under pwsh and its
  URL resolution is tested, but it has never launched Firefox.

If you touch any of these, you can now test them properly rather than by proxy.

### Verified on the VM

- **The hub editor** on port 8000, and `services.code-server` with it.
- **`ssh-auth` against the real user ssh-agent** (`services.ssh-agent` +
  lingering): the key loads, and containers see it through the forwarded socket.
- **`codespace rebuild dev-vm`**, observed from inside the result:
  - `${devcontainerId}` expands — `~/.claude` is the volume `claude-0rd4jj…`.
  - `~/.claude` is writable by `vscode`, and survives a second rebuild — the
    same volume, credentials intact.
  - `nil` installs.
  - `devcontainer-lock.json` was not rewritten; the hand-resolved digests stand.
  - Claude Code's npm prefix is `vscode`-owned, so self-update can write.
  - The image is Ubuntu 26.04; the editor comes up and `git commit` signs (`G`).
  - The agent socket is at `/mnt/git-ssh/agent.sock` and `ssh-add -l` lists
    the key — without docker-in-docker, which is the case the move was for.
- **The VM control socket**, from inside the dev-vm codespace: `/mnt/vm` holds
  a root-owned client and a 0600 socket; `vm status` names the running system
  and reads failed units; `vm journal code-server` answers and
  `code-server-password` is refused; `vm build` built in ~10s warm and reported
  no changes. The sandboxing broke nothing.
- **`codespace ls --size` against the real daemon**, through `vm codespaces`:
  IMAGE shows real per-container figures, so the daemon does compute
  `SharedSize`.
- **The tarball cache is reused.** Two rebuilds after the first download, the
  cached `code-server-4.143.1` tarball still carries its original mtime while
  the container's install is minutes old — the installer untarred it rather
  than fetching again.
- **`~/.claude.json` survives a rebuild** via `CLAUDE_CONFIG_DIR`: after
  `codespace rebuild dev-vm`, Claude Code started without the "configuration
  file not found" message, and the file is in `~/.claude`, not `$HOME`.
- **The systemd units, on the happy path** (`vm unit …`): `git-allowed-signers`,
  `git-identity-template` and `github-known-hosts` exit 0 at boot;
  `codespace-gc.timer` fires daily and the sweep logs "nothing idle past 60d";
  `code-server`, `docker` and `codespace-proxy@dev-vm` ran. No failed units.
  (`codespace-proxy@` has since been replaced by nginx.)
- **`rebuild` stops when nothing changed:** a second `rebuild` printed
  `no changes: already running …` and did not switch.
- **VM-side commit signing** (`GIT_SIGNING=vm`, phase 1 of
  [docs/GITHUB-APP.md](docs/GITHUB-APP.md)). A commit made in a codespace with
  the agent hidden was signed by the VM, logged against the container's ID,
  and shows Verified on GitHub. The dotfiles were changed to leave signing
  alone when the VM does it.
- **`GITHUB_AUTH=app`** (phase 3 of [docs/GITHUB-APP.md](docs/GITHUB-APP.md)),
  in the dev-vm codespace rebuilt with it: no agent socket, no `SSH_AUTH_SOCK`,
  no private key, and `ssh -T git@github.com` denied; `GITHUB_TOKEN` set and
  `GH_TOKEN` not; `gh api user` as the account through the shim, `gh pr list`
  working and another repo 403; a dry-run push accepted over https and
  another repo 403; commits signed on the VM.
- **The token broker** (phase 2 of [docs/GITHUB-APP.md](docs/GITHUB-APP.md)).
  From the dev-vm codespace, with nothing but the token able to authenticate:
  `/whoami` named the codespace and its container, the token is a `ghu_`
  acting as the account, a dry-run push to its own repo over https was
  accepted, and another private repo was refused with 403. It lives 8 hours.
- **Dotfiles from `/persist/dotfiles`.** A new codespace cloned its own
  snapshot (`origin` is `/mnt/dotfiles`, at the VM repo's committed HEAD) and
  ran `install.sh`; the whole dotfiles step took 67 ms against 3.5 s from
  GitHub. Its container layer was 440 KB, with code-server shared.
- **Shared code-server.** A new codespace links
  `/mnt/code-server/4.143.1/bin/code-server` from the VM's store, and root in
  the container gets `Permission denied` writing there; `lsattr` shows the
  store and the version immutable. The first run found `chattr -R` failing on
  symlinks, since replaced by `find ! -type l` (CLAUDE.md §8).
- **`--config template`** comes up with gh, Node, Claude Code and
  `CLAUDE_CONFIG_DIR` on the volume, and commits sign. Its features cost about
  a minute on the first build ever; after that every codespace on the same
  template hits the build cache — 33 s to create against 30 s for `plain`.
- **docker-in-docker on a 24.04 image**, in a throwaway codespace: the feature
  installed `iptables-legacy` as predicted, the launcher printed
  `switching to iptables-nft` and `dockerd is up`, and `docker run --rm
  hello-world` worked inside. The no-legacy-tables diagnosis is now observed,
  not just read from the kernel config.
- **The agent socket under docker-in-docker:** `SSH_AUTH_SOCK` is
  `/mnt/git-ssh/agent.sock` and `ssh-add -l` lists the key, despite the
  entrypoint's tmpfs over `/tmp`.
- **A generated config with a feature** comes up — after the `--no-lockfile`
  fix this test turned up (CLAUDE.md §8) — and nothing is written into the
  checkout: no `.devcontainer/` appeared.
- **`codespace rm <name> --volume`, then `--repo` later:** the dind volume was
  removed and reported by name, the checkout path was noted in
  `/persist/codespace/.removed/`, and the later `--repo` deleted exactly that
  checkout.

- **The 2026-10-31 lock update**: built in the VM's store, applied and
  rebooted into kernel 6.18.60; no failed units.
- **`/workspaces/.persist`**: a file there survived `codespace rebuild` in a
  throwaway codespace on the template, writable without sudo; and
  `codespace up github.com/<you>/.github` is refused.
- **The legacy cleanup, 2026-11-15/16**, checked with `vm leftovers` after
  each `rebuild`: no container holds an SSH agent or key, none predates nginx
  or the credential services, no removed setting is left in the config. The
  old editor password's `pw` and `env`, a previous private key
  (`id_ed25519.old`), a stray `secrets-1` and `/persist/secrets` were found
  and deleted, and six codespaces' secrets moved to `/persist/codespace/secrets/`.
- **umask 022**: after `rebuild` and `codespace up`, the dev-vm codespace's
  shell and editor run with `022` and `/etc/gitconfig` is `0644`. `vm leftovers`
  counted the damage — 146 world-writable entries in `/persist/dev-vm`,
  178,662 in `repos`, 4,485 in `refs` — and `sudo chmod -R go-w` on all three
  brought it to none.

- **Forwarded ports on their own hostnames** (2026-11-17), in Firefox:
  `https://<port>.app.localhost:<editor port>/` resolves without any DNS set-up,
  is served with the reissued certificate and no warning, asks for the client
  certificate (refusing it fails, as it should), and the app's absolute paths
  work. The PORTS tab's link opens it, not refused. Firefox asks for the
  certificate once per hostname; `security.default_personal_cert` =
  `Select Automatically` in the editor profile stops the prompts.

- **IPv6 in containers** (2026-11-30, `modules/docker.nix`): the default
  bridge has a ULA /64, `fd38:ba4b:d276:1::/64`, which Docker NATs to the VM.
  Applied with `nixos-rebuild test` first, then `rebuild`. In the dev-vm
  codespace: an address from that range, a default route via `…:1::1`, and
  `curl -6` out, seen from outside as the VM's global address; IPv4 unchanged.
  The risk checked: with `net.ipv6.conf.all.forwarding = 1` (Docker sets it),
  the VM still takes router advertisements — its `proto ra` default route's
  lifetime went from 1472 s to 1645 s, i.e. renewed. glibc still puts IPv4
  first for hosts with both (RFC 6724 rule 5: a ULA source does not match a
  global destination's label); curl's Happy Eyeballs tries IPv6 first anyway.
  The Docker restart stops every running codespace; `codespace up` brings
  each back with an IPv6 address.
  Nothing is reachable from outside: the VM itself has a ULA from VirtualBox's
  NAT on `enp0s3` (the internet sees the Windows host's address), the NixOS
  firewall applies to IPv6 too, and containers publish no ports.

- **`gh` on approved repositories** (2026-12-17): after `rebuild`, in a
  codespace with other repositories approved through
  `customizations.codespaces.repositories`, `gh` reaches them — where it had
  answered "Resource not accessible by integration" while git worked. The
  shim's choice of repository was checked first against a stand-in broker:
  `-R` in each form, `$GH_REPO`, `gh api repos/…`, `origin`, another host, a
  repository not entitled (falls back to the default token), none.

### Pending a real run

- **`github-app-login` clears the broker's cache** (2026-12-20): built, not
  run. The next time it is needed, it should print "Dropped N cached token
  file(s)", and git and `gh` should work in every codespace at once.


- **GitLab over https** (2026-11-30): the helper's answers checked by hand
  (token with `GITLAB_TOKEN`, nothing without it, other hosts untouched,
  GitHub unchanged). Left: after `rebuild` and `codespace up`, a private
  gitlab.com repository clones and pushes in a codespace with `GITLAB_TOKEN`
  in its secrets.


- **Forwarded ports on their own hostnames** — what is left: a dev server's
  hot reload (HMR websocket) connecting on an app hostname, and a link to an
  *editor* from another page still getting `403`.

- **Editor access by client certificate** is cut over and working in Firefox;
  containers get `400` from every editor port and hold no editor credential.
  What is left to check — a fresh profile refused, webviews, cross-site pages,
  name constraints in Firefox — is [docs/EDITOR-MTLS.md](docs/EDITOR-MTLS.md)
  §5. Every codespace has been rebuilt onto it.

### Test scaffolding you no longer need

Ignore these patterns if you see them in the history — they were workarounds for
the Codespace, not the intended way to work:

- A shim `sudo` that intercepted `systemctl`.
- A hand-made `/persist` tree under a real root filesystem.
- A local `git daemon` on `172.17.0.1:9418` to serve the dotfiles repo, because
  the dotfiles clone happens *inside* the container and cannot reach a `file://`
  path on the host.
- `script -qfec …` to get a pty, because `docker exec -it` needs one and the
  tool harness had none.

### The new hazard: you are editing the machine you are sitting on

In the Codespace a bad flake cost nothing. On the VM, `nixos-rebuild switch` can
take away sshd, networking or your login.

- Use **`rebuild --pull`** for ordinary changes.
- For anything touching users, sshd, networking or the bootloader, build first:
  `sudo nixos-rebuild test --flake /persist/dev-vm#dev` applies without touching
  the bootloader, so a reboot returns you to the last good generation.
- If a switch breaks the machine: `sudo nixos-rebuild switch --rollback`, or
  pick the previous generation from the GRUB menu on the VirtualBox console.
- **Keep the VirtualBox GUI console available** while doing risky work. It is
  the only way in if sshd stops coming up.

---

## Where to do the work

**In a codespace on the flake checkout itself.** This repo ships a
`.devcontainer/devcontainer.json` with the official Nix feature, so the
container has the full toolchain and the VM stays free of development tools.

```bash
codespace up /persist/dev-vm      # first time; afterwards: codespace up dev-vm
```

The workspace *is* `/persist/dev-vm` — the very checkout the system rebuilds
from — so what you edit in the editor is what `rebuild` applies. No pushing and
re-pulling to test a change.

The Nix store lives on a named docker volume (`dev-vm-nix-store`), so recreating
the container does not re-download nixpkgs. Evaluating this flake is about 40
seconds cold and 10 warm.

> The hub editor on `https://localhost:8000/` works too, behind the same
> certificate, since it runs on the VM and has Nix natively. Use whichever you prefer — the
> codespace keeps the tooling out of the VM, the hub avoids a second Nix store.

### The one thing the container cannot do

**Apply.** `nixos-rebuild switch` needs root on the VM and the VM's own store, so
the loop is:

```bash
# in the codespace terminal — edit, then verify
nix flake check
nix build .#nixosConfigurations.dev.config.system.build.toplevel --no-link
vm build        # the same build in the VM's store, diffed against what runs

# on the VM — apply what you just verified
rebuild
```

`vm` is the codespace's window onto the VM (`modules/vm-control.nix`): status,
allowlisted journals, `codespace list --size`, and builds. Read-only on
purpose. This codespace can write the checkout, so a socket that could also
switch would make it root on the VM. `vm help` lists the verbs.

`rebuild` without `--pull`, because the codespace edited that checkout directly.

Note the two Nix stores: the container builds into its own, so the VM builds
again when you apply. In practice the VM's store already holds almost
everything, so its rebuild is quick; the container's is the one that starts
cold, once.

### Verifying a change without applying it

All three work inside the codespace as well as on the VM:

```bash
nix flake check
nix build .#nixosConfigurations.dev.config.system.build.toplevel --no-link
nix run github:nix-community/disko -- --mode destroy,format,mount --flake .#dev --dry-run
```

`nix build` also runs `shellcheck` over `scripts/codespace`, `scripts/rebuild`
and `scripts/ssh-auth`, because they are built with `writeShellApplication`. A
shell mistake fails the build — verified inside the container by introducing a
typo and watching `SC2154` stop it.

> **Watch the warnings, not just the exit status.** Evaluation warnings print
> before the build output and scroll away. `nix build … 2>&1 | grep -i warning`
> catches renamed options early — that is how a batch of home-manager renames
> went unnoticed for several commits.

---

## Runtime state, none of it in git

```
/persist/dev-vm/                 this repo — what the system rebuilds from
/persist/repos/<name>/           project checkouts, one per codespace
/persist/refs/                   reference checkouts, mounted in every container
/persist/git/
  id_ed25519[.pub]               signs commits, on the VM only; still a GitHub
                                 authentication key while Windows uses it too
  identity                       [user] name/email — the only copy
  allowed_signers                generated from the key + identity
/persist/codespace/
  config                         launcher settings (below)
  .removed/<name>                checkout path a plain `rm` left, for a later `rm --repo`
  secrets/                       0700, hidden from the control socket as one path:
    all                          KEY=value for every codespace, mode 0600
    <name>                       that codespace's own, winning over `all`
  code-server/<version>/         code-server, unpacked once and mounted into every
                                 container at /mnt/code-server. Immutable (chattr +i)
  <name>/                        port, generated devcontainer.json, last_used,
                                 dotfiles.git — its own snapshot of /persist/dotfiles,
                                 repositories.approved — other repositories you granted it
/persist/code-server/           hub editor extensions and state, in use (a leftover `pw`
                                 or `env` is the old password, no longer read —
                                 `vm leftovers` lists them)
/persist/github-app/             the app's client_id, client_secret and refresh
                                 token — github-app-login writes the last
/persist/tls/                    editor CA, nginx's certificate, your browser's
                                 client.p12 + client.pass — root only
/run/editors/<port>/             each editor's unix socket; nginx picks by port
/persist/ssh/                    SSH *host* keys — the machine's identity —
                                 and authorized_keys.dev, read by sshd for key login
/persist/docker/                 Docker data-root
/persist/home/dev/               the dev user's home
```

### `/persist/codespace/config`

| Key | Default | |
|---|---|---|
| `DOTFILES_REPOSITORY` | — | your own preferences, if any — not `dotfiles-codespaces`. A URL, cloned inside the container; or a git repo on the VM such as `/persist/dotfiles`, snapshotted per codespace and mounted at `/mnt/dotfiles` |
| `DOTFILES_INSTALL_COMMAND` | — | optional: the CLI already runs the first of `install.sh`, `install`, `bootstrap.sh`, `bootstrap`, `setup.sh`, `setup` at the repo's root |
| `DEFAULT_IMAGE` | `mcr.microsoft.com/devcontainers/base:ubuntu26.04` | for `--config plain` |
| `CONTAINER_GH_TOKEN` | `1` | set `GITHUB_TOKEN` in containers to the scoped token. `GH_TOKEN` is never set, so yours — exported, or in the codespace's secrets — outranks it |
| `CONTAINER_REFS` | `1` | mount `/persist/refs` |
| `APT_MIRROR` | — | rewrite apt sources in containers; no `apt-get update` — run it before your first install |
| `RETENTION_DAYS` | `30` | days idle before `codespace gc` removes the container; `0` disables |
| `CODE_SERVER_VERSION` | `latest` | pin the editor, e.g. `4.138.0`; a leading `v` is fine. Unpacked once into the shared store; takes effect on `codespace rebuild` |
| `VM_CONTROL` | the flake's codespace | names that get the VM control socket (below); empty for none. Takes effect on `codespace rebuild` |
| `TIMEZONE` | the VM's own | zone for every container, e.g. `Asia/Manila`. On `/persist` so it need not be committed — see below |

---

## Daily commands

```bash
rebuild --pull                  # git pull, then nixos-rebuild switch
rebuild [--force]               # stops at "no changes" unless forced
ssh-auth                        # unlock the signing key into the agent, once per boot
github-app-login                # authorise the GitHub App, once (docs/GITHUB-APP.md)

codespace up <url|path|name>    # create/start a codespace and its editor
  [--config repo|template|plain|auto|<path>]   # which devcontainer.json; also on new, rebuild
codespace new <name>            # the same, on an empty workspace
codespace shell <name>          # a terminal inside it, in a tmux on the VM
codespace rebuild <name>        # recreate the container, keep the port
codespace down <name>           # stop it
codespace rm <name> [--repo]    # --repo: checkout and volumes too, after asking (also later)
codespace list                  # + IDLE, the clock gc is counting
codespace list --size           # disk per codespace, and what is shared
codespace logs <name>
codespace gc [--dry-run]        # what the daily timer runs; --dry-run to preview
```

After a VM reboot: `ssh-auth`, then `codespace up <name>` for each one you want
back. Containers do not auto-start; nginx does, and answers once a codespace's
editor is up.

A codespace idle longer than `RETENTION_DAYS` (default 30) loses its *container*
to the daily `codespace-gc.timer` — never its checkout, its port, or its URL.
`codespace up <name>` rebuilds it in place. Anything that lived only in the
container layer (`$HOME`, hand-installed tooling) goes, exactly as it does on
`codespace rebuild`. A codespace left *running* is never touched, however long
since you last typed in it.

---

## If you pick up Phase 4

The goal is `nix build .#vbox` producing an OVA in CI, so recreating the VM drops
from ~30 minutes to ~2. Its stated precondition — a Phase 1 proven on real
hardware — is met.

Worth deciding first: the OVA has to be built somewhere with Linux and Nix, and
that is the constraint the whole design exists to respect. GitHub Actions
satisfies it; your Windows host does not, and neither does the VM if the VM is
what you are rebuilding. Keep the official-ISO path working regardless — a
CI-built image that fails is worse than no image, which is why §9 puts this last.

---

## Loose ends

- **Timezone lives in two places, and only one of them is committed.** The VM's
  is `time.timeZone` in `hosts/dev/configuration.nix`, currently `UTC`.
  Containers take `TIMEZONE` from the launcher config, falling back to the VM's
  own zone, so by default there is one answer rather than two that drift.
  Setting it on `/persist` alone keeps roughly-where-you-live out of a public
  repo while still giving every container the right clock; set both if you want
  the VM to match. Applied as `/etc/localtime` plus `TZ` in the container, and
  never fatal — an image with no tzdata just stays on UTC and says so.
- **Docker's volume namespace is flat and global to the daemon.** Two
  `devcontainer.json` files naming the same `source=` share one volume, mounted
  into both containers at once with no coordination. This repo's `.claude` mount
  uses `${devcontainerId}` so copying the file cannot collide; the Nix store
  volume keeps a fixed name on purpose, because sharing that closure is the
  point — and it is a cache, so deleting it costs time, not data.
  `codespace rm <name> --repo` deletes every volume the container had and
  reports each outcome — docker refuses to remove one another container still
  references, which is the check worth trusting. Bind mounts are never
  candidates: `docker volume rm` addresses the volume namespace, not paths.
- **`/workspaces` is not `/persist`.** Only `/workspaces/<name>` and
  `/workspaces/refs` are mounts, plus `/workspaces/.persist` in codespaces on
  the template. Anything else there, and all of `$HOME` outside `~/.claude`,
  dies with the container. `rebuild` and `rm` warn before discarding.
- **`APT_MIRROR` cannot speed up devcontainer features, `postCreateCommand`
  or the dotfiles' `install.sh`** — features apt-install during the image
  build, and the other two run inside `devcontainer up`, all before the
  launcher rewrites the sources.
- **The container dotfiles are optional here** and load-bearing in real
  Codespaces. Do not fold them into this repo; that portability is the point.
- **In a codespace, `git config --global user.email` is empty** although
  commits are authored correctly: the identity is an `include.path`, and a
  lookup naming one scope skips includes. Ask `git config user.email`, no
  scope flag (CLAUDE.md §8). Agents get this wrong.
- **`git config --global` does not work on the VM.** home-manager owns
  `~/.config/git/config` as a read-only store symlink. Use
  `git config -f /persist/git/identity …`.
- **The base image is pinned, so moving it is a choice.** `base:ubuntu26.04` in
  both the launcher default and this repo's own config — the bare `:ubuntu` tag
  moved to 26.04 under us once. The 26.04 tag has **no hyphen**; `ubuntu-26.04`
  is a 404. A codespace with an already-generated config keeps whatever image
  it names until you edit `/persist/codespace/<name>/devcontainer.json`.
- **docker-in-docker on 26.04 needs `"moby": false`.** The feature hard-refuses
  its default on `resolute`; `moby: false` installs Docker CE instead, and on
  26.04 the feature already picks nft, so the launcher's iptables fix does
  nothing there. That fix still matters for a project on a 24.04 image.
- **Claude Code's npm package lands root-owned.** Features install as root, so
  any project using the claude-code feature needs the second chown this repo's
  `postCreateCommand` carries, or auto-update fails with "no write permission
  to npm prefix".
- **Disk.** `codespace ls --size` first; README "Disk space" has the cleanup
  order and how to grow `persist.vdi`. Each container layer used to carry its
  own 676 MB copy of code-server; it is now shared from
  `/persist/codespace/code-server`. Each codespace sheds its copy on its next
  `codespace rebuild`, and `/persist/codespace/cache` can then be deleted.
- **Host RAM** is not returned by VirtualBox on its own. Save the machine state
  rather than shutting down; README "Host memory" has the balloon and sizing
  options.
- **Key login via `/persist/ssh/authorized_keys.dev` never worked** until
  `/persist/ssh` went from 0700 to 0711: sshd opens that file as `dev`, who
  could not enter the directory. Fixed and confirmed: sshd logs
  `Accepted publickey for dev` with an ED25519 key.
  Password login stays on deliberately. README setup step 2, BOOTSTRAP step 7.
