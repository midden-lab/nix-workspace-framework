# Builds a workspace devShell: shared packages + project packages, a
# generated `versions` banner script, and the env hooks.zsh reads.
#
# Called from a consumer flake:
#   mkWorkspaceShell = framework.lib.mkWorkspaceShell { inherit pkgs common; };
#
# Stable API: { name, zdotdir, greeting, packages ? [], env ? {}, versionChecks ? [] }
{ pkgs, common }:

{ name
, zdotdir            # path — the project dir; its *.zsh extras load on the manual path
, greeting
, packages ? [ ]
, env ? { }          # static env vars (e.g. TF_IN_AUTOMATION)
, versionChecks ? [ ]  # [ { label; command; } ] rendered by `versions`
}:

let
  inherit (pkgs) lib;

  # greeting and labels are data — escape them so quotes and $(...) render
  # literally. Each check's `command` is intentionally code and stays raw.
  versions = pkgs.writeShellScriptBin "versions" ''
    echo ${lib.escapeShellArg greeting}
    echo "--------------------------------------------------------"
    echo "🤖 Tool Versions:"
    ${lib.concatMapStrings
      (c: "echo ${lib.escapeShellArg "  ${c.label}"}\" $(${c.command})\"\n")
      versionChecks}
    echo "--------------------------------------------------------"
  '';
in

pkgs.mkShell {
  packages = common.packages ++ packages ++ [ versions ];

  NIX_SHELL_NAME = name;

  # Store path of the framework's canonical hooks.zsh at the locked rev.
  # hooks.zsh compares itself against this for the once-per-session
  # drift alert ("run nix run .#sync-hooks").
  NIX_WS_FRAMEWORK_HOOKS = "${../hooks.zsh}";

  # Where hooks.zsh finds this project's *.zsh extras. The envrc exports
  # the live workspace path after `use flake`, overriding this; on the
  # manual path (`nix develop .#x -c zsh`) this store copy is used. No
  # shellHook: the banner and extras come from hooks.zsh on both paths.
  WS_ZSH_DIR = "${zdotdir}";

  # Static user env vars, passed through mkDerivation's own `env`
  # argument (not merged into the top-level attrset), so a name collision
  # with any derivation attribute (NIX_SHELL_NAME, WS_ZSH_DIR, shellHook,
  # name, ...) throws instead of silently overriding it. Values must be
  # strings/bools/ints/derivations — mkDerivation enforces this too.
  inherit env;
}
