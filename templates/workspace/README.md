# workspace

Private, per-project development environments built on [nix-workspace-framework](https://github.com/midden-lab/nix-workspace-framework).

Each directory here defines one project's devShell. Project repos contain only a one-line `.envrc` shim pointing back at this repo — all environment logic lives here.

Each project shell is semi-isolated: its tools, env vars, aliases and functions switch on when you `cd` in and off when you leave; `$HOME`, credentials and anything installed outside Nix stay shared. The machine needs only the setup below; everything else is declared in this repo.

## Setup (new machine)

1. Nix with `experimental-features = nix-command flakes`; direnv + nix-direnv
2. If `hooks.zsh` doesn't exist yet (fresh scaffold): `git add . && nix run .#sync-hooks`, then commit `hooks.zsh` and the `flake.lock` it creates
3. Add to `~/.zshrc` (after your prompt/oh-my-zsh setup): `source <this repo>/hooks.zsh`
4. Per project repo: `echo 'source_env <this repo>/<project>/envrc' > .envrc && direnv allow`

Machine state beyond these steps (tools in the Nix profile, links, dotfile lines): list each item here, with the command that creates it, so a new machine can be rebuilt from this repo and this list.

## Adding a project

Copy `example/`, follow its README, register the devShell in `flake.nix`, and `git add` everything — flakes only see tracked files.

## Updating

Using `make`:

```bash
make update              # update all inputs and validate
make update-framework    # update framework input, re-sync hooks.zsh, and validate
direnv reload            # refresh an active project's cache
```

Or manually:

```bash
nix flake update framework   # bump the framework library
nix run .#sync-hooks         # regenerate hooks.zsh from the new pin (commit it)
nix flake update nixpkgs     # bump pinned tool versions
direnv reload                # refresh an active project's cache
```

`hooks.zsh` is generated — never hand-edit it. Project shells warn once per project per shell session if it drifts from the pinned framework.

See the framework repo's README for the full architecture and conventions.
