#!/usr/bin/env bash
# Impure integration tests: the template onboarding path a new user takes,
# plus an optional direnv end-to-end test. These need a real Nix daemon
# (nix flake init, nested nix develop), so they can't live in `checks` —
# see tests/checks.nix for the pure regression suite.
#
# Run from anywhere: ./tests/integration.sh
# The scaffolded workspace consumes THIS clone (framework.url is rewritten
# to path:<clone>), so the test covers your working tree, not origin/main.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)   # resolve symlinks (macOS /var/folders) — direnv allows by real path
trap 'rm -rf "$tmp"' EXIT

log()  { printf '\n== %s\n' "$*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

log "template onboarding"
cd "$tmp"
nix flake init -t "path:$repo#workspace"
[ ! -e hooks.zsh ] || fail "template must not ship a hooks.zsh (sync-hooks materializes it)"
sed -i.orig "s|github:midden-lab/nix-workspace-framework|path:$repo|" flake.nix
rm flake.nix.orig
git init -q
git add -A

log "sync-hooks materializes a byte-identical hooks.zsh"
nix run .#sync-hooks
cmp "$repo/hooks.zsh" hooks.zsh || fail "synced hooks.zsh differs from the canonical copy"
git add hooks.zsh

log "sync-hooks shows the diff over a locally edited copy, then installs"
printf '# local edit\n' >> hooks.zsh
out=$(nix run .#sync-hooks)
grep -qxF -- '-# local edit' <<<"$out" || fail "sync-hooks did not show the diff: $out"
cmp "$repo/hooks.zsh" hooks.zsh || fail "sync-hooks did not install after showing the diff"

log "scaffold evaluates on every listed system"
# Lock the scaffold's nixpkgs to the framework's own locked rev so this
# check is deterministic, then evaluate (no builds) for all systems.
rev=$(sed -n '/"nixpkgs": {/,/"rev"/s/.*"rev": "\([0-9a-f]*\)".*/\1/p' "$repo/flake.lock" | head -1)
[ -n "$rev" ] || fail "could not read the framework's locked nixpkgs rev"
nix flake lock --override-input nixpkgs "github:NixOS/nixpkgs/$rev"
nix flake check --all-systems --no-build

log "example devShell: banner, NIX_SHELL_NAME, canonical hooks export"
out=$(nix develop .#example --command versions)
grep -F "Example Environment Loaded" <<<"$out" >/dev/null \
  || fail "versions banner missing greeting: $out"
name=$(nix develop .#example --command sh -c 'echo "$NIX_SHELL_NAME"')
[ "$name" = "example" ] || fail "NIX_SHELL_NAME: expected 'example', got '$name'"
nix develop .#example --command sh -c 'cmp -s "$NIX_WS_FRAMEWORK_HOOKS" '"$repo/hooks.zsh" \
  || fail "NIX_WS_FRAMEWORK_HOOKS does not match the canonical hooks.zsh"
nix develop .#example --command sh -c 'test -f "$WS_ZSH_DIR/extras.zsh"' \
  || fail "WS_ZSH_DIR from the devShell does not hold the project extras"

log "direnv end-to-end"
if command -v direnv >/dev/null; then
  proj="$tmp-proj"
  mkdir -p "$proj"
  trap 'rm -rf "$tmp" "$proj"' EXIT
  echo "source_env $tmp/example/envrc" > "$proj/.envrc"
  direnv allow "$proj/.envrc"
  vars=$(direnv exec "$proj" sh -c 'echo "$NIX_SHELL_NAME|$WS_PROJECT_ROOT|$WS_ZSH_DIR"')
  [ "$vars" = "example|$proj|$tmp/example" ] \
    || fail "direnv env: expected 'example|$proj|$tmp/example', got '$vars'"
  # A NIX_WORKSPACE_ROOT inherited from another workspace must not win.
  vars=$(NIX_WORKSPACE_ROOT=/nonexistent/other-ws direnv exec "$proj" sh -c 'echo "$NIX_WORKSPACE_ROOT|$WS_ZSH_DIR"')
  [ "$vars" = "$tmp|$tmp/example" ] \
    || fail "inherited NIX_WORKSPACE_ROOT won: expected '$tmp|$tmp/example', got '$vars'"
else
  echo "   direnv not on PATH — skipped"
fi

log "integration: all tests passed"
