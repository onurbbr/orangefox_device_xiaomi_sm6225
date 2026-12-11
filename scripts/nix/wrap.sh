#!/usr/bin/env bash
# Re-enter the build inside a nix-shell on NixOS.
#
# AOSP's prebuilt binaries expect the classic FHS layout, which NixOS does not
# have. scripts/nix/shell.nix provides it through buildFHSEnv, and this
# function re-executes the command inside that sandbox so build.sh and
# fetch-sources.sh work here exactly as they do on the CI image.
#
#   nix_reexec <shell.nix> <command> [args...]
#
# Runs the command unchanged on any other system, where the distribution is
# expected to provide the same tools.
#
# `nix-shell --run` does not enter a buildFHSEnv sandbox, so the command is
# written to a file and fed to the shell on stdin, which does.

nix_reexec() {
	[ "${FOX_IN_NIX_SHELL:-0}" = "1" ] && return 0
	[ -r /etc/os-release ] || return 0

	local id id_like
	id="$(. /etc/os-release; printf '%s' "${ID:-}")"
	id_like="$(. /etc/os-release; printf '%s' "${ID_LIKE:-}")"
	case " $id $id_like " in
	*" nixos "*) ;;
	*) return 0 ;;
	esac

	local shell_nix="$1"
	shift
	if ! command -v nix-shell >/dev/null 2>&1; then
		echo "ERROR: this is NixOS but nix-shell is not in PATH; cannot enter $shell_nix" >&2
		exit 1
	fi
	if [ ! -r "$shell_nix" ]; then
		echo "ERROR: $shell_nix is missing" >&2
		exit 1
	fi

	local root script rc
	root="$(cd "$(dirname "$shell_nix")/../.." && pwd)"
	script="$(mktemp "${TMPDIR:-/tmp}/orangefox-nix.XXXXXX")"
	{
		echo 'export FOX_IN_NIX_SHELL=1'
		printf 'exec'
		printf ' %q' "$@"
		printf '\n'
	} >"$script"

	echo "=== NixOS: entering $shell_nix (set FOX_IN_NIX_SHELL=1 to skip) ==="
	nix-shell --argstr foxRoot "$root" "$shell_nix" <"$script"
	rc=$?
	rm -f "$script"
	exit "$rc"
}
