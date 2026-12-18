#!/usr/bin/env bash
# Run as project owner. No sudo. No recursive changes. Default is a preview.
set -euo pipefail
umask 077
root=/fs/ess/PAS2413
group=
apply=0
usage() {
  cat <<'HELP'
Usage: bash setup_PAS2413.sh [--dry-run | --apply] [--root PATH] [--group NAME]
The root must be an existing, owned allocation. The group defaults to its
owning group (PAS2413, case insensitive). Specify --group for a verified
alternative. Existing directories must already match the requested policy.
No existing modes, ACLs, ownership or files will be changed.
HELP
}
fail() { printf 'Stopped: %s\n' "$*" >&2; exit 1; }
while (($#)); do
  case $1 in
    --root) root=${2:?Missing project path}; shift 2 ;;
    --group) group=${2:?Missing project group}; shift 2 ;;
    --apply) apply=1; shift ;;
    --dry-run) apply=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; fail "Unknown option $1" ;;
  esac
done
root=${root%/}
[[ $root == /* && -d $root && -O $root && -w $root && -x $root ]] ||
  fail "Expected an existing writable allocation owned by you: $root"
[[ $(realpath -e -- "$root") == "$root" ]] || fail "Use the canonical path, without symlinks"
gid=$(stat -c %g -- "$root")
actual=$(stat -c %G -- "$root")
if [[ -z $group ]]; then
  [[ ${actual^^} == PAS2413 ]] || fail "Verify the project group ($actual) and pass --group explicitly"
  group=$actual
fi
[[ $group == "$actual" && $actual != UNKNOWN ]] || fail "Root group is $actual"
[[ " $(id -G) " == *" $gid "* ]] || fail "You are not a member of $group"
mode=$(stat -c %a -- "$root")
(( (8#$mode & 0050) == 0050 && !(8#$mode & 0002) )) || fail "Check group access and other-write on $root"
(( !(8#$mode & 0020) || (8#$mode & 01000) )) ||
  fail "A writable project root needs sticky protection against replacement of trusted directories. Consult OSC."
# Compare numeric ACLs, independent of name resolution and effective-rights comments.
export LC_ALL=C
for utility in getfacl setfacl; do
  command -v "$utility" >/dev/null || fail "Missing $utility. Load the POSIX ACL tools."
done
read_acl() {
  getfacl -cpnE -- "$1" | sed '/^$/d'
}
original=$(read_acl "$root") || fail "Cannot read root ACL"
osc=$(printf '%s\n' user::rwx group::rwx mask::rwx other::--- \
  default:user::rwx "default:user:$(id -u):rwx" default:group::rwx \
  "default:group:$gid:r-x" default:mask::rwx default:other::---)
if [[ $original == "$osc" ]]; then
  echo 'Recognized OSC owner and project ACL. Root will remain unchanged.'
elif grep -Eq '^(default:|mask:|user:[^:]|group:[^:])' <<<"$original"; then
  fail "Unrecognized project ACL. Inspect getfacl -p $root"
fi
# On new directories only, replace inherited rights with minimal permissions.
# Read-only trees use a default ACL so even a permissive umask cannot
# accidentally create a group-writable file during ordinary creation.
expected_acl() {
  case $1 in
    2750) printf '%s\n' user::rwx group::r-x other::--- default:user::rwx default:group::r-x default:other::--- ;;
    2700) printf '%s\n' user::rwx group::--- other::--- default:user::rwx default:group::--- default:other::--- ;;
    3770) printf '%s\n' user::rwx group::rwx other::--- ;;
  esac
}
dirs=(software modules rcommons rcommons/config rcommons/tools rcommons/cache
      rcommons/bootstrap rcommons/admin rcommons/logs containers refdata data
      data/raw data/datapackages results admin workspace)
policy() {
  case "$1" in
    admin|rcommons/admin|rcommons/logs) printf 2700 ;;
    workspace) printf 3770 ;;
    *) printf 2750 ;;
  esac
}
verify() {
  local path=$1 expected=$2
  [[ ! -L $path && -d $path && -O $path ]] || fail "Unexpected type or owner: $path"
  local acl
  acl=$(read_acl "$path") || fail "Cannot read ACL on $path"
  [[ $acl == "$(expected_acl "$expected")" ]] || fail "Unexpected ACL on $path. Existing directories are never modified."
  [[ $(stat -c '%g:%a' -- "$path") == "$gid:$expected" ]] ||
    fail "Review existing $path (expected $group mode $expected, found $(stat -c '%G %a' -- "$path")). No automatic repair."
}
printf 'Project %s, group %s\n' "$root" "$group"
for d in "${dirs[@]}"; do
  path=$root/$d; expected=$(policy "$d")
  if [[ -e $path || -L $path ]]; then
    verify "$path" "$expected"
    printf 'keep   %s %s\n' "$expected" "$path"
  else
    printf 'create %s %s\n' "$expected" "$path"
  fi
done
if ((!apply)); then echo 'Preview only. Use --apply to provision.'; exit 0; fi
for d in "${dirs[@]}"; do
  path=$root/$d; expected=$(policy "$d")
  if [[ ! -e $path && ! -L $path ]]; then
    mkdir -m 0700 -- "$path"
    chgrp -- "$group" "$path"
    setfacl -b -k -- "$path"
    case "$expected" in
      2750) setfacl -d -m u::rwx,g::r-x,o::--- -- "$path" ;;
      2700) setfacl -d -m u::rwx,g::---,o::--- -- "$path" ;;
    esac
    chmod "$expected" -- "$path"
  fi
  verify "$path" "$expected"
done
[[ $(read_acl "$root") == "$original" ]] || fail "Project root ACL changed during provisioning."
echo 'Verified directory permissions and unchanged root ACL. Use umask 077 for private work in workspace.'
