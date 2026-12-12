# Building locally

## What a build needs

- Linux x86_64 (the AOSP toolchain is a Linux prebuilt).
- `git`, `python3`, `curl`, `rsync`, `zip`, `unzip`, plus the AOSP
  dependencies: `bc bison build-essential ccache cpio flex fontconfig
  g++-multilib gcc-multilib git-lfs gnupg gperf imagemagick lib32ncurses-dev
  lib32readline-dev lib32z1-dev libelf-dev liblz4-tool libncurses-dev
  libncurses6 libsdl1.2-dev libssl-dev libxml2 libxml2-utils lzop
  openjdk-17-jdk-headless pngcrush schedtool squashfs-tools xsltproc zip
  zlib1g-dev zstd xz-utils`. `repo` is downloaded on first use if the
  distribution does not carry it.
- About 120 GB free: the sync is roughly 100 GB and `out/` adds tens of GB.
- 16 GB of RAM, or less with swap. Soong runs `soong_build` in Go and the link
  steps are the peak; `GOMEMLIMIT=11GiB` and `GOGC=30` are what CI uses, and a
  20 GB swap file keeps a smaller machine alive.

`scripts/check-host.sh` reports all of this and exits non-zero when something
is missing.

### NixOS

AOSP does not build on a plain NixOS host: Soong runs prebuilt binaries that
expect the FHS layout (`/lib64/ld-linux-x86-64.so.2`, `/bin/bash`, the usual
`/usr/lib` search path) and needs JDK 17, which a current channel does not
install by default.

`scripts/nix/shell.nix` provides all of it through `buildFHSEnv`, and both
`build.sh` and `scripts/fetch-sources.sh` re-enter it by themselves:

```sh
./build.sh            # prints "NixOS: entering scripts/nix/shell.nix" and continues
```

Nothing else has to be installed. To get a shell with the same tools:

```sh
nix-shell scripts/nix/shell.nix
```

`repo` is a single Python script rather than a package, and Nixpkgs has none,
so `scripts/fetch-sources.sh` downloads it once into
`~/.cache/orangefox-build/bin` when it is missing — the same happens on any
distribution that does not ship it.

## The one input

```sh
scripts/fetch-sources.sh     # OrangeFox fox_16.0 into fox/  (~100 GB, slow)
```

The kernel image and its modules are already in the tree under
`device/prebuilt/`: they came out of one kernel build, and they have to stay
together. `build.sh` reads the release string out of the image for the artifact
name, and stops before compiling when a module named in `device/device.mk` is not
in `device/prebuilt/vendor/lib/modules/1.1/`.

## Building

```sh
./build.sh               # everything: fetch, lunch, m, package
./build.sh --no-fetch    # sources already synced
```

`build.sh` picks the lunch target from the tree: `twrp_topaz-<release>-eng` for
each `build/release/build_config/*.scl` (fox_16.0 requires the three-part form),
falling back to `twrp_topaz-eng`, and prints which one it used. It exports
`ALLOW_MISSING_DEPENDENCIES=true`,
`FOX_BUILD_DEVICE=topaz`, `FOX_BUILD_TYPE=Unofficial`, `LC_ALL=C`,
`GOMEMLIMIT=11GiB`, `GOGC=30`, and turns ccache off.

The result lands in `out-release/`: the recovery image, the OrangeFox zip and a
`SHA256SUMS`.

## When it fails

- **`lunch: unknown command`** — `build/envsetup.sh` was not sourced; run through
  `./build.sh`, which does it.
- **`Couldn't locate` for every lunch target** — the device tree was not staged
  into `fox/device/xiaomi/topaz`; `./build.sh` does that in Phase 1.
- **Recovery boots and then crash-loops with `ashmem_create_region`** — `ashmem.ko`
  is missing or not loaded. Check `device/prebuilt/vendor/lib/modules/1.1/ashmem.ko`
  exists and that `on early-init` in `init.recovery.qcom.rc` insmods it.
- **A module fails to load with a `vermagic` or unknown-symbol error** — the image
  and the modules are from different builds. Replace both together from one kernel
  build; never mix an image with another build's modules.
- **`soong_build` is killed** — it was the OOM killer. Add swap, lower `--jobs`, keep
  `GOMEMLIMIT` set.
- **`focaltech_ts_i2c.ko` / `goodix_ts_9896.ko` not found** — the tree still has the
  stock 5.15 module lists; this kernel builds `focaltech_fts_i2c.ko` and `goodix_ts.ko`.

## Building in CI

`.github/workflows/build.yml` runs the same steps on `ubuntu-24.04`: free disk and a
20 GB swap file, the AOSP dependencies, `fetch-sources.sh`, then
`build.sh --no-fetch`, and it verifies `SHA256SUMS` and uploads
`recovery-ofox-*.img`, `OrangeFox-*.zip` and `SHA256SUMS` as
`OrangeFox-16.0-topaz`.
