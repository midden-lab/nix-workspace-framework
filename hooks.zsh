# Workspace zsh hooks — source this from ~/.zshrc:
#   source ~/path/to/your-workspace/hooks.zsh
#
# Canonical copy: nix-workspace-framework/hooks.zsh. Workspace repos hold
# byte-identical generated copies — refresh with `nix run .#sync-hooks`,
# never hand-edit a workspace copy.
#
# Initializes direnv and adds hooks for the Nix prompt marker, workspace
# extras sourcing, and the once-per-session version banner.

# Workspace root, derived from this file's own location, so the repo
# path is defined in exactly one place (the source line in ~/.zshrc).
export NIX_WORKSPACE_ROOT="${${(%):-%N}:A:h}"

autoload -Uz add-zsh-hook

# --- direnv ---
# Registered before our precmd hook so WS_ZSH_DIR is already exported
# when _direnv_ws_extras runs. Guarded: a missing direnv usually means
# the Nix PATH loader vanished from shell init (macOS updates restore
# the stock /etc/zshrc), and a raw command-not-found here is cryptic.
if (( $+commands[direnv] )); then
  eval "$(direnv hook zsh)"
else
  print -ru2 -- "hooks.zsh: direnv not on PATH — workspace environments will not activate. Is the Nix loader in your shell init? (macOS updates can remove it from /etc/zshrc)"
fi

# Nix prompt marker, shown when a Nix env is active. Themes whose PROMPT
# contains %c (e.g. robbyrussell) get "nix-shell ❄ " inserted before the
# directory name; themes without %c (e.g. agnoster, powerline styles) get
# a "❄ <name>" marker prepended instead.
#
# The hook remembers the PROMPT it last set. If PROMPT differs at the next
# render, something else changed it (a venv prefix, a theme switch): that
# value, minus any marker this hook inserted, becomes the new base. So
# later changes are kept rather than overwritten by a frozen copy, and the
# marker never accumulates.
#
# The snowflake carries VS15 (U+FE0E, text presentation): some terminals
# (e.g. Ghostty) otherwise render bare U+2744 emoji-wide while zsh counts
# it as one column, and the width mismatch breaks the prompt line on
# redraw.
_nix_marker_char=$'❄︎'
# typeset -g keeps both across a re-source inside a project.
typeset -g _nix_base_prompt=${_nix_base_prompt-} _nix_last_prompt=${_nix_last_prompt-}

