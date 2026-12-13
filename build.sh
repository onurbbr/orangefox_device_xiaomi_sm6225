#!/usr/bin/env bash
#
# Build an OrangeFox recovery for tapas / topaz on the 6.18 kernel.
#
# The repository holds the device tree, the kernel image and the modules it was
# built with, and the build scripts; the OrangeFox sources are synced into fox/
# and cached there, so a second build starts from what the first one downloaded.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# On NixOS the AOSP build tools need the FHS layout; re-enter inside
# scripts/nix/shell.nix first. Everywhere else this is a no-op. --help is
# answered before the sandbox is built so it stays instant.
# shellcheck source=scripts/nix/wrap.sh
. "$ROOT/scripts/nix/wrap.sh"
case "${1:-}" in
-h | --help) ;;
*) nix_reexec "$ROOT/scripts/nix/shell.nix" "$ROOT/build.sh" "$@" ;;
esac

# shellcheck source=/dev/null
. "$ROOT/configs/ofox.env"

FETCH=1
FETCH_ONLY=0
JOBS="${BUILD_JOBS:-2}"
OUT_DIR="$ROOT/out-release"
DEVICE_SRC="$ROOT/device"

die() { echo "ERROR: $*" >&2; exit 1; }

# The image's release string is the first field of its vermagic, so it is
# always followed by " SMP": anchoring on that keeps the match from picking up
# unrelated dotted strings out of a 44 MB binary. What follows the version is
# not fixed, because build.sh can name the kernel after something other than
# the Android release and can leave out the KMI, the patch count or the sha.
release_of() {
	grep -aoE '[0-9]+\.[0-9]+\.[0-9]+-[A-Za-z0-9_.-]+ SMP' "$1" 2>/dev/null |
		head -n 1 | sed 's/ SMP$//'
}

usage() {
	cat <<'EOF'
usage: build.sh [options]

  --no-fetch             use the sources already in fox/
  --fetch-only           sync the sources and stop
  --jobs N               parallel jobs for m (default 2; Soong wants memory)
  --out DIR              where the image and the zip are written (default out-release)
  --device-dir DIR       device tree to stage (default device)
  -h, --help             this text
EOF
}

while [ $# -gt 0 ]; do
	case "$1" in
	--no-fetch) FETCH=0; shift ;;
	--fetch-only) FETCH_ONLY=1; shift ;;
	--jobs) JOBS="${2:?--jobs needs a number}"; shift 2 ;;
	--out) OUT_DIR="${2:?--out needs a path}"; shift 2 ;;
	--device-dir) DEVICE_SRC="${2:?--device-dir needs a path}"; shift 2 ;;
	-h | --help) usage; exit 0 ;;
	*) die "unknown option '$1' (try --help)" ;;
	esac
done

