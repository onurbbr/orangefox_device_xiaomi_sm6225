#!/usr/bin/env bash
#
# Refresh device/prebuilt from an AnyKernel3 zip built by the kernel
# repository.
#
# The image and the modules have to come from the same kernel build: ThinLTO
# and CFI fix the module ABI at link time and CONFIG_MODVERSIONS hashes every
# symbol, so a module from another build will not load into this image. This
# script keeps them together and regenerates the depmod index, so the recovery
# build never sees a stale half.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../scripts/nix/wrap.sh
. "$ROOT/scripts/nix/wrap.sh"
case "${1:-}" in
-h | --help) ;;
*) nix_reexec "$ROOT/scripts/nix/shell.nix" "$ROOT/scripts/import-kernel.sh" "$@" ;;
esac

ZIP=""
DEVICE_DIR="$ROOT/device"
KEEP=0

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
usage: import-kernel.sh --zip FILE [options]

  --zip FILE         the AnyKernel3 zip to take the kernel and modules from
  --device-dir DIR   the device tree to write into (default device)
  --keep             keep the temporary extraction directory
  -h, --help         this text
EOF
}

while [ $# -gt 0 ]; do
	case "$1" in
	--zip) ZIP="${2:?--zip needs a path}"; shift 2 ;;
	--device-dir) DEVICE_DIR="${2:?--device-dir needs a path}"; shift 2 ;;
	--keep) KEEP=1; shift ;;
	-h | --help) usage; exit 0 ;;
	*) die "unknown option '$1' (try --help)" ;;
	esac
done

[ -n "$ZIP" ] || die "--zip is required"
[ -f "$ZIP" ] || die "no such zip: $ZIP"
for tool in unzip tar depmod fsck.erofs; do
	command -v "$tool" >/dev/null 2>&1 || die "'$tool' is not in PATH"
done

WORK="$(mktemp -d)"
cleanup() { [ "$KEEP" -eq 1 ] || rm -rf "$WORK"; }
trap cleanup EXIT

echo "==> extracting $ZIP"
unzip -q "$ZIP" Image stage1_modules.tar.gz vdlkm_tapas.img -d "$WORK" \
	|| die "the zip does not carry Image, stage1_modules.tar.gz and vdlkm_tapas.img"

KREL="$(release_of "$WORK/Image")"
[ -n "$KREL" ] || die "the image carries no kernel release string"

MOD_DIR="$DEVICE_DIR/prebuilt/vendor/lib/modules/1.1"
STAGE="$WORK/stage1"
mkdir -p "$STAGE"
tar -xzf "$WORK/stage1_modules.tar.gz" -C "$STAGE"
find "$STAGE" -name '*.ko' -print -quit | grep -q . \
	|| die "the stage1 tarball carries no modules"

echo "==> replacing the tree"
rm -rf "$DEVICE_DIR/prebuilt/kernel" "$MOD_DIR"
mkdir -p "$MOD_DIR" "$DEVICE_DIR/prebuilt"
cp -a "$WORK/Image" "$DEVICE_DIR/prebuilt/kernel"

# Everything the first-stage ramdisk ships, plus whatever the device tree names
# that only the vendor_dlkm image has (icnss2, qca_cld3_wlan, the IPA stack).
find "$STAGE" -maxdepth 1 -name '*.ko' -exec cp -a {} "$MOD_DIR/" \;

MAINLINE="$(cd "$MOD_DIR" && ls -1 *.ko | sort)"

# camera.ko is not in either device.mk list because the GUI loads it lazily
# when the torch is switched on, and it looks in the ramdisk first. Keeping it
# here means the flashlight works before anything mounts vendor_dlkm.
RAMDISK_EXTRA="camera.ko"

WANTED="$( { awk '/TW_LOAD_VENDOR_MODULES|TW_POST_DECRYPT_MODULES/ {
		while (match($0, /[A-Za-z0-9_.-]+\.ko/)) {
			print substr($0, RSTART, RLENGTH); $0 = substr($0, RSTART + RLENGTH)
		}
	}' "$DEVICE_DIR/device.mk"; printf '%s\n' "$RAMDISK_EXTRA"; } | sort -u)"
EXTRA="$(comm -13 <(printf '%s\n' "$MAINLINE") <(printf '%s\n' "$WANTED") || true)"
if [ -n "$EXTRA" ]; then
	echo "==> taking the vendor_dlkm modules the device tree names"
	mkdir -p "$WORK/vdlkm"
	fsck.erofs --extract="$WORK/vdlkm" --overwrite "$WORK/vdlkm_tapas.img" >/dev/null 2>&1 \
		|| die "could not extract vdlkm_tapas.img"
	while IFS= read -r mod; do
		src="$(find "$WORK/vdlkm" -name "$mod" -print -quit)"
		[ -n "$src" ] || die "$mod is named by device.mk but is in neither the stage1 tarball nor the vendor_dlkm image"
		cp -a "$src" "$MOD_DIR/"
	done <<<"$EXTRA"
fi

echo "==> indexing"
INDEX_LOG="$WORK/depmod.log"
if ! depmod -b "$DEVICE_DIR/prebuilt/vendor" 1.1 2>"$INDEX_LOG"; then
	cat "$INDEX_LOG" >&2
	die "depmod failed"
fi
# These three only say the build tree's own bookkeeping is absent, which is
# expected for a directory assembled by hand.
grep -vE "could not open modules\.(order|builtin|builtin\.modinfo)" "$INDEX_LOG" >&2 || true

count="$(cd "$MOD_DIR" && ls -1 *.ko | wc -l)"
missing=0
while IFS= read -r mod; do
	[ -f "$MOD_DIR/$mod" ] || { echo "MISSING: $mod" >&2; missing=$((missing + 1)); }
done <<<"$WANTED"
[ "$missing" -eq 0 ] || die "$missing module(s) device.mk names are missing from $MOD_DIR"

echo "    kernel $KREL, $count modules, $(cd "$MOD_DIR" && ls -1 modules.dep >/dev/null && echo 'depmod index written')"
