# OrangeFox Recovery for the Xiaomi Redmi Note 12 4G (`tapas` / `topaz`)

An OrangeFox `fox_16.0` device tree for the Redmi Note 12 4G (`tapas`) and its NFC
variant (`topaz`), built against the Linux 6.18 kernel from
[`android_kernel_xiaomi_sm6225`](https://github.com/onurbbr/android_kernel_xiaomi_sm6225)
instead of the 5.15 kernel the phone ships.

## What is here

The repository holds the device tree, the kernel it was built with, and the build
scripts. It does not hold the OrangeFox sources, which are synced at build time:

- `device/` — the official [`OrangeFox/device/topaz`](https://gitlab.com/OrangeFox/device/topaz)
  tree at branch `fox_16.0`, adapted for the 6.18 kernel.
- `device/prebuilt/kernel` and `device/prebuilt/vendor/lib/modules/1.1/` — the
  recovery kernel image and the modules that were linked with it.
- `configs/ofox.env` — the OrangeFox manifest branch and the sync helper.
- `scripts/fetch-sources.sh`, `scripts/check-host.sh`.
- `scripts/nix/shell.nix` — the FHS environment a build needs on NixOS.
- `build.sh` — one entry point: fetch, stage, build, package.
- `.github/workflows/build.yml` — the same thing on GitHub Actions.

## Why the image and the modules are committed together

Recovery runs on the kernel image, and every module it loads must be built by the
same compiler with the same configuration: the kernel enables LTO and CFI, so a
module records type hashes and a `vermagic` that only match its own build. The
image and the modules are therefore kept as one set. `build.sh` reads the release
string out of the image, refuses to build when a module the device tree loads by
name is missing, and reads the `vermagic` every module carries to check that the
whole directory was built by that same image.

## Why the module names are not the stock ones

The stock ROM's lists name `focaltech_ts_i2c.ko`, `goodix_ts_9896.ko` and
`qti_battery_charger.ko`. This kernel builds `focaltech_fts_i2c.ko`, `goodix_ts.ko`,
`nopmi-chg.ko` and `sm5602_fg.ko`, and has no `qti_battery_charger` at all. It also
builds `ashmem` as a module, so recovery loads `ashmem.ko` in `on early-init`,
before the GUI calls `ashmem_create_region`.

## Building

```sh
scripts/check-host.sh                  # tools, disk, memory
./build.sh                             # fetch, build, package
```

`build.sh` options: `--no-fetch` (use the sources already in `fox/`),
`--fetch-only`, `--jobs N`, `--out DIR`, `--device-dir DIR`.

The first build syncs the OrangeFox `fox_16.0` manifest (about 100 GB on disk). A
build needs about 120 GB free, 16 GB of RAM, and takes a while;
`docs/BUILDING-LOCALLY.md` has the details and the failure modes.

On NixOS nothing has to be installed: both scripts notice the distribution and
re-enter `scripts/nix/shell.nix`, which supplies the JDK 17 and the FHS layout the
AOSP prebuilt tools expect. `repo` is downloaded into
`~/.cache/orangefox-build/bin` on first use on any distribution that lacks it.

The output lands in `out-release/`:

```
recovery-ofox-6.18.39-android17-6-00031-g828e77c9db0b-topaz.img
OrangeFox-R12.0-Unofficial-topaz.zip
SHA256SUMS
```

## Installing

Flash the `OrangeFox-*.zip` from an existing recovery, or fastboot the image into
the recovery partition (`fastboot flash recovery recovery-ofox-*.img`, then
`fastboot reboot recovery`). The tree declares
`TARGET_OTA_ASSERT_DEVICE := topaz,tapas,sapphire,sapphiren`, so the installer
accepts any of those boards; only `tapas`/`topaz` have been used with this kernel.

## Status

Built and booted on `tapas` with the 6.18.39 kernel: display, touch, USB, ADB,
MTP, sideload, fastbootd, decryption, flashing and the recovery UI work. The
device tree itself is upstream's; this repository changes the kernel, the module
lists and the ashmem load, and nothing else.

## Licence

`LICENSE` is GPL-2.0 and covers this repository's own scripts. The files under
`device/` keep the licences in their headers — Apache-2.0 for the AOSP-derived
files, GPL-3.0-or-later for the OrangeFox-derived ones. `NOTICE` records where each
part comes from.
