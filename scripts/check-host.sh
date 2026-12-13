#!/usr/bin/env bash
#
# Report what a build needs. Prints one line per requirement and exits non-zero
# when something is missing, so a broken machine fails here rather than forty
# minutes into a Soong build.
#
# The AOSP dependencies themselves are listed in docs/BUILDING-LOCALLY.md; the
# ones checked here are the tools whose absence breaks early and obscurely.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# On NixOS most of these live in scripts/nix/shell.nix; check from in there.
# shellcheck source=nix/wrap.sh
. "$ROOT/scripts/nix/wrap.sh"
nix_reexec "$ROOT/scripts/nix/shell.nix" "$ROOT/scripts/check-host.sh" "$@"

missing=0

ok() { printf '  %-28s %s\n' "$1" "$2"; }

# The image's release string is the first field of its vermagic, so it is
# always followed by " SMP": anchoring on that keeps the match from picking up
# unrelated dotted strings out of a 44 MB binary. What follows the version is
# not fixed, because build.sh can name the kernel after something other than
# the Android release and can leave out the KMI, the patch count or the sha.
release_of() {
	grep -aoE '[0-9]+\.[0-9]+\.[0-9]+-[A-Za-z0-9_.-]+ SMP' "$1" 2>/dev/null |
		head -n 1 | sed 's/ SMP$//'
}
bad() {
	printf '  %-28s MISSING%s\n' "$1" "${2:+ ($2)}"
	missing=$((missing + 1))
}

echo "==> build tools"
for tool in git python3 zip unzip curl rsync bc bison flex gcc g++ make; do
	if command -v "$tool" >/dev/null 2>&1; then
		ok "$tool" "$(command -v "$tool")"
	else
		bad "$tool"
	fi
done
# fetch-sources.sh installs repo itself when the distribution has no package.
if command -v repo >/dev/null 2>&1; then
	ok "repo" "$(command -v repo)"
else
	ok "repo" "not installed yet (fetch-sources.sh downloads it)"
fi

echo "==> kernel"
kernel="$ROOT/device/prebuilt/kernel"
if [ -s "$kernel" ]; then
	ok "kernel image" "$(du -h "$kernel" | cut -f1)"
	release="$(release_of "$kernel")"
	[ -n "$release" ] && ok "kernel release" "$release" || bad "kernel release" "no release string in the image"
else
	bad "kernel image" "missing $kernel"
fi
mods="$(ls -1 "$ROOT"/device/prebuilt/vendor/lib/modules/1.1/*.ko 2>/dev/null | wc -l)"
[ "$mods" -gt 0 ] && ok "modules" "$mods" || bad "modules" "nothing in device/prebuilt/vendor/lib/modules/1.1"

echo "==> disk"
free_gb="$(df -BG --output=avail "$ROOT" 2>/dev/null | tail -n1 | tr -dc '0-9')"
free_gb="${free_gb:-0}"
if [ "$free_gb" -ge 120 ]; then
	ok "free space" "${free_gb} GB"
else
	bad "free space" "${free_gb} GB, a full sync plus out/ wants about 120 GB"
fi

echo "==> memory"
mem_gb="$(awk '/MemTotal/{printf "%d", $2/1048576}' /proc/meminfo 2>/dev/null || echo 0)"
if [ "${mem_gb:-0}" -ge 12 ]; then
	ok "ram" "${mem_gb} GB"
else
	printf '  %-28s %s\n' "ram" "${mem_gb} GB (Soong may need swap)"
fi

echo "==> pins"
# shellcheck source=/dev/null
. "$ROOT/configs/ofox.env"
ok "OrangeFox branch" "$OFOX_BRANCH"

if [ "$missing" -ne 0 ]; then
	echo "==> $missing requirement(s) missing" >&2
	exit 1
fi
echo "==> everything needed is present"