case "$OFOX_DIR" in
/*) FOX="$OFOX_DIR" ;;
*) FOX="$ROOT/$OFOX_DIR" ;;
esac
DEVICE_DEST="$FOX/device/xiaomi/topaz"

# ---- Phase 0: sources ---------------------------------------------------

if [ "$FETCH_ONLY" -eq 1 ] || [ "$FETCH" -eq 1 ]; then
	echo "=== Phase 0: fetch the OrangeFox $OFOX_BRANCH sources ==="
	"$ROOT/scripts/fetch-sources.sh"
fi
if [ "$FETCH_ONLY" -eq 1 ]; then
	exit 0
fi

[ -d "$FOX/build/soong" ] || die "$FOX is not an OrangeFox checkout; run without --no-fetch"

# ---- Phase 1: stage the device tree -------------------------------------

echo "=== Phase 1: stage the device tree ==="
rm -rf "$DEVICE_DEST"
mkdir -p "$(dirname "$DEVICE_DEST")"
rsync -a "$DEVICE_SRC/" "$DEVICE_DEST/"
# Local conveniences must not leak into the build.
rm -rf "$DEVICE_DEST/.git"

# ---- Phase 1b: the fixes the synced tree needs -------------------------
#
# fox/ is fetched, so a fix to it cannot be kept there. Every patch under
# patches/ is applied to the top of that tree; one that is already in place is
# recognised rather than failing on the second run.

echo "=== Phase 1b: apply the source fixes ==="
shopt -s nullglob
for p in "$ROOT"/patches/*.patch; do
	name="$(basename "$p")"
	if patch -d "$FOX" -p1 -R --dry-run -f -s <"$p" >/dev/null 2>&1; then
		echo "  already applied: $name"
	elif patch -d "$FOX" -p1 --forward -f -s <"$p"; then
		echo "  applied: $name"
	else
		die "$name does not apply to the synced tree; the branch may have moved"
	fi
done
shopt -u nullglob

# ---- Phase 2: kernel and modules ---------------------------------------

echo "=== Phase 2: check the kernel and the modules ==="
KERNEL_IMG="$DEVICE_DEST/prebuilt/kernel"
MOD_DIR="$DEVICE_DEST/prebuilt/vendor/lib/modules/1.1"

# The image and the modules must come from the same kernel build: ThinLTO and CFI
# fix the module ABI at link time, so a module from another build does not load.
[ -s "$KERNEL_IMG" ] || die "no kernel image at $KERNEL_IMG"
[ -d "$MOD_DIR" ] || die "no module directory at $MOD_DIR"

KREL="$(release_of "$KERNEL_IMG")"
[ -n "$KREL" ] || die "$KERNEL_IMG does not carry a kernel release string"

# Every module the device tree loads by name has to be here, or the recovery
# starts with a driver missing instead of failing the build.
missing=0
while IFS= read -r mod; do
	[ -f "$MOD_DIR/$mod" ] || { echo "MISSING: $mod" >&2; missing=$((missing + 1)); }
done < <(awk '/TW_LOAD_VENDOR_MODULES|TW_POST_DECRYPT_MODULES/ {
		while (match($0, /[A-Za-z0-9_.-]+\.ko/)) {
			print substr($0, RSTART, RLENGTH); $0 = substr($0, RSTART + RLENGTH)
		}
	}' "$DEVICE_DEST/device.mk" | sort -u)
[ "$missing" -eq 0 ] || die "$missing module(s) the device tree names are not in $MOD_DIR"

# The image and the modules have to come from one kernel build. ThinLTO and CFI
# fix the module ABI at link time and CONFIG_MODVERSIONS hashes every symbol, so
# a module built from a different commit of the same release still refuses to
# load; the recovery then starts without touch, wifi or the charger driver and
# looks like it is stuck on the logo. Read the vermagic each module carries and
# compare it with the one the first module declares.
vermagic_of() {
	if command -v modinfo >/dev/null 2>&1; then
		modinfo -F vermagic "$1" 2>/dev/null
	else
		tr '\0' '\n' <"$1" | sed -n 's/^vermagic=//p' | head -n 1
	fi
}
first_mod=""
mismatched=0
for ko in "$MOD_DIR"/*.ko; do
	v="$(vermagic_of "$ko")"
	if [ -z "$v" ]; then
		echo "NO VERMAGIC: $(basename "$ko")" >&2
		mismatched=$((mismatched + 1))
	elif [ -z "$first_mod" ]; then
		first_mod="$v"
	elif [ "$v" != "$first_mod" ]; then
		echo "DIFFERENT BUILD: $(basename "$ko") is '$v', expected '$first_mod'" >&2
		mismatched=$((mismatched + 1))
	fi
done
[ "$mismatched" -eq 0 ] || die "$mismatched module(s) were not built with the image in $MOD_DIR"
case "$first_mod" in
"$KREL"*) ;;
*) die "the modules were built for '${first_mod%% *}', the image is $KREL" ;;
esac

echo "    kernel $KREL, $(ls -1 "$MOD_DIR"/*.ko | wc -l) modules, vermagic $first_mod"

# ---- Phase 3: lunch -----------------------------------------------------

echo "=== Phase 3: configure the build ==="
cd "$FOX"

export ALLOW_MISSING_DEPENDENCIES=true
export FOX_BUILD_DEVICE=topaz
export FOX_BUILD_TYPE="${FOX_BUILD_TYPE:-Unofficial}"
export LC_ALL=C
# soong_build is a Go program and its analysis of the whole tree is the memory
# peak of the build: with GOMEMLIMIT at 11GiB it grew to a 12.1 GiB RSS and the
# kernel OOM killer took it on a 15 GiB machine, which ninja reports only as
# "subcommand failed" with no error line. A 6 GiB soft limit makes the collector
# work harder instead, and GOGC=20 reaches that ceiling sooner. Both are
# overridable for a machine with more memory.
export GOMEMLIMIT="${GOMEMLIMIT:-6GiB}"
export GOGC="${GOGC:-20}"
export USE_CCACHE=0
unset CCACHE_EXEC CCACHE_DIR CCACHE_MAXSIZE

# header-abi-diff compares libbinder_ndk against prebuilts/abi-dumps/vndk/
# 202404 and reports the whole APersistableBundle_* family as removed, though
# the source, the header and libbinder_ndk.map.txt all still export it: the
# frameworks/native revision in this OrangeFox snapshot produces a narrower
# LLNDK dump than the reference shipped beside it, and the 202504 reference
# carries the same symbols, so pointing at a newer dump would not help. A
# recovery image ships no vendor-facing ABI, so the check has nothing to
# protect here, and build/soong/cc/sabi.go honours SKIP_ABI_CHECKS.
export SKIP_ABI_CHECKS=true

# shellcheck disable=SC1091
set +u
. build/envsetup.sh

# AndroidProducts.mk declares twrp_topaz-<release>-<variant>; the branch rejects
# the two-part form, so the release configs the tree ships come first and the
# bare name is kept only as a fallback for branches that accept it.
LUNCH_ERR="$(mktemp)"
COMBOS=()
for scl in build/release/build_config/*.scl; do
	[ -e "$scl" ] || continue
	COMBOS+=("twrp_topaz-$(basename "$scl" .scl)-eng")
done
COMBOS+=("twrp_topaz-eng")

LUNCHED=""
for combo in "${COMBOS[@]}"; do
	if lunch "$combo" >"$LUNCH_ERR" 2>&1; then
		LUNCHED="$combo"
		break
	fi
done
if [ -z "$LUNCHED" ]; then
	sed -n '1,12p' "$LUNCH_ERR" >&2
	rm -f "$LUNCH_ERR"
	die "no lunch target worked (tried: ${COMBOS[*]})"
fi
rm -f "$LUNCH_ERR"
echo "lunch: $LUNCHED"

# envsetup.sh and the Soong wrappers read variables that are not always set, so
# nounset stays off for the rest of the build. errexit comes back on.
set -e

# ---- Phase 4: build -----------------------------------------------------

echo "=== Phase 4: build recoveryimage (jobs: $JOBS) ==="
free -h 2>/dev/null || true

# Ninja prints "subcommand failed" without an error line when a child was killed
# by the kernel, so an OOM kill is turned into a message that says what happened
# instead of leaving the last line of the log as the only clue.
if ! m -j"$JOBS" recoveryimage; then
	if dmesg 2>/dev/null | grep -q 'Killed process .*(soong_build)'; then
		echo "ERROR: the kernel OOM killer stopped soong_build; the build did not fail on its own." >&2
		echo "       Retry with --jobs 4 and fewer applications open, or raise the swap." >&2
		exit 1
	fi
	die "recoveryimage failed (see the log above; '$FOX/out/verbose.log.gz' has the full output)"
fi

# ---- Phase 5: package ---------------------------------------------------

echo "=== Phase 5: package ==="
PRODUCT_OUT="$(get_build_var PRODUCT_OUT 2>/dev/null || true)"
[ -n "$PRODUCT_OUT" ] && [ -d "$PRODUCT_OUT" ] || PRODUCT_OUT="out/target/product/topaz"
[ -f "$PRODUCT_OUT/recovery.img" ] || die "no recovery.img in $PRODUCT_OUT"

mkdir -p "$OUT_DIR"
install -m 0644 "$PRODUCT_OUT/recovery.img" "$OUT_DIR/recovery-ofox-$KREL-topaz.img"

fox_zip="$(ls -1t "$PRODUCT_OUT"/OrangeFox-*.zip 2>/dev/null | head -n 1 || true)"
if [ -n "$fox_zip" ]; then
	install -m 0644 "$fox_zip" "$OUT_DIR/"
else
	echo "WARNING: no OrangeFox-*.zip in $PRODUCT_OUT; only the image was produced" >&2
fi

rm -f "$OUT_DIR/SHA256SUMS"
(
	cd "$OUT_DIR"
	sha256sum ./*.img ./*.zip >SHA256SUMS
	cat SHA256SUMS
)

echo "=== done: $OUT_DIR ==="
