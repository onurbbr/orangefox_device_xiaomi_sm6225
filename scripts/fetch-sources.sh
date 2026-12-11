#!/usr/bin/env bash
#
# Fetch the OrangeFox fox_16.0 sources.
#
# For this release OrangeFox's own sync helper initialises the complete OrangeFox
# manifest (repo init -u Manifest.git -b fox_16.0) rather than the legacy minimal
# TWRP manifest plus cherry-picks, so the whole tree comes from one branch.
#
# The manifest commit is printed at the end; a build record should keep it, since
# the branch moves.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
. "$ROOT/configs/ofox.env"

# An absolute OFOX_DIR (/mnt/fox in CI) is used as given; a relative one lives under the repository.
case "$OFOX_DIR" in
/*) DIR="$OFOX_DIR" ;;
*) DIR="$ROOT/$OFOX_DIR" ;;
esac
FORCE=0

die() { echo "ERROR: $*" >&2; exit 1; }

usage() {
	cat <<'EOF'
usage: scripts/fetch-sources.sh [--dir DIR] [--force] [--jobs N]

Syncs the OrangeFox fox_16.0 manifest into fox/ (or DIR). --force re-runs the
sync even when a matching checkout is already there.
EOF
}

while [ $# -gt 0 ]; do
	case "$1" in
	--dir) DIR="${2:?--dir needs a path}"; shift 2 ;;
	--force) FORCE=1; shift ;;
	--jobs) OFOX_JOBS="${2:?--jobs needs a number}"; shift 2 ;;
	-h | --help) usage; exit 0 ;;
	*) die "unknown option '$1' (try --help)" ;;
	esac
done

for tool in git repo; do
	command -v "$tool" >/dev/null 2>&1 ||
		die "'$tool' is not in PATH (repo: https://storage.googleapis.com/git-repo-downloads/repo)"
done

mkdir -p "$(dirname "$DIR")"

if [ "$FORCE" -eq 0 ] && [ -d "$DIR/.repo/manifests" ] && [ -d "$DIR/build/soong" ]; then
	current="$(git -C "$DIR/.repo/manifests" rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)"
	if [ "$current" = "refs/heads/$OFOX_BRANCH" ] || [ "$current" = "$OFOX_BRANCH" ]; then
		echo "==> reusing $DIR ($OFOX_BRANCH)"
		echo "manifest: $(git -C "$DIR/.repo/manifests" rev-parse HEAD)"
		exit 0
	fi
	echo "==> $DIR is on '$current', not $OFOX_BRANCH; syncing again"
fi

SYNC_DIR="$(mktemp -d)"
trap 'rm -rf "$SYNC_DIR"' EXIT

echo "==> cloning the sync helper"
git clone --depth=1 "$OFOX_SYNC_URL" "$SYNC_DIR/sync" >/dev/null 2>&1 ||
	die "could not clone $OFOX_SYNC_URL"

echo "==> syncing $OFOX_BRANCH into $DIR (jobs: $OFOX_JOBS)"
# The helper insists on an absolute path; it creates the directory itself.
bash "$SYNC_DIR/sync/orangefox_sync.sh" --branch "$OFOX_SYNC_BRANCH" --path "$DIR" ||
	die "orangefox_sync.sh failed"

[ -d "$DIR/.repo" ] || die "the sync finished without leaving $DIR/.repo"

if [ -d "$DIR/.repo/manifests" ]; then
	echo "manifest: $(git -C "$DIR/.repo/manifests" rev-parse HEAD)"
else
	echo "manifest: $(git -C "$SYNC_DIR/sync" rev-parse HEAD) (sync helper)"
fi
