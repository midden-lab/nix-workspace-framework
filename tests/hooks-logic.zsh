# Regression tests for hooks.zsh logic. Run by the hooks-zsh-logic check
# (tests/checks.nix) in headless zsh (`zsh -f`), which provides:
#   CANONICAL — store path of the canonical hooks.zsh
#   PATH      — includes a mock `direnv` that emits no hook code

fail() { print -ru2 -- "FAIL: $1"; exit 1 }

ws=$TMPDIR/ws proja=$TMPDIR/proja projb=$TMPDIR/projb projc=$TMPDIR/projc
mkdir -p $ws $proja $projb $projc
cp $CANONICAL $ws/hooks.zsh
chmod u+w $ws/hooks.zsh
print -r -- '_extras_count=$(( ${_extras_count:-0} + 1 )); _owner=A' > $proja/a.zsh
print -r -- '_owner=B' > $projb/b.zsh
print -r -- '_extras_c=1' > $projc/c.zsh

source $ws/hooks.zsh
[[ $NIX_WORKSPACE_ROOT == ${ws:A} ]] || fail "self-location: got $NIX_WORKSPACE_ROOT"

# --- prompt marker: theme with %c (robbyrussell style) ---
base='%{f%}%c > '
PROMPT=$base
_nix_base_prompt=""
NIX_SHELL_NAME=proj
_nix_direnv_prompt
expected="%{f%}nix-shell ${_nix_marker_char} %c > "
[[ $PROMPT == "$expected" ]] || fail "%c insertion: got '$PROMPT'"
_nix_direnv_prompt
[[ $PROMPT == "$expected" ]] || fail "%c marker accumulated on re-render: got '$PROMPT'"
NIX_SHELL_NAME=""
_nix_direnv_prompt
[[ $PROMPT == "$base" ]] || fail "base prompt not restored: got '$PROMPT'"

# --- prompt marker: theme without %c (agnoster style) ---
base='user@host > '
PROMPT=$base
_nix_base_prompt=""
NIX_SHELL_NAME=proj
_nix_direnv_prompt
prefix="%B%F{cyan}${_nix_marker_char} proj%f%b "
[[ $PROMPT == "$prefix"* ]] || fail "%c-less prepend: got '$PROMPT'"
[[ $PROMPT == "$prefix$base" ]] || fail "%c-less base kept: got '$PROMPT'"
_nix_direnv_prompt
[[ $PROMPT == "$prefix$base" ]] || fail "%c-less marker accumulated: got '$PROMPT'"
NIX_SHELL_NAME=""
_nix_direnv_prompt
[[ $PROMPT == "$base" ]] || fail "%c-less base not restored: got '$PROMPT'"

# --- prompt marker: later PROMPT changes are kept (venv-style prefix) ---
base='%c > '
PROMPT=$base
NIX_SHELL_NAME=proj
_nix_direnv_prompt
PROMPT="(venv) $PROMPT"          # something else prefixes the live prompt
_nix_direnv_prompt
[[ $PROMPT == "(venv) nix-shell ${_nix_marker_char} %c > " ]] \
  || fail "venv prefix lost or marker doubled: got '$PROMPT'"
NIX_SHELL_NAME=""
_nix_direnv_prompt
[[ $PROMPT == "(venv) %c > " ]] || fail "venv prefix lost on leaving: got '$PROMPT'"

# --- prompt marker: a restored PROMPT carrying another project's marker ---
base='u@h > '
PROMPT=$base
NIX_SHELL_NAME=A
_nix_direnv_prompt
saved=$PROMPT                    # a venv saves this when activated in A
PROMPT="(venv) $PROMPT"
_nix_direnv_prompt
NIX_SHELL_NAME=""
_nix_direnv_prompt               # leave A
PROMPT=$saved                    # deactivate restores the A-marked prompt
NIX_SHELL_NAME=B
_nix_direnv_prompt
[[ $PROMPT == "%B%F{cyan}${_nix_marker_char} B%f%b u@h > " ]] \
  || fail "stale marker from A after deactivate: got '$PROMPT'"
NIX_SHELL_NAME=""
_nix_direnv_prompt
[[ $PROMPT == "$base" ]] || fail "base not restored after deactivate: got '$PROMPT'"

# --- extras: no-op without WS_ZSH_DIR ---
WS_ZSH_DIR=""
_direnv_ws_extras || fail "no-op call failed without WS_ZSH_DIR"
(( ${_extras_count:-0} == 0 )) || fail "extras loaded without WS_ZSH_DIR"

