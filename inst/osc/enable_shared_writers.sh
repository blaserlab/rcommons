#!/usr/bin/env bash
# Optional PAS2413 conversion. Stop all writers first. Default is a preview.
set -euo pipefail
mode=${1:---dry-run}
[[ $# -le 1 && ($mode == --dry-run || $mode == --apply) ]] || exit 2
root=/fs/ess/PAS2413/rcommons
group=PAS2413
ns=$root/cache/R-4.6-x86_64-pc-linux-gnu-linux-rhel-9.6
fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ $(realpath -e "$ns") == "$ns" && -O $ns && ! -e $ns/.group-writers && ! -L $ns/.group-writers ]] ||
  fail "Require original owner, an existing runtime and no previous conversion."
[[ -f $ns/.rcommons/CURRENT && ! -e $ns/.rcommons/pending ]] || fail "Finish indexing first."
command -v getfacl >/dev/null
lock=$ns/.publish.lock
[[ -f $lock && ! -L $lock && -O $lock && $(stat -c %h "$lock") == 1 ]] || fail "Review publication lock."
dirs=("$ns/.staging" "$ns/.rcommons")
shopt -s nullglob
for pkg in "$ns"/*; do
  [[ -d $pkg && ! -L $pkg && ${pkg##*/} =~ ^[a-zA-Z][a-zA-Z0-9.]*$ ]] || fail "Unexpected entry $pkg"
  dirs+=("$pkg")
  for version in "$pkg"/*; do
    [[ ${version##*/} =~ ^[0-9]+([.-][0-9]+)*$ ]] || fail "Unexpected version $version"
    dirs+=("$version")
  done
done
dirs+=("$ns/.rcommons"/index-* "$ns")
for p in "${dirs[@]}" "$lock"; do
  [[ -O $p && ! -L $p && ( -d $p || $p == "$lock" ) && $(stat -c %G "$p") == "$group" ]] ||
    fail "Check type, owner and group for $p"
  acl=$(getfacl -cp -- "$p")
  if grep -Eq '^(default:)?(user|group):[^:]|^(default:)?other::.*w' <<<"$acl"; then
    fail "Review ACL on $p before enabling group writers."
  fi
done
echo "All $group members will be able to replace shared R code, including code used by the owner."
echo "Scope: ${#dirs[@]} runtime infrastructure directories (2770), one lock (0660). No hash payload changes."
[[ $mode == --apply ]] || exit 0
umask 0027
chmod 0660 -- "$lock"
for p in "${dirs[@]}"; do chmod 2770 -- "$p"; done
(set -C; printf '%s\n' "$group" > "$ns/.group-writers")
echo 'Permissions prepared. Set cache_policy="shared" in setup_group() and restart sessions.'
