#!/bin/bash
# Mirrors the primary workspace (the internal disk, D-029) to the copy on the T7, after changes.
#
#   Scripts/sync-t7.sh            commits (develop and main) and data, nothing deleted on the T7
#   Scripts/sync-t7.sh --dry-run  shows what would be copied
#
# 1. Git: the T7 repository (on develop) pulls the primary's commits, fast-forward only. It refuses (and says so) when
#    the T7 copy is on another branch, has local changes or a commit of its own: then nothing is overwritten.
#    graphify's post-merge hook is skipped there: the primary's committed graph arrives with the pull.
# 2. Data git ignores (projects, simulations, results, meshes, exports, geometry, validation runs, logs): copied with
#    rsync, newer files over older, **never deleting** anything on the T7. Untracked files git does not ignore are
#    left out: they will arrive as commits, and a copy would block that pull.
# Build products, caches, temporary files and the toolchain (Build, Cache, Temporary, Dependencies, Libraries, Solvers,
# MeshingTools) are not mirrored: they are regenerated, or the T7 keeps its own working copies.
set -euo pipefail

PRIMARY="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
T7="${AEROTRACE_T7_MIRROR:-/Volumes/Samsung T7 SSD/aerotrace}"
DRY=""
case "${1:-}" in
  "") ;;
  --dry-run) DRY="--dry-run" ;;
  *) echo "usage: Scripts/sync-t7.sh [--dry-run]" >&2; exit 2 ;;
esac

if [ ! -d "$T7/.git" ]; then
  echo "sync-t7.sh: the T7 copy is not reachable at $T7 (drive not connected?): nothing mirrored." >&2
  exit 1
fi
if [ "$(cd "$T7" && pwd -P)" = "$PRIMARY" ]; then
  echo "sync-t7.sh: run it from the primary workspace, not from the T7 copy." >&2
  exit 2
fi

echo "== git: $PRIMARY -> $T7"
branch="$(git -C "$T7" symbolic-ref --short -q HEAD || true)"
if [ "$branch" != "develop" ]; then
  echo "sync-t7.sh: the T7 copy is on '${branch:-a detached HEAD}', not develop; nothing changed." >&2
  exit 1
fi
if [ -n "$(git -C "$T7" status --porcelain --untracked-files=no)" ]; then
  echo "sync-t7.sh: the T7 copy has uncommitted changes to tracked files; resolve them first (nothing changed)." >&2
  exit 1
fi
if [ -z "$DRY" ]; then
  GRAPHIFY_SKIP_HOOK=1 git -C "$T7" pull --ff-only --quiet "$PRIMARY" develop
  if git -C "$PRIMARY" show-ref --verify --quiet refs/heads/main; then
    git -C "$T7" fetch --quiet "$PRIMARY" main:main 2>/dev/null || echo "  main not fast-forwarded (checked out or diverged)"
  fi
fi
echo "  T7 develop at $(git -C "$T7" log --oneline -1)"

echo "== data git ignores (newer files copied, nothing deleted)"
DIRS=()
for dir in Projects Simulations Results Meshes Exports Geometry Validation Logs; do
  [ -d "$PRIMARY/$dir" ] && DIRS+=("$dir")
done
LIST="$(mktemp)"
trap 'rm -f "$LIST"' EXIT
git -C "$PRIMARY" ls-files --others --ignored --exclude-standard -z -- "${DIRS[@]}" > "$LIST"
/usr/bin/rsync -a --update $DRY --from0 --files-from="$LIST" --exclude '.DS_Store' --out-format='  %n' "$PRIMARY/" "$T7/" \
  | tail -20
echo "  $(tr -cd '\0' < "$LIST" | wc -c | tr -d ' ') ignored data file(s) considered"

if [ -z "$DRY" ]; then
  if [ "$(git -C "$T7" rev-parse HEAD)" != "$(git -C "$PRIMARY" rev-parse develop)" ]; then
    echo "sync-t7.sh: the T7's develop does not match the primary's after the pull." >&2
    exit 1
  fi
  if [ -n "$(git -C "$T7" status --porcelain --untracked-files=no)" ]; then
    echo "sync-t7.sh: the T7 copy has changed tracked files after the sync; look before the next sync." >&2
    exit 1
  fi
fi
echo "sync-t7.sh: done${DRY:+ (dry run)}."