# --- extras: sourced on entry, stable across prompts, re-sourced on edit ---
export NIX_WS_FRAMEWORK_HOOKS=$CANONICAL
export WS_ZSH_DIR=$proja
_direnv_ws_extras 2> $TMPDIR/err1
(( _extras_count == 1 )) || fail "extras not sourced (count=$_extras_count)"
_direnv_ws_extras 2>> $TMPDIR/err1
_direnv_ws_extras 2>> $TMPDIR/err1
(( _extras_count == 1 )) || fail "extras re-sourced without change (count=$_extras_count)"

touch -d '2000-01-01 00:00:00' $proja/a.zsh   # simulate an edit (mtime change)
_direnv_ws_extras 2>> $TMPDIR/err1
(( _extras_count == 2 )) || fail "extras not re-sourced after file change (count=$_extras_count)"

# --- extras: re-sourced on re-entry after leaving ---
WS_ZSH_DIR=""
_direnv_ws_extras
export WS_ZSH_DIR=$proja
_direnv_ws_extras 2>> $TMPDIR/err1
(( _extras_count == 3 )) || fail "extras not re-sourced on re-entry (count=$_extras_count)"

# --- extras: A→B→A — the project you're in is authoritative ---
[[ $_owner == A ]] || fail "owner after A: got '$_owner'"
export WS_ZSH_DIR=$projb
_direnv_ws_extras 2>> $TMPDIR/err1
[[ $_owner == B ]] || fail "owner after A→B: got '$_owner'"
export WS_ZSH_DIR=$proja
_direnv_ws_extras 2>> $TMPDIR/err1
[[ $_owner == A ]] || fail "owner after A→B→A: got '$_owner'"
(( _extras_count == 4 )) || fail "A extras not re-sourced on A→B→A (count=$_extras_count)"

# --- banner: once per session per workspace even though extras repeat ---
# err1 doubles as the banner/drift channel: all calls above used identical
# hooks, so it must be empty (drift silent) — and versions isn't a command
# here, so the banner path is exercised via the guard only.
[[ ! -s $TMPDIR/err1 ]] || fail "unexpected warning on identical hooks: $(<$TMPDIR/err1)"

# --- drift alert: warns once for a fresh workspace after a local edit ---
print -r -- '# local edit' >> $ws/hooks.zsh
export WS_ZSH_DIR=$projc
_direnv_ws_extras 2> $TMPDIR/err2
[[ ${_extras_c:-0} == 1 ]] || fail "extras not sourced for third workspace"
grep -q "differs from the pinned framework" $TMPDIR/err2 \
  || fail "drift warning missing after local edit (stderr: $(<$TMPDIR/err2))"
# The advice must run sync-hooks from the workspace root, not the current dir.
grep -qF '(cd "' $TMPDIR/err2 \
  || fail "drift advice does not cd into the workspace: $(<$TMPDIR/err2)"
_direnv_ws_extras 2> $TMPDIR/err3
[[ ! -s $TMPDIR/err3 ]] || fail "drift warning repeated within a session"

# --- banner: `versions` runs once per project per session ---
vbin=$TMPDIR/vbin; mkdir -p $vbin
print -r -- '#!/bin/sh
echo "$WS_ZSH_DIR" >> "$VCOUNT"' > $vbin/versions
chmod +x $vbin/versions
export VCOUNT=$TMPDIR/vcount; : > $VCOUNT
path=($vbin $path); rehash
projg=$TMPDIR/projg projh=$TMPDIR/projh; mkdir -p $projg $projh
print -r -- ':' > $projg/g.zsh; print -r -- ':' > $projh/h.zsh
for d in $projg $projg $projg $projh $projg $projh; do
  export WS_ZSH_DIR=$d
  _direnv_ws_extras 2>/dev/null
done
[[ $(grep -c . $VCOUNT) == 2 ]] || fail "banner count: expected 2 (once per project), got $(grep -c . $VCOUNT)"
[[ $(grep -cx -- "$projg" $VCOUNT) == 1 && $(grep -cx -- "$projh" $VCOUNT) == 1 ]] \
  || fail "banner not once per project: $(<$VCOUNT)"
