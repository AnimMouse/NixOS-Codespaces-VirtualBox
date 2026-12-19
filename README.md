# NixOS-Codespaces-VirtualBox

A self-hosted GitHub Codespaces: a headless NixOS VM under VirtualBox on a
Windows host, serving per-project dev containers whose `code-server` editors you
open in Firefox at `https://localhost:<port>`.

The VM is declared entirely in this repo. Containers are disposable and follow
the standard Dev Container spec, so `devcontainer.json` files stay portable to
real Codespaces.

**All of it can be deleted and rebuilt from the official NixOS ISO plus this
repo, without losing work.** Everything precious lives in exactly two places:
`/persist`, and GitHub.

| Phase | | |
|---|---|---|
| 1 | Bootable machine, `/persist` on its own disk | **Done**, survived a `system.vdi` wipe |
| 2 | Docker, devcontainer CLI, `codespace` launcher, editors | **Done**, running |
| 3 | home-manager, GitHub auth + signing, dotfiles, kiosk | **Done** |
| 4 | CI-built OVA to skip the 30-minute install | Not started |

---

# Setup

Five parts. Part 1 is a one-off; parts 2–5 take about fifteen minutes, plus
registering a GitHub App in the web UI.

## 1. Install the VM

Full walkthrough, including every VirtualBox setting:
**[docs/BOOTSTRAP.md](docs/BOOTSTRAP.md)**. Working on the flake itself rather
than using it? **[HANDOFF.md](HANDOFF.md)**. The shape of it:

| | |
|---|---|
| VM | 8 GB RAM, 4 CPUs, **BIOS firmware — leave "Enable EFI" unchecked** |
| Disk on SATA port **0** | `system.vdi`, 40 GB — disposable |
| Disk on SATA port **1** | `persist.vdi`, 80 GB — **keep this one** |
| Network | NAT, with the port forwards below, each bound to `127.0.0.1` |

The ports are load-bearing: the config identifies disks by SATA slot, not by
name or size.

| Host | Guest | |
|---|---|---|
| `127.0.0.1:2222` | 22 | SSH |
| `127.0.0.1:8000` | 8000 | Hub editor |
| `127.0.0.1:8001-8020` | 8001-8020 | One per codespace |

Then, from the NixOS ISO:

```bash
# ERASES BOTH DISKS — first install only
sudo nix --experimental-features "nix-command flakes" run \
  github:nix-community/disko -- --mode destroy,format,mount \
  --flake github:AnimMouse/NixOS-Codespaces-VirtualBox#first-install

sudo nixos-install --flake github:AnimMouse/NixOS-Codespaces-VirtualBox#dev
```

Eject the ISO, reboot, then from Windows Terminal:

```powershell
ssh-keygen -R "[localhost]:2222"   # the ISO had other host keys; once, ever
ssh -p 2222 dev@localhost          # password: dev
```

The first boot also makes the editors' certificates (step 5) and an empty git
identity template (step 3), both on `/persist`.

## 2. Set up the rebuild loop

Clone this repo where the running system expects it:

```bash
sudo git clone https://github.com/AnimMouse/NixOS-Codespaces-VirtualBox /persist/dev-vm
sudo chown -R dev:users /persist/dev-vm
passwd                          # change the default password
```

### Log in with your SSH key

Optional, and it outlives the password: `passwd` writes to the system disk, so
a reinstall resets the password to `dev`, while this file is on `/persist`.
From PowerShell on Windows:

```powershell
ssh-keygen -t ed25519           # only if you have no key yet
Get-Content $env:USERPROFILE\.ssh\id_ed25519.pub |
  ssh -p 2222 dev@localhost 'sudo tee -a /persist/ssh/authorized_keys.dev >/dev/null'

# succeeds only with the key: a password is not offered
ssh -p 2222 -o PreferredAuthentications=publickey dev@localhost true
```

Windows has no `ssh-copy-id`, hence the pipe. `~/.ssh/authorized_keys` works
too and also persists, since home is on `/persist`.

Password login stays on. sshd is reachable only through the `127.0.0.1`
forward, and the password is the way back in after a reinstall if the key file
is ever missing — the lockout assertion can see keys declared in the config,
not keys in this file.

## 3. GitHub: an SSH key to sign, an app to authenticate

Two credentials, one job each. An **SSH key signs** commits, on the VM and for
every codespace. A personal **GitHub App authenticates**: git and `gh` on the
VM use its account-wide token, and each codespace a token scoped to its own
repository ([docs/GITHUB-APP.md](docs/GITHUB-APP.md)). Register the key on
GitHub as a signing key only, and a leaked key can sign but push nowhere.
Nothing to rotate by hand: the broker refreshes the app's tokens, and
`github-app-login` is needed again only if they go unused for six months.

> **Containers never get the key.** It stays on the VM and signs there.
> Until the app is set up, a codespace comes up able to sign but not to push,
> and `up` says so. For an owner that will not install the app, a PAT as
> `GH_TOKEN` in that codespace's secrets — see "GitHub authentication".

```bash
ssh-keygen -t ed25519 -C "dev@nixos-vm" -f /persist/git/id_ed25519
cat /persist/git/id_ed25519.pub
```

And tell git who you are. `/persist/git/identity` is created for you on first
boot as an empty, commented template — you only have to fill it in:

```bash
git config -f /persist/git/identity user.name  "Your Name"
git config -f /persist/git/identity user.email you@example.com
```

**Not `git config --global`** — that fails with `could not lock config file`,
because home-manager owns `~/.config/git/config` as a read-only symlink into the
nix store. The template says so, since git's own error message advises exactly
the command that cannot work.

This is the only place your name and email are written down, and it is not in
this repo.

Add that key at <https://github.com/settings/keys> as a **Signing key** — not
as an authentication key: nothing on the VM logs in with it.

> Already signing commits elsewhere? Copy that private key to
> `/persist/git/id_ed25519` instead of generating a new one, and your whole
> history keeps verifying under a single key. If that other machine also
> *authenticates* with it — Git Bash on the Windows host, say — the key has to
> stay an authentication key too, and can push anywhere if it leaks from
> either machine. Give the other machine its own authentication key, and this
> one can be signing-only.

Then the GitHub App, in the web UI — a personal app that only you install:

