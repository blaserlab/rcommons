#!/usr/bin/env bash
# Run only on a disposable Linux test machine. No existing users or caches are
# changed. The two accounts, writer group, and every path below are created here.
set -euo pipefail

if [[ "$(uname -s)" != Linux ]]; then
  echo "The real-account permission test requires Linux." >&2
  exit 77
fi
if [[ $# -ne 1 || ! -f "$1" ]]; then
  echo "Usage: bash inst/ci/multiuser.sh /absolute/path/to/identity.rds" >&2
  exit 2
fi
if ! command -v sudo >/dev/null || ! sudo -n true; then
  echo "This disposable-runner test requires passwordless sudo." >&2
  exit 77
fi

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
rscript_bin="$(command -v Rscript)"
identity="$1"
work="$(mktemp -d "${TMPDIR:-/tmp}/rcommons-multiuser.XXXXXXXX")"
publisher="rcpub$$"
consumer="rccon$$"
writer_group="rcwriters$$"
publisher_created=false
consumer_created=false
group_created=false

cleanup() {
  if [[ "$consumer_created" == true ]]; then sudo -n userdel "$consumer" || true; fi
  if [[ "$publisher_created" == true ]]; then sudo -n userdel "$publisher" || true; fi
  if [[ "$group_created" == true ]]; then sudo -n groupdel "$writer_group" || true; fi
  sudo -n rm -rf -- "$work"
}
trap cleanup EXIT
chmod 755 "$work"

if id "$publisher" >/dev/null 2>&1 || id "$consumer" >/dev/null 2>&1 || \
    getent group "$writer_group" >/dev/null; then
  echo "Refusing to reuse an existing test account or group." >&2
  exit 1
fi

"$rscript_bin" --vanilla "$script_dir/multiuser.R" prepare "$work" "$identity"
sudo -n useradd --system --no-create-home --home-dir "$work/publisher-home" \
  --shell /usr/sbin/nologin "$publisher"
publisher_created=true
sudo -n useradd --system --no-create-home --home-dir "$work/consumer-home" \
  --shell /usr/sbin/nologin "$consumer"
consumer_created=true

mkdir -p "$work/publisher-home" "$work/consumer-home" "$work/shared/cache" \
  "$work/shared/project"
sudo -n chown -R "$publisher" "$work/publisher-home" "$work/shared"
sudo -n chown -R "$consumer" "$work/consumer-home"
sudo -n chmod 700 "$work/publisher-home" "$work/consumer-home"
sudo -n chmod 755 "$work/shared" "$work/shared/cache" "$work/shared/project"

run_as() {
  local account="$1"
  local action="$2"
  local mask="${3:-0022}"
  sudo -n -H -u "$account" env \
    R_LIBS="$work/bootstrap-lib" R_LIBS_USER="$work/bootstrap-lib" \
    R_LIBS_SITE="$work/bootstrap-lib" \
    sh -c 'umask "$1"; shift; exec "$@"' sh "$mask" \
    "$rscript_bin" --vanilla "$script_dir/multiuser.R" "$action" "$work"
}

run_as "$publisher" publish
run_as "$consumer" consume
run_as "$consumer" unlink
run_as "$publisher" verify
echo "Real-account publisher/consumer permission test passed."

# A separate phase enables mutually trusted writers. Only cache containers up
# to version-directory depth, the empty staging parent, and the writer lock
# become group-writable. Published artifact trees start at depth four and are
# never chmod/chgrp targets. The initial read-only test above remains intact.
sudo -n groupadd --system "$writer_group"
group_created=true
sudo -n usermod -a -G "$writer_group" "$publisher"
sudo -n usermod -a -G "$writer_group" "$consumer"
sudo -n find "$work/shared/cache" -maxdepth 3 -type d \
  -exec chgrp "$writer_group" '{}' + -exec chmod 2775 '{}' +
sudo -n find "$work/shared/cache" -mindepth 2 -maxdepth 2 \
  -type f -name .publish.lock \
  -exec chgrp "$writer_group" '{}' + -exec chmod 0664 '{}' +

# Keep the project itself read-only to the consumer, while allowing both users
# to create separate project catalog namespaces. Existing publisher metadata
# stays owned by the publisher. The sticky bit protects peer directory entries.
sudo -n chgrp "$writer_group" "$work/shared/project/library_catalogs"
sudo -n chmod 3775 "$work/shared/project/library_catalogs"

# A public-readable evidence file gives the first account read access without
# sharing either account's private state directory or adding files to the cache.
touch "$work/writer2-evidence.rds"
sudo -n chown "$consumer" "$work/writer2-evidence.rds"
sudo -n chmod 0644 "$work/writer2-evidence.rds"

run_as "$consumer" writer2_publish 0002
run_as "$publisher" writer1_publish 0002
run_as "$consumer" writer2_verify 0002
run_as "$publisher" writer1_verify 0002
echo "Real-account mutually trusted multiwriter permission test passed."
