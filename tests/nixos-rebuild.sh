#! /bin/sh
# Stands in for nixos-rebuild: records the user it runs as, NIX_PATH, its
# arguments, and whether its output is a terminal in /tmp/nixos-rebuild.log.
# It fails with status 3 if NIX_PATH, the target directory, has an entry
# nixos-rebuild-fails, which a source can deliver.
if test -t 1; then terminal=terminal; else terminal='no terminal'; fi
{
  id -u
  printf '%s\n' "${NIX_PATH-}"
  printf '%s\n' "$*"
  echo "$terminal"
} > /tmp/nixos-rebuild.log
if test -e "${NIX_PATH-}/nixos-rebuild-fails"; then
  echo 'nixos-rebuild: failing as asked' >&2
  exit 3
fi