1. <https://github.com/settings/apps/new>, with the settings in
   [docs/GITHUB-APP.md §4.1](docs/GITHUB-APP.md#41-the-app--by-hand-in-the-github-web-ui):
   no webhook, **Enable Device Flow** ticked, token expiry left on, and its
   repository permissions.
2. On the app's page, **Generate a new client secret**, and note the
   **Client ID**.
3. **Install App** → your account → **All repositories**. Without the install
   the app reaches nothing; scoping happens per token, not here. An
   organisation's repositories need the app installed there too.

Its two values go on `/persist`, never in a repo — as `dev`, not with sudo,
since the broker reads them as `dev`:

```bash
echo Iv23li…your-client-id… > /persist/github-app/client_id
(umask 077 && cat > /persist/github-app/client_secret)   # paste the secret, Enter, Ctrl-D
```

Then authorise it once, and check:

```bash
sudo systemctl restart git-allowed-signers
github-app-login                          # device flow: open the URL in Firefox on Windows
gh api user -q .login                     # you, through the app's token
```

No `gh auth login`: `gh` on the VM fetches the app's token on every run.

> **Moving a VM set up the old way** — key as an authentication key: once
> `git push` and `gh` work with `ssh-add -D` run (no key in the agent), delete
> the key from GitHub's **Authentication keys**, keeping the signing key — and
> `gh auth logout` if `gh` was ever logged in; `gh auth status` should name
> `GITHUB_TOKEN` and a `ghu_` token. Then `ssh-auth`, to sign again.

### If your key has a passphrase

Then it needs to be in the ssh-agent before anything can sign with it — on the
VM, or for a codespace through the VM's signing service:

```bash
ssh-auth        # prompts once per boot; a no-op if already unlocked
```

**Why it is not optional.** What signs for a codespace is a service on the
VM, and it has no terminal to prompt at: with the key locked, a commit in a
codespace fails with "run ssh-auth on the VM". After every VM reboot, then.

A user ssh-agent runs as a systemd service, so its socket is
`/run/user/1000/ssh-agent` on every boot, and lingering keeps it alive when you
log out. That means the socket a container was created with is still the right
one at your next login. `AddKeysToAgent yes` is set, so the first `ssh` or `git`
of the boot adds the key after a single prompt. Neither the key nor the
agent's socket ever goes into a container.

## 4. Point the launcher at your dotfiles

Optional, and not needed for git: the launcher sets identity, signing,
credentials and `init.defaultBranch` itself (see [Dotfiles](#dotfiles)). For
shell and editor preferences only — plain bash, an `install.sh` at its root.
Not `dotfiles-codespaces`, which is for GitHub Codespaces only. Keep it on the
VM, beside this one (private is fine: the VM clones with the app's token):

```bash
git clone https://github.com/you/dotfiles /persist/dotfiles
```

and point the launcher at it in `/persist/codespace/config`, a file you create:

```bash
DOTFILES_REPOSITORY=/persist/dotfiles
```

Each new codespace gets its own snapshot of the repo's committed `HEAD` —
milliseconds, no network, no credential. Edit it with `codespace up
/persist/dotfiles` and commit; the next new codespace has the change, with no
push needed. A URL works too, cloned inside the container — public only, since
nothing there can authenticate the clone.

The CLI runs the first of `install.sh`, `install`, `bootstrap.sh`, `bootstrap`,
`setup.sh` and `setup` it finds at the repo's root; set
`DOTFILES_INSTALL_COMMAND` only to run something else. See
[Dotfiles](#dotfiles), and the other settings in that file in HANDOFF.md.

## 5. Editor access: a certificate in Firefox

Editors have no password. nginx on the VM lets a browser through only if it
presents a client certificate signed by the VM's own CA, made on first boot into
`/persist/tls`. Import it once into the Firefox profile you open editors in —
a profile of its own, `codespace`, which the [kiosk
launcher](#kiosk-windows) opens. Create it and open it, on Windows:

```powershell
$ff = "$env:ProgramFiles\Mozilla Firefox\firefox.exe"
& $ff -CreateProfile codespace
& $ff --no-remote -P codespace
```

Fetch the certificate and its passphrase:

```powershell
scp -P 2222 "dev@localhost:tls/*" .                              # client.p12, ca.crt
ssh -p 2222 dev@localhost 'sudo cat /persist/tls/client.pass'     # the .p12 passphrase
```

Then in that Firefox profile, `about:preferences#privacy` → **View
Certificates**:

1. **Your Certificates** → Import → `client.p12`, with the passphrase.
2. **Authorities** → Import → `ca.crt`, tick *Trust this CA to identify
   websites*. The CA is name-constrained to `localhost` and `127.0.0.1`, so it
   cannot vouch for any other site even if its key leaked.
3. `about:config` → `security.default_personal_cert` → `Select Automatically`,
   so Firefox stops asking which certificate to send.

Then delete both files on Windows and on the VM: `ssh -p 2222 dev@localhost
'rm -r ~/tls'`. The originals stay in `/persist/tls`, so they survive a
reinstall and you import once per Firefox profile, not per VM.

A profile without the certificate gets nginx's `400 No required SSL certificate
was sent` on every port — that is the design, not a fault. So does every
container and every other program on Windows.

To rotate (a lost or copied `.p12`): `sudo rm -r /persist/tls && sudo systemctl
restart editor-tls`, then import the new pair. The old certificate stops
working at once.

That is the whole setup. `codespace up github.com/you/project` from here: a
repo with its own `devcontainer.json` uses it, and one without gets
[`templates/devcontainer.json`](templates/devcontainer.json) — Ubuntu 26.04,
gh, Node and Claude Code. [Choosing the
devcontainer.json](#choosing-the-devcontainerjson) has the alternatives.

---

# Daily use

## Working on a project

```bash
codespace up github.com/you/project   # clone, build, start the editor
codespace new scratch                 # no repo — just an empty workspace
codespace list                        # what exists, on which port
codespace down project                # stop it; container kept
codespace up project                  # start it again, same port
codespace rm project                  # delete the container, keep the checkout
```

`up` takes a git URL, a path, or the name of an existing codespace — so after
the first time, `codespace up project` is enough. Repos are cloned to
`/persist/repos/<name>`.

Each codespace keeps its **port** in `/persist/codespace/<name>/`, so a bookmark
stays valid across a `down`/`up`. Open the printed `https://localhost:<port>/`
in the profile holding the certificate (setup step 5).

| Command | What it does |
|---|---|
| `codespace up <url\|path\|name>` | Create or start it, and its editor |
| `codespace shell <name>` | A terminal inside it, from your SSH session |
| `codespace new <name>` | The same, on an empty workspace — no repo to clone |
| `--config repo\|template\|plain\|<path>` | On `up`, `new` and `rebuild`: which devcontainer.json — see [Choosing the devcontainer.json](#choosing-the-devcontainerjson) |
| `codespace rebuild <name>` | Recreate the container from scratch, same port |
| `codespace down <name>` | Stop it. Fast to restart, keeps installed packages |
| `codespace rm <name>` | Delete the container and its port. **Keeps the checkout** |
| `codespace rm <name> --repo` | …and its checkout and volumes too, after listing them and asking — also works later, on a codespace already removed without it |
| `codespace list` | Name, port, state, URL |
| `codespace list --size` | Disk used by each: container, image, volumes, checkout |
| `codespace logs <name>` | Editor log, when the URL will not load |

`down` versus `rm`: `down` is closing the lid, `rm` is throwing the machine
away. Both leave your code alone.

A plain `rm` keeps the checkout **and the volumes** — `/workspaces/.persist`,
Claude Code's state, docker-in-docker's images. Volumes are named from the
codespace's name, so `codespace up` of the same name gets them back: `rm`
then `up` is a fresh container with your data intact.

`--repo` deletes all of it: the checkout the codespace actually used and every
volume its container had. It lists them, says if the checkout has uncommitted
changes, and asks `[y/N]` before touching anything; with no terminal to ask
at, nothing is deleted. It works after a plain `rm` too — the checkout's path
and the volumes' names are remembered in `/persist/codespace/.removed*` — and
only on a checkout directly under `/persist/repos`. A volume another
codespace still uses, such as a shared cache, is kept and said so.

**A blank codespace** — for scratch work, trying a language, or anything with no
repo yet — is `codespace new <name>`. It creates an empty `/persist/repos/<name>`
and brings a container up on it, from the template — `--config plain` for the
bare image. Deliberately no
`git init`: run one yourself if you want the directory to become a repo. Running
it again on an existing name just starts that codespace, so it is safe to repeat.

Use `rebuild` after changing a `devcontainer.json`: mounts and
features are fixed when a container is created.

### Forwarded ports

A server listening on a port inside a codespace — a dev server on 5173, an API
on 3000 — is reached on its own hostname, the way Codespaces gives it
`<name>-<port>.app.github.dev`:

```
https://5173.app.localhost:8003/      port 5173 in the codespace whose editor is on 8003
```

The app sees its requests at its own root, so absolute paths, redirects and
websockets (Vite's HMR) work as they would locally. The editor's PORTS tab
links there. Each app is also its own origin, apart from the editor's, so its
scripts cannot reach code-server. Firefox resolves `*.localhost` to loopback by
itself, and nginx's certificate covers `*.app.localhost` — no VirtualBox
forward to add, nothing to import.

code-server's `/proxy/<port>/` still works, but strips its prefix before the
app sees the request while the browser keeps it, so an app that builds paths
from `/` breaks there; and it runs on the editor's origin. Use it for tools
outside Firefox, which may not resolve `*.localhost`.

Two limits, both from nginx refusing cross-site requests it cannot vouch for
(docs/EDITOR-MTLS.md): an app is opened by typing its URL or by clicking a
link to it — not by a redirect nobody clicked, or a form posted from
elsewhere — and one app's scripts cannot call another app by its hostname
(nginx cannot tell another codespace's app from this one's). For a frontend
calling an API in the same codespace, use the dev server's own proxy (Vite's
`server.proxy`, `"proxy"` in a CRA `package.json`) so the browser sees one
origin.

## What persists inside a codespace

Only **`/workspaces/<name>`** is a bind mount of `/persist/repos/<name>`.
Everything else in the container is the container's own writable layer, and dies
with it.

| Inside the container | Backed by | Survives `codespace rebuild` / `rm` |
|---|---|---|
| `/workspaces/<name>` | `/persist/repos/<name>` | **yes** |
| `/workspaces/refs` | `/persist/refs` | **yes**, and shared with every codespace |
| `/workspaces/anything-else` | container layer | no |
| `$HOME`, `/tmp`, installed packages | container layer | no |

`/workspaces` itself is root-owned `755`, so a plain `cd .. && git clone` there
fails with `Permission denied` rather than quietly writing somewhere temporary —
which is the good outcome. With `sudo` it will succeed, and *that* is the trap:
the clone sits next to your real repo, looks identical, and is gone on the next
rebuild.

### Reference repos: `/workspaces/refs`

In real Codespaces `/workspaces` is itself persistent, so cloning a repo next to
your project for reference just works. Here only the project is a mount — so
`/persist/refs` is mounted at **`/workspaces/refs`** in every container to give
you the same shape:

```bash
cd /workspaces/refs && git clone https://github.com/someone/library
cd /workspaces/proj && ls ../refs/library      # sibling, exactly as before
```

It persists, and it is deliberately **shared across every codespace** — clone a
big reference repo once and they can all read it. That also means it is the
wrong place for anything project-specific or secret. `CONTAINER_REFS=0` in
`/persist/codespace/config` turns the mount off.

Because it is a real mount, `rebuild` and `rm` do not warn about it.

`refs` is a **reserved codespace name** — a codespace called that would mount its
own workspace over `/workspaces/refs` and hide every reference repo from itself.
`codespace up refs`, `codespace new refs` and a URL ending in `/refs` are all
refused with a suggested alternative. A repo genuinely named `refs` still works;
clone it under another name:

```bash
git clone https://github.com/someone/refs /persist/repos/refs-upstream
codespace up refs-upstream
```

### Secrets

The equivalent of Codespaces secrets. `KEY=value` lines, one per line, in
`/persist/codespace/secrets/all` for every codespace:

```bash
install -d -m 700 /persist/codespace/secrets
install -m 600 /dev/null /persist/codespace/secrets/all
cat >> /persist/codespace/secrets/all <<'EOF'
NPM_TOKEN=npm_xxxxxxxx
API_TOKEN=some value with spaces
EOF
```

Per-codespace overrides go in `/persist/codespace/secrets/<name>` and win over
`all`. `codespace up` warns if a file is readable by anyone but you. One
directory, so the VM control socket is denied all of them by one path — which
is also why `secrets`, `all`, `config`, `code-server` and `refs` cannot be
codespace names. Secrets at an older path (`/persist/codespace/secrets` as a
file, `/persist/codespace/<name>/secrets`, `/persist/codespace-secrets/`) stop
`up` with the `mv` to run; `vm leftovers` lists them.

They arrive in two places, because one is not enough:

- **At create time**, via the CLI's `--secrets-file`, so they reach
  `postCreateCommand` and the dotfiles `install.sh`. That is where a Codespaces
  secret like `$SSH_ANIMMOZ_KEY` is expected — so the same dotfiles work here.
- **In every shell afterwards**, from `~/.codespace-secrets` inside the
  container (mode `0600`, owned by the container user), sourced by
  `/etc/profile.d/codespace.sh`. The `--secrets-file` values do **not** persist
  past the commands that run during `up`, which is why both are needed.

The editor's terminals get them because code-server is started from a login
shell. Nothing is passed with `docker exec -e` and nothing secret is written
into the world-readable `profile.d`, so no value appears in a command line on
the VM.

Values are read at `up` time — edit the file, then `codespace up <name>` again.
Remove a secret and the next `up` clears it from the container.

> The file is parsed, never sourced, so a stray backtick in a value is just a
> character. Keep it to `KEY=value`; there is no quoting or interpolation.

### A faster apt mirror

Containers apt-install from `archive.ubuntu.com` by default, which may be a long
way from you. Point them somewhere nearer in `/persist/codespace/config`:

```bash
APT_MIRROR=http://mirror.rise.ph/ubuntu
```

`codespace up` rewrites `archive.ubuntu.com` and `security.ubuntu.com` (and
regional variants like `azure.archive.ubuntu.com`) to that host, in both the
deb822 `.sources` layout Ubuntu 24.04 uses and the older `.list` one.

It does not run `apt-get update`: run it yourself before the first `apt
install`, as in any container. Devcontainers base images ship with their
package lists emptied, so that step is needed with or without a mirror, and
doing it for you cost about 10 s of every create. It cannot run in the
background either — apt fails on the lists lock rather than waiting for it, so
your own `apt-get update` in the first seconds would error out.

It only fires when the sources still point at Ubuntu's own hosts, so a repeat
`up` leaves them alone. Unset it and nothing is touched.

> **It speeds up only what runs after `up`:** your own installs, anything in a
> terminal. Devcontainer features apt-install during the image *build*, and
> `postCreateCommand` and the dotfiles' `install.sh` run inside `devcontainer
> up`, all before the sources are rewritten.

Make sure the mirror carries `-security` as well as the release and `-updates`,
or you will silently stop getting security updates. `mirror.rise.ph` does.

### A second project

Make it a second codespace, rather than a second checkout in one:

```bash
codespace up github.com/you/other-project
codespace new scratch                       # or an empty one
```

Each gets its own container, port and editor. Use `refs` for things you only
want to *read*, and a codespace for things you want to work in.

`codespace rebuild` and `codespace rm` now list anything under `/workspaces`
that is not the mount before they discard the container, so you get a chance to
notice.

> `$HOME` not persisting is normal for dev containers and is why dotfiles are
> reinstalled on every create. Put anything you want to keep in the workspace.

## A terminal without the browser

`codespace shell <name>` opens a shell inside the container, from the SSH
session you are already in — no second browser tab, and no second SSH port:

```bash
ssh -p 2222 dev@localhost        # from Windows Terminal
codespace shell project          # you are now inside the container
```

It lands as the container's own user, in the workspace folder, with the same
git identity, `GITHUB_TOKEN` and git access the editor's terminals get.

**It runs inside a tmux session on the VM** (`cs-<name>`), so dropping your SSH
connection does not kill what you were running — reconnect and
`codespace shell project` puts you back in the same shell. tmux is on the VM
rather than in the container on purpose: no image has to ship it, and the
session survives the container being restarted under it.

```bash
codespace shell project -- npm test    # one-shot, no tmux, pipeable
codespace shell project --no-tmux      # plain interactive shell
```

Already inside tmux? It will not nest — you get a plain shell.

> **Why not SSH straight into the container?** It would mean an sshd and
> authorised keys in every image, plus another forwarded port per codespace, to
> reach something `docker exec` already reaches through the SSH session you are
> sitting in. The editor ports are for editors; terminals come through here.

## Rebuilding the VM

After changing anything in this repo:

```bash
rebuild --pull          # git pull /persist/dev-vm, then switch
rebuild                 # switch without pulling
rebuild --force         # switch even if nothing changed
rebuild --rollback      # anything else goes straight to nixos-rebuild
```

`rebuild` builds first and stops with `no changes` when the result is the
system already running, rather than re-running the switch to report "Done".
Passing any nixos-rebuild argument skips that check.

From Windows, without logging in:

```powershell
ssh -p 2222 dev@localhost 'sudo nixos-rebuild switch --flake /persist/dev-vm#dev'
```

Passwordless sudo for `wheel` exists precisely so that non-interactive form
works: `ssh host 'sudo ...'` gets no TTY and cannot answer a prompt.

To roll back a bad rebuild: `sudo nixos-rebuild switch --rollback`, or pick an
older generation from the GRUB menu.

## Your git identity

`/persist/git/identity` is a gitconfig fragment, and the single place your name
and email live. A first boot seeds it as comments only:

```bash
git config -f /persist/git/identity user.name  "Your Name"
git config -f /persist/git/identity user.email you@example.com
```

The template carries no placeholder values on purpose. git ignores a
comments-only include, so an unedited VM has *no* identity and asks who you are
on the first commit — which is much better than quietly authoring everything as
"Your Name".

The VM's git config `include`s it, and `codespace up` mounts it into every
container *and* adds the include to the container's system git config — so it
works whether or not you use a dotfiles repo. The VM and its containers author
commits as the same person, from one file. It also feeds `allowed_signers`, which needs the committer address to
verify your own signatures.

It is deliberately **not** in this repo. A personal identity in a public flake
is both a privacy leak and a thing that silently disagrees with your dotfiles;
keeping it on `/persist` means one file to edit and nothing to keep in sync.
`paths.nix` at the repo root says where it lives, and holds no values.

A missing include is silently ignored by git, so a VM without one has no
identity and says so on the first commit — rather than authoring as someone
else.

## The hub editor

`https://localhost:8000/` is code-server on the VM itself — for managing repos
and editing this flake. It has the real Nix toolchain; a dev container does not.
Behind the same certificate as every other editor (setup step 5).

It is a shell on the VM with passwordless sudo, so it is the editor that most
needs guarding. It listens on a unix socket, not a port; no container can reach
it, and none holds a credential for it.

Extensions and editor state live under `/persist/code-server/`, so they survive
a `system.vdi` wipe.

## Kiosk windows

Firefox has no desktop PWA support, and in a normal tab `Ctrl+W` closes the
editor with it. Copy the launcher to Windows once —

```powershell
scp -P 2222 dev@localhost:/persist/dev-vm/scripts/codespace-kiosk.ps1 .
```

— and run it **on Windows**. It opens the `codespace` profile from setup
step 5, holding the certificate:

```powershell
powershell -ExecutionPolicy Bypass -File .\codespace-kiosk.ps1            # hub
powershell -ExecutionPolicy Bypass -File .\codespace-kiosk.ps1 8002
powershell -ExecutionPolicy Bypass -File .\codespace-kiosk.ps1 project
```

A name is resolved by asking the VM over SSH. `F11` leaves kiosk mode, `Alt+F4`
closes. Inside the editor, **`F1` is the command palette** — `Ctrl+Shift+P`
opens a Firefox private window.

## Disk space

The VM's own Nix store is on `system.vdi` and cleans itself: `nix.gc` drops
generations older than 30 days, weekly. Everything below is about `/persist`.

### What is using it

```bash
codespace ls --size                       # per codespace, plus what no one codespace owns
sudo du -xh -d1 /persist | sort -h        # top-level split; -x stays on this disk
docker system df -v                       # images, containers, volumes, build cache

sudo nix run nixpkgs/nixos-26.05#ncdu -- -x /persist     # interactive, nothing installed
```

`codespace ls --size` charges each codespace only what it has to itself — its
container's writable layer, the image layers no other image has, volumes no
other container mounts, and its checkout — and lists the rest underneath:
shared volumes such as `dev-vm-nix-store`, shared base layers, unattached
volumes, build cache, `/persist/refs` and the shared code-server. Rows plus footer
add up to what is on disk, rather than counting a shared thing twice. `?` means
Docker did not report a figure. It is slow by nature: Docker measures a volume
by walking every file in it.

The usual suspects:

| Path | What | Cleaned automatically? |
|---|---|---|
| `/persist/docker` | images, containers, volumes, build cache | partly — the weekly prune skips tagged images, so every rebuild's image stays |
| `/persist/docker/volumes/dev-vm-nix-store` | the Nix store *inside* this repo's codespace | **never** — not the VM's store |
| `/persist/docker/volumes/dind-var-lib-docker-*` | each docker-in-docker codespace's own images | only by `codespace rm <name> --repo` |
| `/persist/codespace/code-server` | code-server, unpacked once per version and shared by every codespace (~680 MB each) | by `codespace gc` — versions no codespace uses, keeping the newest |
| `/persist/codespace/cache` | the old per-container tarball cache — nothing uses it any more | delete it: `rm -rf /persist/codespace/cache` |
| `/persist/repos`, `/persist/refs` | your checkouts | never |

### Freeing it, safest first

```bash
codespace list                   # what exists and how long it has been idle
codespace gc --dry-run           # what the 30-day retention would remove
codespace rm <name> --repo       # a codespace you are done with: checkout and volumes, after asking

docker builder prune             # build cache — always safe
docker image prune -a            # images no container uses, stopped codespaces included
```

`docker image prune -a` keeps every image a container still uses, so nothing
running or stopped breaks; the next rebuild downloads its base image again.

Inside the dev-vm codespace, `nix-collect-garbage -d` cleans its store volume —
often the largest single thing here, and nothing does it for you.

Unused code-server versions go with `codespace gc`. They are immutable, so a
plain `rm` is refused; `gc` lifts that for what it removes.

Avoid `docker volume prune -a`. Docker 29 prunes only anonymous volumes unless
given `-a`, and with it removes every named volume not attached to a container —
including the shared `dev-vm-nix-store` if that codespace happens not to exist
at the time. `codespace rm <name> --repo` is the targeted form.

### Growing `persist.vdi`

One GPT partition holding ext4, which grows while mounted. Nothing in the repo
changes: `disko-persist.nix` says `size = "100%"` and only applies on a first
install.

In VirtualBox, with the VM **powered off**:

1. **Back it up**: File → Tools → Media → right-click `persist.vdi` → Copy.
   This disk is the only thing you cannot rebuild.
2. Select `persist.vdi` there and set **Size**, e.g. 100 GB, then Apply. Only a
   dynamically allocated VDI can be resized, and snapshots complicate it —
   delete them first.

Then boot, and on the VM:

```bash
D=/dev/disk/by-path/pci-0000:00:1f.2-ata-2    # SATA port 1, as the config names it
lsblk "$D"            # the disk shows the new size; one partition, still the old size

sudo nix shell nixpkgs/nixos-26.05#gptfdisk -c sgdisk -e "$D"         # move GPT's backup header to the new end
sudo nix shell nixpkgs/nixos-26.05#cloud-utils -c growpart "$D" 1      # grow partition 1 into the free space
sudo resize2fs /dev/disk/by-label/persist                               # grow ext4 to fill it, mounted

df -h /persist
```

`nix shell … -c <command>`, not `nix run`: `nix run` starts a package's main
program and hands it everything after `--`, and `gptfdisk` declares none, so
it looks for `bin/gptfdisk` — which does not exist — and fails without running
`sgdisk` at all.

Check `lsblk` first: this assumes the single partition disko creates, numbered
1. By `by-path`, never `/dev/sdX`, for the reason in
[Why it is built this way](#why-it-is-built-this-way).

Expect `df` to show a little under the disk size — about 98G for 100 GB, the
rest being filesystem overhead — and Avail to fall a further 5% short of
Size minus Used: ext4 reserves that for root.

## Host memory

VirtualBox commits host RAM the first time the guest touches a page and does
not hand it back, and Linux fills idle RAM with page cache — so after a few
image builds the VM holds its whole allocation on Windows even when idle.
Dropping caches inside the guest does not help; the host never sees it.

- **Save the state instead of shutting down** — Close → *Save the machine
  state*. Every byte goes back to Windows at once, and starting it again
  resumes exactly there: codespaces still running, editors reconnect on reload,
  no `codespace up`. Costs a file the size of the VM's RAM.
- **Inflate the balloon** to lend some back while it runs. The guest additions
  are already enabled in `configuration.nix`; this is host-side and has no GUI:
  ```powershell
  VBoxManage controlvm <vm-name> guestmemoryballoon 4096   # 4 GB back to Windows
  VBoxManage controlvm <vm-name> guestmemoryballoon 0      # return it to the guest
  ```
  Manual, gone on the next VM start, and the guest really has that much less —
  a big build can run out of memory while it is inflated.
- **Give it less to begin with** — Settings → System → Base Memory caps what it
  can ever take. 6 GB is plenty if you rarely build large images.

Documented VirtualBox behaviour, not yet tried on this setup — check that the
balloon command works on your VirtualBox build before relying on it.

---

# How the pieces fit

## GitHub authentication

| | |
|---|---|
| **GitHub App** | Everything that authenticates: git over https and `gh`, on the VM (account-wide) and in codespaces (scoped). Tokens last 8 hours and are refreshed by the broker |
| **SSH key** | Signing. Registered on GitHub as a signing key only, unless another machine still authenticates with it |
| **PAT** | Only where the app cannot reach: an organisation that has not installed it. `GH_TOKEN` in that codespace's secrets, or `export GH_TOKEN=…` for one shell — below |
| **OAuth (`gh auth login`)** | Not used. Its token reaches everything you can, in every org, and cannot be narrowed |

The VM's git sends GitHub SSH URLs over https, and asks the token broker for a
password:

```
[url "https://github.com/"]
	insteadOf = git@github.com:
[credential "https://github.com"]
	helper = ""
	helper = /nix/store/…-git-credential-github-app
```

So a checkout cloned as `git@github.com:…` still pushes, and `codespace up
github.com/you/private-repo` clones with the app's token. Only repositories
the app is installed on are reachable — the app's own permissions are the
ceiling, on the VM as in codespaces. `gh repo create` needs Administration,
which the app does not have by default.

**How containers get credentials.** No SSH credential in containers at all.
Needs the GitHub App setup in [docs/GITHUB-APP.md](docs/GITHUB-APP.md) and one
`github-app-login` on the VM.

Containers get no agent and no key. git pushes over https with a token
scoped to the codespace's own repository, fetched from the VM's broker by a
credential helper on every push; `gh` is a shim that fetches a fresh one per
run; commits are signed on the VM. SSH remote URLs are rewritten to https in
the container, so a checkout cloned as `git@github.com:…` still pushes. A
compromised codespace can push to its own repository and nowhere else — as in
real Codespaces. A container created with an SSH credential, before
`GITHUB_AUTH=legacy` was removed, still has it, and `up` says so loudly:
`codespace rebuild` it.

As in Codespaces, the token is **read-only on a repository you cannot push
to**, and is **revoked** when its container goes — `codespace rm`, `rebuild`,
or the retention sweep — rather than left to lapse.

The token is in the environment as `GITHUB_TOKEN`, the name real Codespaces
uses: fetched fresh by every login shell, and by the shim for every `gh` run.
git never reads it — the credential helper asks the VM on each push — so only
a process already running for 8 hours can hold an expired one. `GH_TOKEN` is
yours: `export GH_TOKEN=<a PAT>` when you need more than the codespace's own
repository, and both `gh` and `git` use it — gh ranks `GH_TOKEN` first, and the
credential helper honours it. `unset GH_TOKEN` drops back to the scoped token.

**An owner without the app** — an organisation that will not install it — gets
no token, and `up` says so. The fallback is the one real Codespaces has: a
fine-grained PAT, limited to that owner's repositories, as `GH_TOKEN` in the
codespace's own secrets:

```bash
printf 'GH_TOKEN=github_pat_…\n' >> /persist/codespace/secrets/<name>
chmod 600 /persist/codespace/secrets/<name>
codespace up <name>      # rewrites the secrets; no rebuild
```

`GH_TOKEN`, never `GITHUB_TOKEN`: the launcher writes its scoped token over
that name and the credential helper never reads it, so a PAT there reaches
`gh` by luck and git not at all — `up` warns if it finds one. Real Codespaces
refuses secrets named `GITHUB_*` outright. Commits are still signed on the VM;
only what pushes them changes. Unlike the app's tokens, the PAT sits in the
container in plain text, as it would in Codespaces.

**GitLab.** The same helper answers for `https://gitlab.com` with
`GITLAB_TOKEN`, a GitLab PAT (`read_repository`, and `write_repository` to
push), put in the codespace's secrets like `GH_TOKEN`:

```bash
printf 'GITLAB_TOKEN=glpat-…\n' >> /persist/codespace/secrets/<name>
codespace up <name>
```

Then plain `git clone https://gitlab.com/<group>/<repo>.git` works inside the
codespace — for instance into an empty workspace from `codespace new` — with
the token in no URL and no `.git/config`. Without it, git prompts as usual.
gitlab.com only: no broker and no scoping, just your PAT, in the codespaces
whose secrets hold it. `codespace up https://gitlab.com/…` on the VM clones
with the VM's git, which has no GitLab token, so only public repositories work
that way. Real Codespaces has nothing like this; there, the same needs a
helper in your dotfiles.

A dotfiles repository given as a URL must then be public, since nothing in
the container can authenticate the clone; `DOTFILES_REPOSITORY=/persist/dotfiles`
needs no credential at all.

**Other repositories**, the way Codespaces grants them — in the codespace's
`devcontainer.json`, so the same file works there:

```jsonc
"customizations": {
  "codespaces": {
    "repositories": {
      "you/lib":   { "permissions": "read-all" },
      "you/infra": { "permissions": { "contents": "write", "pull_requests": "write" } },
      "you/this-repo": { "permissions": { "actions": "write" } }
    }
  }
}
```

- Only repositories of the **same owner** as the codespace's own, as in
  Codespaces; `you/*` means all of them. Permissions are `read-all`,
  `write-all`, or a map, capped at what the app was registered with —
  anything else is dropped with a note.
- Naming the codespace's own repository adds to its defaults, which are
  Codespaces' own (docs/GITHUB-APP.md §4.6); that is how a codespace that
  dispatches workflows asks for `actions` write.
- **Every new or widened request is shown at `up` and asks for a yes.** The
  container can edit its own `devcontainer.json`, so a request is not a grant.
  With no terminal to ask at — the retention sweep, a script — it is left out
  and `up` says so. Approvals are kept in `/persist/codespace/<name>/`.
- One token per permission set, not one for everything: the credential helper
  tells the broker which repository each push is for, and the `gh` shim which
  repository each command is about — from `-R`/`--repo`, `$GH_REPO`, a
  `gh api repos/<owner>/<name>` path, or the current directory's `origin`, as
  gh itself decides. `GITHUB_TOKEN` in the environment carries the codespace's
  own repository's token.

**Signing on the VM.** Commits and tags are signed by a service on the VM
(`modules/codespace-auth.nix`) with the same key, and only the signature comes
back: git in the container runs `/mnt/github/git-sign-codespace` as its
`gpg.ssh.program`, with `user.signingkey` set to the mounted *public* key. An
ssh-agent cannot tell signing from logging in, so a container holding a
forwarded agent could push to every repository you can; a signature from this
service is in git's own namespace and cannot be used to log in. If the VM's
agent is locked, the commit fails with "run ssh-auth on the VM".

**`gh` in containers.** On the VM the login lives in `~/.config/gh`, which is on
`/persist` — so it survives a reboot *and* a `system.vdi` wipe. Containers have
their own `$HOME` and inherit nothing, so the container gets `GITHUB_TOKEN`,
the variable real Codespaces sets: a token scoped to the codespace's
repository, refreshed by every login shell. `GH_TOKEN` is left unset, so
yours overrides it.
`CONTAINER_GH_TOKEN=0` in the launcher config turns it off.

> `gh` itself is not in most base images — add
> `ghcr.io/devcontainers/features/github-cli:1` to the devcontainer config.

## Dotfiles

Two layers, deliberately separate.

**VM layer** — `home/dev.nix`, via home-manager: git identity and signing, SSH
config, `gh`, bash aliases, tmux, direnv. Applied by `nixos-rebuild switch`.

**Container layer — none needed.** The launcher writes everything git needs
into each container's *system* config on every `up`:

| | Set by the launcher |
|---|---|
| name and email | `include.path` of `/mnt/git-ssh/identity` |
| signing | `gpg.format ssh`, `user.signingkey`, `commit.gpgsign`, `tag.gpgsign`, `allowedSignersFile`, signed on the VM |
| GitHub and GitLab over https | the credential helper, the `gh` shim, `GITHUB_TOKEN` |
| `init.defaultBranch` | `main` (git 2.x still defaults to `master`) |

**`AnimMouse/dotfiles-codespaces` is for GitHub Codespaces only** (its README,
2026-12-15): outside a Codespace its `install.sh` does nothing. Do not set it
as `DOTFILES_REPOSITORY` here. Its old signing setup could write
`commit.gpgsign = false` at the user level, which beats the system's `true`.

**Your own dotfiles still work**, for shell, aliases and editor preferences —
`DOTFILES_REPOSITORY`, as in setup step 4. They run after the launcher's
system config exists and can override it at the user level, so keep git
identity, signing and credentials out of them.

**On the VM: `DOTFILES_REPOSITORY=/persist/dotfiles`.** A path to a git
repository on the VM is snapshotted per codespace: at create, the launcher
clones the committed `HEAD` into `/persist/codespace/<name>/dotfiles.git` and
mounts that at `/mnt/dotfiles`, and the CLI clones from there.

A snapshot, not the repo itself mounted, and not a clone kept in
`/persist/refs`: `install.sh` runs on every create, and nothing can be mounted
read-only, so a shared copy would let one compromised codespace plant a script
that every later one runs. A codespace can change only its own snapshot. For
the same reason, never keep anything in `/persist/refs` that runs on its own —
every codespace can write there.

Uncommitted edits are not in the snapshot; commit, then `codespace new` or
`codespace rebuild`. A codespace keeps the snapshot it was created with.

**From a URL, only public repositories.** The dotfiles clone runs *inside* the
container and is the first thing to run there, before any credential exists. A
private repo over https fails with `could not read Username`, and `devcontainer
up` **still reports success** — a container with no dotfiles and no error. A
repository on the VM, above, needs no credential at all.

Store dot-files **undotted with an `install.sh`**. A repo of dot-prefixed files
with no install script gets auto-linked instead — but only where the base image
has no file of that name, so an image shipping its own `.gitconfig` silently
wins and your config just never applies.

## Choosing the devcontainer.json

`up`, `new` and `rebuild` take `--config`:

| `--config` | Uses |
|---|---|
| `repo` | the repo's own `.devcontainer/devcontainer.json` (or `.devcontainer.json`) |
| `template` | [`templates/devcontainer.json`](templates/devcontainer.json) — Ubuntu 26.04, gh, Node, Claude Code with its state on a volume, and `/workspaces/.persist`: the codespace's own directory outside the checkout, kept across rebuilds |
| `plain` | the base image and nothing else |
| a path | any devcontainer.json, e.g. `/persist/refs/devcontainer.json` |
| `auto` | forget an earlier choice |

```bash
codespace up github.com/USER/project                    # its own config, or the template if it has none
codespace up project --config plain                     # just the image
codespace rebuild project --config /persist/refs/devcontainer.json
```

With no `--config`, a repo with its own config uses it, and one without gets
the template. A choice you make sticks to that codespace until you change it or
pass `--config auto`, and it wins even over a repo's own config — useful for a
repo whose config is meant for somewhere else.

Anything but `repo` is copied to `/persist/codespace/<name>/devcontainer.json`
and passed as `--override-config`, so nothing is added to your checkout. That
copy is yours: edit it and `codespace rebuild`, and plain `up`s and `rebuild`s
leave it alone. Giving `--config` again rewrites it — `--config template` is
how a codespace picks up a newer template — keeping the old one as `.bak`.

Codespaces made before `--config` existed keep the file they had.

`plain` uses `mcr.microsoft.com/devcontainers/base:ubuntu26.04`, pinned rather
than the bare `:ubuntu` tag, which follows the newest Ubuntu. Change it in
`/persist/codespace/config`:

```bash
DEFAULT_IMAGE=mcr.microsoft.com/devcontainers/base:ubuntu-24.04
```

## What lives where

| Disk | Mount | On rebuild |
|---|---|---|
| `system.vdi` (40 GB) | `/` | Delete freely |
| `persist.vdi` (80 GB) | `/persist` | **Keep** |

```
/persist/dev-vm/         this repo, for the rebuild loop
/persist/repos/          project checkouts
/persist/refs/           reference checkouts, shared read/write with all containers
/persist/git/            the signing key, your identity, allowed_signers
/persist/ssh/            SSH host keys — machine identity, not yours
/persist/home/dev/       the dev user's home (/home/dev symlinks here)
/persist/docker/         images, volumes, containers
/persist/codespace/      per-codespace port + config, launcher config, secrets
/persist/code-server/    hub editor extensions and state
/persist/tls/            the editor CA, nginx's certificate, your browser's (root only)
```

`/persist` is `neededForBoot`, so a detached `persist.vdi` is a hard boot
failure by design rather than new state landing quietly on the disposable disk.

## Reinstalling — two disko targets

`disko --mode destroy,format,mount` is unconditional, so the disks are exposed
as two separate targets:

| Target | Formats | When |
|---|---|---|
| `#first-install` | **Both disks** | First install, or a deliberate clean slate |
| `#dev` | `system.vdi` only | Every reinstall |

`#first-install` mounts `/mnt/persist` for you; `#dev` does not, so the
reinstall path needs `sudo mount /dev/disk/by-label/persist /mnt/persist` before
`nixos-install`. Skipping it puts `/persist/home/dev` on the *system* disk, where
it is shadowed the moment the real disk mounts.

## Repo layout

```
flake.nix                       nixpkgs 26.05 + disko + home-manager
hosts/dev/
  configuration.nix             boot, network, sshd, users, nix
  disko.nix                     system.vdi  — SATA port 0
  disko-persist.nix             persist.vdi — SATA port 1, separate on purpose
modules/
  persist.nix                   /persist wiring, host keys, home
  docker.nix                    Docker, data-root on /persist, autoprune
  code-server.nix               hub editor, on a unix socket
  editor-proxy.nix              nginx with client certificates, and the CA
  codespace.nix                 launcher package + editor proxy unit
  vm-control.nix                read-only control socket for the flake's codespace
  codespace-auth.nix            commit signing on the VM, for codespaces
  home.nix                      home-manager wiring + git identity units
  tools.nix                     the `rebuild` and `ssh-auth` commands
home/dev.nix                    VM dotfiles: git, ssh, gh, bash, tmux
paths.nix                       where identity and key material live (paths only)
scripts/codespace               the launcher
scripts/rebuild                 rebuild [--pull] [--force]
scripts/ssh-auth                unlock the git key into the agent
scripts/editor-tls              make the CA and certificates, once
scripts/vm-control              VM side of the control socket
scripts/vm                      container side: `vm status`, `vm build`, …
scripts/git-sign-service        VM side of commit signing
scripts/git-sign-codespace      container side: git's signing program
scripts/github-app-login        authorise the GitHub App once
scripts/github-token-service    hands a codespace a token scoped to its repository
scripts/git-credential-codespace container side: git's credential helper
scripts/gh-codespace            container side: gh with a fresh token per run
scripts/codespace-kiosk.ps1     Windows Firefox kiosk launcher
templates/devcontainer.json     the default config for `--config template`
docs/BOOTSTRAP.md               full install walkthrough
docs/GITHUB-APP.md              plan: scoped GitHub credentials per codespace
docs/EDITOR-MTLS.md             editor access by client certificate: design and tests
CLAUDE.md                       design decisions and constraints
```

---

# Why it is built this way

The Windows host has Hyper-V, VBS, WSL2 and Windows Sandbox deliberately off, so
VirtualBox gets real VT-x and gaming performance is unaffected. **There is no Nix
on the host**, and that one fact drives most of the design:

- **Official ISO + disko + `nixos-install --flake`**, not a custom ISO or OVA —
  both need a Linux+Nix builder the host cannot provide.
- **Rebuilds run inside the VM**, never `--target-host`, for the same reason.
- **`@devcontainers/cli` + Docker**, not Coder — Coder's own recommended path is
  this CLI, and its added value is multi-user. Containers need no nested
  virtualisation.
- **`code-server` inside each container**, so language servers run on normal FHS
  userland and `nix-ld` is unnecessary. No Electron anywhere.
- **BIOS/GRUB, not UEFI.** UEFI offers this VM nothing it needs, and a
  headless VM gives no graceful exit from the EFI shell when a boot entry is
  lost. Revisited in CLAUDE.md §9.
- **Disks by SATA slot**, never `/dev/sdX` — the kernel assigns letters in probe
  order, differently on the ISO than on the installed system.
- **Distinct ports, not subdomain routing** — `*.localhost` resolution is
  inconsistent across platforms.
- **NAT bound to `127.0.0.1`, no host-only adapter.** `localhost` is a browser
  secure context; `http://192.168.56.x` is not, which breaks the Clipboard API
  and several code-server features.
- **Editors behind a client certificate, not a password.** A shared password
  sat in every container's environment and opened the hub, which is root on the
  VM. nginx now requires a certificate only your browser has, every editor
  listens on a unix socket so nginx is the only way in, and requests a browser
  marks cross-site are refused. `docs/EDITOR-MTLS.md` has the reasoning and
  what was tested.

The VM stays thin: no X11, no desktop, no toolchains. Those belong in containers,
which is also why NixOS's FHS incompatibility is a non-issue here.

Three things the devcontainer CLI cannot do, which the launcher fills in:
publishing a port (the editor's socket directory is mounted from the VM, where
nginx finds it by port),
installing code-server (no third-party feature resolves on ghcr, so the official
install script runs after every `up`), and stopping a container at all.

---

# Troubleshooting

| Symptom | Cause |
|---|---|
| **Turtle icon** in the VirtualBox status bar | Hyper-V leaked back; performance drops 2–5×. `bcdedit /set hypervisorlaunchtype off`, reboot Windows |
| Editor URL will not load | `codespace up` reports the editor itself. If it says the editor is up: `systemctl status nginx` on the VM, and check the URL is `https://` |
| `400 No required SSL certificate was sent` | This Firefox profile has no client certificate — setup step 5. Expected for any other profile |
| `403 Forbidden` from nginx, with the certificate imported | The request came from another site or another editor's port (Fetch Metadata). Open the editor's URL directly — typed, bookmarked, or the kiosk launcher |
| `502 Bad Gateway` | nginx is fine; no editor is on that port's socket. `codespace up <name>` |
| `up` says the container `predates editors behind nginx` | No socket mount, and mounts are fixed at create. `codespace shell <name>` still works; `codespace rebuild <name>` brings the editor back, keeping the checkout and volumes but nothing else in the container — copy out what you need first |
| After a VM reboot, `codespace up` says the editor is not answering and `codespace logs` shows nothing newer than the shutdown | The editor is not being restarted. Fixed — `up` probes the editor's socket instead of looking for its process, so a container that was stopped with the VM gets its editor started again |
| Terminal opens in `$HOME`, `git status` fails | Editor started without a folder. `codespace up <name>` replaces it |
| Dotfiles not applied, no error | The clone failed silently. Nothing in the container can authenticate it: use a public URL or `DOTFILES_REPOSITORY=/persist/dotfiles` |
| Commits are not signed | `cat ~/.config/git/local` in the container — no key found. `codespace rebuild <name>` |
| `codespace up` hangs at `Executing command ./install.sh...` | Something in the dotfiles install is waiting for input. The usual culprit is `ssh-keygen` on a passphrase-protected key: the tooling gives install.sh a tty, so it prompts and waits forever, and the prompt is usually swallowed. Ctrl-C, then `codespace rebuild <name>`. Keep every `ssh-keygen` in a dotfiles repo non-interactive with `-P ""` |
| `git push` in a codespace: "the VM gave no token" for an organisation's repository | The app is not installed on that owner. Install it, or put `GH_TOKEN=<a PAT>` in `/persist/codespace/secrets/<name>` and `codespace up <name>` |
| `git push` or `gh` on the VM: "the VM gave no token", or 403 | "has lapsed or was revoked": `github-app-login`. A 403 on one repository: the app is not installed on its owner (docs/GITHUB-APP.md §5), or the app lacks the permission — `gh repo create` needs Administration |
| Everywhere at once — the VM and every codespace: "the VM's GitHub App authorisation has lapsed or was revoked" | The app's authorisation was revoked, typically by sending one token, any codespace's, to GitHub's `/credentials/revoke` (its leaked-secret endpoint revokes the whole authorisation, every token made from it included). Run `github-app-login` on the VM; it also drops the broker's cached, dead tokens, so nothing needs restarting. For one leaked codespace token, `codespace rebuild <name>` revokes only that codespace's |
| `Failed to get blkid info (returned 512) for  on  ` | The disko step was skipped. `findmnt /mnt` must show a real mount |
| Boot hangs waiting for `/persist` | `persist.vdi` detached or on the wrong SATA port. Deliberately a hard stop |
| No Pylance / no official C/C++ extension | code-server uses Open VSX. Pick equivalents in `devcontainer.json` `customizations` |
| A codespace vanished after a week | `docker system prune` deletes stopped containers; the timer is filtered to `until=168h`. `codespace up` rebuilds it |

## Working on this repo

The flake checkout at `/persist/dev-vm` is itself a codespace:

```bash
codespace up /persist/dev-vm      # first time; afterwards: codespace up dev-vm
```

`.devcontainer/devcontainer.json` pulls in the official Nix feature, so the
container gets the toolchain and the VM keeps only what NixOS needs. The store
sits on a named volume so recreating the container does not re-download
nixpkgs. The workspace is the checkout the system rebuilds from, so verify in
the container and then `rebuild` on the VM — no push-and-pull round trip.

The container cannot apply: `nixos-rebuild switch` needs root on the VM.

### Asking the VM from the codespace

The codespace on this checkout gets a control socket at `/mnt/vm`, and `vm` on
its PATH:

```bash
vm status                  # running vs booted system, checkout, failed units
vm journal code-server     # also: vm unit <unit>; a fixed list of units
vm codespaces              # codespace list --size
vm leftovers               # anything removed features left on /persist, in config, in containers
vm build                   # build with the VM's store; diff against running
```

`vm leftovers` checks rather than assumes: files a removed feature left on
`/persist`, launcher settings no longer read, containers whose mounts predate
a change, the old editor password's journal. Names and dates only, never
contents, each with the command that clears it; it deletes nothing. Then it
lists anything on `/persist` the repo does not use at all — at the top level,
and inside the directories whose layout the repo defines (`git`,
`code-server`, `codespace`) — for you to look at. When a feature is removed,
its leftovers get a line in `cmd_leftovers` (`scripts/vm-control`); when one
adds a path to `/persist`, it goes in the in-use lists there.

`vm help` lists the rest. Nothing it offers changes the system — the codespace
can write the flake, so one that could also switch would be root on the VM.
Applying stays `rebuild`, on the VM.

Which codespaces get it is `VM_CONTROL` in `/persist/codespace/config`: unset,
only the one on `/persist/dev-vm`; a list of names, those; empty, none. Like any
mount, it arrives on create — `codespace rebuild <name>` after changing it.

## Checking a change without a VM

```bash
nix flake check
nix build .#nixosConfigurations.dev.config.system.build.toplevel --no-link
nix run github:nix-community/disko -- --mode destroy,format,mount --flake .#dev --dry-run
```

Read `CLAUDE.md` before changing anything structural — it records which
decisions are settled and why.
