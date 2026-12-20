# nix-workspace-framework

[![test](https://github.com/midden-lab/nix-workspace-framework/actions/workflows/test.yml/badge.svg)](https://github.com/midden-lab/nix-workspace-framework/actions/workflows/test.yml)

Declarative, per-project development environments using Nix flakes, direnv, and zsh. Each project gets a reproducible devShell that auto-activates on `cd`, with pinned tool versions, team-shareable aliases, and a clean separation between shared infrastructure, project tooling, and personal settings.

The framework is intentionally small: one Nix function (`mkWorkspaceShell`), one zsh integration file (`hooks.zsh`), and a set of conventions. Your actual environments live in a **private workspace repo** that consumes this framework as a flake input — your project definitions, env vars, and aliases never need to be public.

## Purpose and isolation model

The goal is that a machine carries almost no environment configuration of its own. Everything a project needs lives in one place, the private workspace repo, under version control. The machine only needs a short, fixed setup to reach it.

Each project gets a **semi-isolated** environment. It is isolated at the level of tools and shell state, not as a security boundary:

| Isolated per project | Shared across projects and the machine |
| --- | --- |
| `PATH` entries for the devShell's packages, at the versions pinned in `flake.lock` | `$HOME` and everything in it: dotfiles, caches, credential stores |
| Environment variables from the devShell's `env` and the project envrc, unloaded when you leave | The Nix store, which is world-readable on multi-user installs |
| Aliases and functions from the project's `*.zsh` extras, removed when you leave or switch | Your own zsh configuration and anything it puts on `PATH` |
| The prompt marker and banner | Tools installed outside Nix, and the Nix profile's machine-wide tools |

Processes started inside a project can still read and write anything your user can. Tools that keep per-user state (cloud CLIs, AI coding agents, Kubernetes) are isolated only if the envrc points them at a per-project config location, for example `KUBECONFIG="$WS_PROJECT_ROOT/.kube/config"` or a tool's config-dir variable. That pattern is the workspace's job; the framework provides the envrc hook for it.

### The device contract

A machine needs exactly these steps ([Quick start](#quick-start) walks through 2 to 4):

1. Nix with flakes, and Nix's shell loader active. The installer adds the loader to `/etc/zshrc`; a macOS update can remove it, and hooks.zsh warns when `direnv` is then missing from `PATH`. Add the loader to `~/.zshrc`, above the hooks line, if that happens.
2. direnv and nix-direnv in the Nix profile, and `~/.config/direnv/direnvrc` sourcing nix-direnv.
3. One `source <workspace>/hooks.zsh` line in `~/.zshrc`.
4. A one-line `.envrc` shim per project repo.

Anything else a workspace needs on the machine should be declared in the workspace repo and installed from it, for example machine-wide tools exposed as the workspace flake's `packages` and added to the Nix profile from it. A workspace that adds machine state beyond these steps should list every such item in its own README, so a new machine can be rebuilt from the repo and that list alone.

Keep one source per tool. A second copy of a devShell tool installed outside Nix (by a system package manager, say) can shadow the devShell's copy whenever a shell init file prepends its directory after direnv has run (see [Known limitations](#known-limitations)).

## Quick start

```bash
# 1. Wire nix-direnv into direnv — easy to skip, and skipping it has no hard
#    failure to signal the gap: direnv just falls back to its slower,
#    uncached built-in `use flake` support.
mkdir -p ~/.config/direnv
echo 'source $HOME/.nix-profile/share/nix-direnv/direnvrc' >> ~/.config/direnv/direnvrc

# 2. Scaffold your private workspace repo
mkdir ~/workspace/my-workspaces && cd ~/workspace/my-workspaces
nix flake init -t github:midden-lab/nix-workspace-framework#workspace
git init && git add .

# 3. Materialize hooks.zsh from the pinned framework, then commit
nix run .#sync-hooks
git add hooks.zsh flake.lock && git commit -m "Init workspace repo"

# 4. Wire up zsh (after your oh-my-zsh/prompt setup in ~/.zshrc)
#    source ~/workspace/my-workspaces/hooks.zsh

# 5. Point a project repo at the example environment
cd ~/src/some-project
echo 'source_env ~/workspace/my-workspaces/example/envrc' > .envrc
direnv allow

# 6. cd in — the environment activates, the banner prints once per project per shell session
```

Prerequisites: Nix with `experimental-features = nix-command flakes`, [direnv](https://direnv.net) + [nix-direnv](https://github.com/nix-community/nix-direnv), zsh.

## Architecture

```
this repo (public)
├── flake.nix                      lib.mkWorkspaceShell + lib.mkSyncHooksApp + templates.workspace
├── hooks.zsh                      canonical zsh integration (single hand-edited copy)
├── lib/mk-workspace-shell.nix     the shell builder
└── templates/workspace/           starter for your private workspace repo
                                   (includes a CLAUDE.md so Claude Code can help
                                   you set up and maintain your workspace)

your workspace repo (private)
├── flake.nix                      devShell per project; framework as flake input
├── flake.lock                     pins nixpkgs AND this framework
├── common.nix                     packages shared by all your projects
├── hooks.zsh                      GENERATED from the framework via `nix run .#sync-hooks`
└── <project>/
    ├── shell.nix                  declarative mkWorkspaceShell call
    ├── envrc                      direnv logic (use flake, exports)
    ├── *.zsh                      team-shareable aliases and functions (optional;
    │                              every *.zsh here is sourced, e.g. extras.zsh)
    └── README.md

your project repos (anywhere)
└── .envrc                         one line: source_env <workspace>/<project>/envrc
```

## How activation works

**direnv path (primary):** `cd` into a project repo → the one-line `.envrc` shim `source_env`s your workspace repo's project envrc → `use flake "$NIX_WORKSPACE_ROOT#<attr>"` loads the devShell (cached by nix-direnv, near-instant after first load) → `hooks.zsh` sources the project's `*.zsh` extras and prints the version banner (once per session per project). Extras re-source whenever you enter a project or edit their files, and edits apply on the next prompt, so they must be idempotent: aliases and function definitions only, no one-shot side effects. The aliases and functions a project's extras create are removed when you switch to another project or leave, so the project you're in is always authoritative. Leaving the directory unloads the env; run `versions` anytime to reprint the banner.

**Trust:** `direnv allow` on a project's one-line shim trusts what it sources, which is your whole workspace repo. Later changes there (the envrc, the devShell, the `*.zsh` extras) take effect after a pull without a new `direnv allow`, so treat write access to the workspace repo accordingly.

**Manual fallback:** `nix develop <workspace>#<attr> -c zsh` starts zsh inside the devShell. Your zsh config loads hooks.zsh as usual, and the devShell exports `WS_ZSH_DIR` pointing at a store copy of the project directory, so the extras load and the banner prints once. A plain `nix develop` gives bash with the packages and no extras.

## Anatomy of a project envrc

Each project's envrc in your workspace repo follows the same five-line skeleton (see `templates/workspace/example/envrc`):

```bash
export WS_PROJECT_ROOT="$OLDPWD"

export NIX_WORKSPACE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

use flake "$NIX_WORKSPACE_ROOT#myproject"

export WS_ZSH_DIR="$NIX_WORKSPACE_ROOT/myproject"
export KUBECONFIG="$WS_PROJECT_ROOT/.kube/config"   # dynamic exports

personal="$HOME/.config/nix-workspace/$(basename "$NIX_WORKSPACE_ROOT")/myproject.envrc"
watch_file "$personal"
source_env_if_exists "$personal"                    # personal values, last
```

Line by line:

1. **`WS_PROJECT_ROOT="$OLDPWD"` — first, always.** direnv evaluates the shim `.envrc` in the project repo, then `source_env` pushd's into this file's directory — so here, `$PWD` is the *workspace* project dir, not the project repo. `$OLDPWD` still holds the project repo at this moment; capture it before anything else changes directories. Every project-anchored export hangs off it.
2. **`NIX_WORKSPACE_ROOT` self-location, always.** Derived from this file's own path, never taken from the environment: a value inherited from another workspace's hooks.zsh would otherwise point this project at the wrong flake. The workspace path stays hardcoded in exactly one place: the project shim.
3. **`use flake`** loads the devShell (cached by nix-direnv).
4. **`WS_ZSH_DIR`** tells hooks.zsh where to find this project's `*.zsh` extras.
5. **Dynamic exports**, anchored to `$WS_PROJECT_ROOT`. Static vars belong in shell.nix's `env` argument instead; never export `NIX_SHELL_NAME` here — the devShell sets it. Gitignore any project-local directory you point at (e.g. `.kube/`).
6. **Personal file**, optional and outside the repo, for values that must never be committed (accounts, hosts). `watch_file` makes one created later load without `direnv reload`.

## Nested project repos and `.envrc.local`

direnv trusts each `.envrc` by its own path and content, so a nested `.envrc` in a project subdirectory is blocked until you `direnv allow` it, even when the parent is allowed. Read it first: `direnv allow` runs arbitrary shell.

For a personal override in a checked-in `.envrc`, end it with `source_env_if_exists .envrc.local` and gitignore `.envrc.local` (see direnv's [stdlib](https://direnv.net/man/direnv-stdlib.1.html)). A file loaded this way is not checked by direnv's security framework, and gitignore does not stop someone committing it: after a pull, `git ls-files .envrc.local` should print nothing.

## The stable API

`mkWorkspaceShell` is called in two stages:

```nix
mkWorkspaceShell = framework.lib.mkWorkspaceShell { inherit pkgs common; };
# common = { packages = [ ... ]; }

mkWorkspaceShell {
  name = "myproject";          # becomes $NIX_SHELL_NAME (prompt marker key)
  zdotdir = ./.;               # project dir; its *.zsh extras load on the manual path
  greeting = "🚀 ...";         # banner headline
  packages = with pkgs; [ ];   # project-specific packages
  env = { };                   # static env vars (strings/bools/ints only — passed through
                               #   mkDerivation's own `env`, so any collision with a real
                               #   derivation attribute throws: name, shellHook,
                               #   NIX_SHELL_NAME, NIX_WS_FRAMEWORK_HOOKS, WS_ZSH_DIR)
  versionChecks = [            # rendered by the generated `versions` command
    { label = "Git:      "; command = "git --version"; }
  ];
}
```

The devShell ↔ hooks.zsh contract: the shell provides `NIX_SHELL_NAME` (drives the prompt marker), a `versions` executable (the banner), and a default `WS_ZSH_DIR` (the store copy of `zdotdir`, used on the manual path); the envrc exports `WS_ZSH_DIR` with the live path (where hooks.zsh finds `*.zsh` extras to source).

## Conventions that make this work

- **Flake source = git tree**: `git add` new files before `nix develop`/`use flake` can see them
- **Env var placement**: static vars → `env` argument; dynamic/project-anchored vars → the envrc (which captures the project repo root as `WS_PROJECT_ROOT` from `$OLDPWD` — inside a `source_env`'d file, `$PWD` is the envrc's own directory, not the project)
- **Secrets and personal config** (accounts, tokens, hostnames) stay in `$HOME` files, never in the workspace repo; `extras.zsh` should be team-shareable. This is mechanical, not just hygiene: evaluating the flake copies every tracked file of the workspace repo into the Nix store, which is **world-readable on multi-user Nix installs** — any committed file becomes readable by every local user once a shell evaluates. Use the envrc's personal file for such values
- **devShell attr names can't contain dots**: directory `my.project` → attr `my-project`
- **hooks.zsh is generated, not hand-edited**: the canonical copy lives in this repo; your workspace holds a byte-identical copy (it must exist at a stable path for `~/.zshrc`, and it self-locates your repo). `nix run .#sync-hooks` regenerates it from the rev pinned in your `flake.lock`, so hooks and library never skew. Every devShell also exports `NIX_WS_FRAMEWORK_HOOKS` (the canonical file at the locked rev), and hooks.zsh warns once per project per shell session if your copy differs — so you'll know when an update touched the hooks

## Updating

```bash
nix flake update framework    # in your workspace repo — bumps the pinned framework
nix run .#sync-hooks          # regenerate hooks.zsh from the new pin (commit it)
direnv reload                 # in a project — refresh the nix-direnv cache
exec zsh                      # pick up the refreshed hooks in your current terminal
```

## Known limitations

- **The prompt marker works best with a static `PROMPT`.** hooks.zsh inserts the marker (`nix-shell ❄︎` before `%c` for themes like robbyrussell, a prepended `❄︎ <name>` otherwise) and keeps later changes to `PROMPT`, such as a virtualenv prefix. Themes that rebuild `PROMPT` on every precmd — powerlevel10k, some starship setups — can race the marker depending on hook order. A p10k segment driven by `$NIX_SHELL_NAME` is the native alternative for those setups.
- **Only the first `%c` gets the marker.** A theme with multiple `%c` occurrences sees the insertion once.
- **Unload covers only what extras created.** Aliases (regular, global, suffix) and functions that a project's extras define are removed when you switch or leave. A name that already existed, for example from your own zsh config, is left alone even if extras redefined it, and such a pre-existing alias can still break a same-named function in extras. Variables set in extras need `typeset -g` (they are sourced inside a function) and are not unloaded.
- **Isolation is not a sandbox.** Project shells change tools and shell state; they do not restrict what a process can read or write. See [Purpose and isolation model](#purpose-and-isolation-model).
- **`PATH` order is only as good as your shell init.** direnv puts the devShell's packages first when it loads. A shell started from inside a project inherits that `PATH`, but if its init files prepend another directory (a package manager's shellenv, a hand-added `PATH` line), tools in that directory win over the devShell's copies. Keep one source per tool, or keep such lines out of interactive init.
- **`SHELL` stays bash on the manual path.** Under `nix develop ... -c zsh`, `SHELL` is nix's bash, so tmux, editor terminals and `:sh` start bash. Use `nix develop .#<attr> -c env SHELL="$(command -v zsh)" zsh` if that matters.

## Testing

`make test` runs everything CI runs: `make check` (the pure suite below) and `make integration` (`tests/integration.sh` — template onboarding and a direnv end-to-end test, which need a real Nix daemon).

`nix flake check` runs the regression suite (`tests/checks.nix`): API-contract tests for `mkWorkspaceShell`, behavioral tests for hooks.zsh in headless zsh (prompt marker, extras sourcing, drift alert), banner rendering, and syntax checks. The flake's `nixpkgs` input exists only for these checks; the library always takes `pkgs` from your flake, and the workspace template sets `framework.inputs.nixpkgs.follows = "nixpkgs"` to keep a single nixpkgs in your lock.

## License

MIT — see [LICENSE](LICENSE).