path=(${path:#$vbin}); rehash

# --- unload: switching projects drops the previous project's definitions ---
# A's alias `tf` must not break B's function `tf` (or anything after it),
# and leaving a project removes what its extras defined.
proje=$TMPDIR/proje projf=$TMPDIR/projf; mkdir -p $proje $projf
print -r -- "alias tf='echo a'; alias -g GG='| head'; alias -s txt=cat" > $proje/e.zsh
print -r -- 'tf() { print b }; bonly() { : }' > $projf/f.zsh
export WS_ZSH_DIR=$proje
_direnv_ws_extras 2>/dev/null
(( $+aliases[tf] && $+galiases[GG] && $+saliases[txt] )) || fail "A's aliases not defined"
export WS_ZSH_DIR=$projf
_direnv_ws_extras 2> $TMPDIR/err7 || fail "switching A->B failed: $(<$TMPDIR/err7)"
(( ! $+aliases[tf] )) || fail "A's alias tf survived the switch to B"
(( $+functions[tf] && $+functions[bonly] )) \
  || fail "B's functions not all defined after A->B: $(<$TMPDIR/err7)"
(( ! $+galiases[GG] && ! $+saliases[txt] )) || fail "A's global/suffix aliases survived the switch"
WS_ZSH_DIR=""
_direnv_ws_extras
(( ! $+functions[tf] && ! $+functions[bonly] )) || fail "B's functions survived leaving the project"
# A user's own definition that predates the extras is left alone.
alias keepme='echo mine'
print -r -- "alias keepme='echo proj'" >> $proje/e.zsh
export WS_ZSH_DIR=$proje
_direnv_ws_extras 2>/dev/null
WS_ZSH_DIR=""
_direnv_ws_extras
(( $+aliases[keepme] )) || fail "pre-existing alias removed on leave"
(( ! $+aliases[tf] && ! $+galiases[GG] && ! $+saliases[txt] )) || fail "A's aliases survived leaving"

# --- nounset: both hooks must survive `setopt nounset` ---
# Outside a project (variables unset) ...
( setopt nounset
  unset NIX_SHELL_NAME WS_ZSH_DIR NIX_WS_FRAMEWORK_HOOKS
  _nix_direnv_prompt && _direnv_ws_extras ) 2> $TMPDIR/err4 \
  || fail "hooks fail under nounset outside a project: $(<$TMPDIR/err4)"
# ... and inside a fresh project, taking the banner and drift paths, with
# and without the framework hooks export.
projd=$TMPDIR/projd; mkdir -p $projd; print -r -- ':' > $projd/d.zsh
( setopt nounset
  NIX_SHELL_NAME=proj WS_ZSH_DIR=$projd NIX_WS_FRAMEWORK_HOOKS=$CANONICAL
  _nix_direnv_prompt && _direnv_ws_extras ) 2> $TMPDIR/err5 \
  || fail "hooks fail under nounset in a project: $(<$TMPDIR/err5)"
( setopt nounset
  unset NIX_WS_FRAMEWORK_HOOKS; NIX_SHELL_NAME=proj WS_ZSH_DIR=$projd
  _nix_direnv_prompt && _direnv_ws_extras ) 2> $TMPDIR/err6 \
  || fail "hooks fail under nounset without the hooks export: $(<$TMPDIR/err6)"

# --- re-sourcing hooks.zsh inside a project keeps a single marker ---
base='%c > '
PROMPT=$base
_nix_base_prompt=""
NIX_SHELL_NAME=proj
_nix_direnv_prompt
source $ws/hooks.zsh
_nix_direnv_prompt
_nix_direnv_prompt
[[ $PROMPT == "nix-shell ${_nix_marker_char} %c > " ]] \
  || fail "marker doubled after re-source: got '$PROMPT'"
NIX_SHELL_NAME=""
_nix_direnv_prompt
[[ $PROMPT == "$base" ]] || fail "base lost after re-source: got '$PROMPT'"

# --- missing direnv: sourcing must warn, not die with command-not-found ---
zshbin=${commands[zsh]}
out=$(PATH=/nonexistent $zshbin -f -c "source $CANONICAL" 2>&1)
rc=$?
(( rc == 0 )) || fail "sourcing without direnv exited $rc: $out"
[[ $out == *"direnv not on PATH"* ]] || fail "missing-direnv warning absent: got '$out'"
[[ $out != *"command not found"* ]] || fail "raw command-not-found leaked: $out"

print "hooks-logic: all tests passed"