# $1 without any marker this hook inserts, in REPLY. Matches by pattern,
# not by the current project name: a venv may restore a PROMPT saved
# while another project was active.
_nix_strip_marker() {
  local p=$1 pre="%B%F{cyan}${_nix_marker_char} "
  p=${p//"nix-shell ${_nix_marker_char} %c"/%c}
  while [[ $p == "$pre"*"%f%b "* ]]; do
    p=${p#"$pre"*"%f%b "}
  done
  REPLY=$p
}

_nix_direnv_prompt() {
  setopt localoptions unset   # i.e. not nounset
  local REPLY
  if [[ "$PROMPT" != "$_nix_last_prompt" ]]; then
    _nix_strip_marker "$PROMPT"
    _nix_base_prompt=$REPLY
  fi
  if [[ -n "$NIX_SHELL_NAME" ]]; then
    if [[ "$_nix_base_prompt" == *%c* ]]; then
      PROMPT="${_nix_base_prompt/\%c/nix-shell ${_nix_marker_char} %c}"
    else
      PROMPT="%B%F{cyan}${_nix_marker_char} ${NIX_SHELL_NAME}%f%b ${_nix_base_prompt}"
    fi
  else
    PROMPT="$_nix_base_prompt"
  fi
  _nix_last_prompt=$PROMPT
}
add-zsh-hook precmd _nix_direnv_prompt

# Source workspace extras (aliases, functions) and print the version
# banner. Extras re-source whenever you enter a project (including
# re-entry and A→B→A hops) or their files change, so the project you're
# in is always authoritative and edits apply on the next prompt — they
# must therefore be idempotent (aliases/functions only, no one-shot side
# effects). The banner and drift alert stay once per session per
# workspace. precmd rather than chpwd so it also fires when a terminal
# opens directly inside a project directory. direnv can only export env
# vars, so aliases/functions need this side-channel keyed on WS_ZSH_DIR.
zmodload -F zsh/stat b:zstat 2>/dev/null

typeset -gA _ws_banner_shown
typeset -g _ws_extras_dir="" _ws_extras_sig=""
# Names the current project's extras created (aliases of each kind and
# functions), so they can be removed when you switch or leave projects.
# Kept across a re-source of this file.
typeset -ga _ws_def_aliases _ws_def_galiases _ws_def_saliases _ws_def_functions

# Remove what the last-sourced extras defined. Only names they created
# are tracked; a name that already existed (e.g. from ~/.zshrc) and was
# redefined by extras is left alone.
_ws_unload_extras() {
  (( $#_ws_def_aliases ))   && unalias -- $_ws_def_aliases 2>/dev/null
  (( $#_ws_def_galiases ))  && unalias -- $_ws_def_galiases 2>/dev/null
  (( $#_ws_def_saliases ))  && unalias -s -- $_ws_def_saliases 2>/dev/null
  (( $#_ws_def_functions )) && unfunction -- $_ws_def_functions 2>/dev/null
  _ws_def_aliases=() _ws_def_galiases=() _ws_def_saliases=() _ws_def_functions=()
}

# mtime+size signature of "$1"/*.zsh in REPLY, so edits re-source on the
# next prompt. Degrades gracefully if zsh/stat is unavailable: signature
# stays constant and only entry/re-entry triggers re-sourcing.
_ws_extras_signature() {
  local f out=""
  local -a a
  for f in "$1"/*.zsh(N); do
    out+="$f"
    zstat -A a +mtime -- "$f" 2>/dev/null && out+=":$a[1]"
    zstat -A a +size  -- "$f" 2>/dev/null && out+=":$a[1]"
    out+=";"
  done
  REPLY="$out"
}

# ${var-} forms keep this hook safe under `setopt nounset` without
# localoptions, which would also revert options set by sourced extras.
_direnv_ws_extras() {
  if [[ -z "${WS_ZSH_DIR-}" || ! -d "${WS_ZSH_DIR-}" ]]; then
    if [[ -n "$_ws_extras_dir" ]]; then
      _ws_unload_extras   # left the project: drop its definitions
      _ws_extras_dir=""   # next entry re-sources
    fi
    return 0
  fi
  local REPLY sig
  _ws_extras_signature "$WS_ZSH_DIR"; sig="$REPLY"
  if [[ "$WS_ZSH_DIR" != "$_ws_extras_dir" || "$sig" != "$_ws_extras_sig" ]]; then
    _ws_extras_dir="$WS_ZSH_DIR"
    _ws_extras_sig="$sig"
    # Drop the previous project's (or this file's previous) definitions
    # first, so e.g. an old alias cannot break a same-named function here.
    _ws_unload_extras
    local -a _ws_a0 _ws_g0 _ws_s0 _ws_f0 _ws_a1 _ws_g1 _ws_s1 _ws_f1
    _ws_a0=(${(k)aliases}) _ws_g0=(${(k)galiases})
    _ws_s0=(${(k)saliases}) _ws_f0=(${(k)functions})
    local f
    for f in "$WS_ZSH_DIR"/*.zsh(N); do
      source "$f"
    done
    _ws_a1=(${(k)aliases}) _ws_g1=(${(k)galiases})
    _ws_s1=(${(k)saliases}) _ws_f1=(${(k)functions})
    _ws_def_aliases=(${_ws_a1:|_ws_a0}) _ws_def_galiases=(${_ws_g1:|_ws_g0})
    _ws_def_saliases=(${_ws_s1:|_ws_s0}) _ws_def_functions=(${_ws_f1:|_ws_f0})
  fi

  [[ -n "${_ws_banner_shown[$WS_ZSH_DIR]-}" ]] && return 0
  _ws_banner_shown[$WS_ZSH_DIR]=1
  (( $+commands[versions] )) && versions

  # Drift alert: the devShell exports the store path of the framework's
  # canonical hooks.zsh at the locked rev (NIX_WS_FRAMEWORK_HOOKS); warn
  # once per session when this workspace's copy differs.
  if [[ -n "${NIX_WS_FRAMEWORK_HOOKS-}" && -r "${NIX_WS_FRAMEWORK_HOOKS-}" \
        && -r "$NIX_WORKSPACE_ROOT/hooks.zsh" ]] \
     && ! cmp -s "$NIX_WS_FRAMEWORK_HOOKS" "$NIX_WORKSPACE_ROOT/hooks.zsh"; then
    print -ru2 -- "hooks.zsh differs from the pinned framework — run: (cd \"$NIX_WORKSPACE_ROOT\" && nix run .#sync-hooks)"
  fi
}
add-zsh-hook precmd _direnv_ws_extras
