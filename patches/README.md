# Patches applied to the synced sources

`fox/` is fetched from the OrangeFox manifest, so it is not ours to edit and a
fix would be lost on the next sync. The files here are applied to the top of that
tree by `build.sh` (Phase 1b) after the device tree is staged. A patch that is
already in place is recognised, so running the build twice is harmless; a patch
that no longer applies stops the build with its name rather than producing a
tree nobody expected.

## 0001 — gate the hwcrypto HAL to board API 202504

`system/sepolicy/vendor/hal_hwcrypto_default.te` uses `hal_server_domain(...,
hal_hwcrypto)` unconditionally, but `hal_attribute(hwcrypto)` is declared only
for board API 202504 and later (`system/sepolicy/public/attributes`); below that
it sits in `private/attributes`, which the vendor policy compilation unit cannot
see. The release this tree builds, `ap2a`, sets `RELEASE_BOARD_API_LEVEL` to
202404, so `checkpolicy` stops with

```
system/sepolicy/vendor/hal_hwcrypto_default.te:2:ERROR 'attribute hal_hwcrypto_server is not declared'
```

The sibling `hal_mediaquality_default.te`, whose attribute is gated the same way,
is already wrapped in `starting_at_board_api(202504, ...)`, and its
`file_contexts` entry is wrapped too, so this is an omission in the snapshot
rather than a policy decision. The patch applies the same gate to both hwcrypto
places; the `file_contexts` line is included because otherwise it would name
`hal_hwcrypto_default_exec`, which the gate no longer defines at 202404.

Not done instead: raising `RELEASE_BOARD_API_LEVEL` to 202504, which would flip
every other 202504 gate in the platform policy; or declaring the attributes from
a device `BOARD_SEPOLICY_DIRS` file, which is concatenated after the platform
vendor policy and is too late for a single-pass `checkpolicy`.

## 0002 — read the modules from the ramdisk and keep the GUI in touch mode

Two problems in `bootable/recovery/kernel_module_loader.cpp`, both visible only
once the kernel and the modules come from different places than the ROM's:

1. `Stage_Post_Decrypt_Modules()` searched only `system_dlkm` and `vendor_dlkm`
   for the modules named in `TW_POST_DECRYPT_MODULES`. A build whose wifi stack
   ships in the recovery ramdisk (`/vendor/lib/modules/1.1`) or in vendor_boot
   (`/lib/modules`) therefore staged nothing, and `qca_cld3_wlan.ko` failed with
   "No such file or directory" even though the file was there. The patch adds
   those three directories to the search list.

2. `Load_Vendor_Modules()` set `of_request_switch_control_mode` whenever no
   module loaded, and the GUI turned that into the "Hardware GUI control"
   dialog. The count is the wrong signal: the touchscreen driver can be built
   into the kernel, and the dialog appeared on every recovery start although
   touch worked. The patch asks the input layer instead (`EVIOCGBIT(EV_ABS)` on
   `/dev/input/event*`, looking for `ABS_MT_POSITION_X`), so the dialog only
   appears when there really is no touchscreen to drive.

Not done instead: dropping the dialog altogether, which would remove the way
out for a device whose touch driver genuinely did not load.

## 0003 — light the torch through the camera flash device

The board's flash LED is a KTD2691 sitting on the camera's CCI bus. The vendor
kernel does not describe it as an LED class device: the camera driver
hard-codes the address (`0xc8 >> 1` on CCI master 1) and programs it through
the cam-flash V4L2 node. A mainline-style `leds-ktd2691` binding therefore
never appears on this device tree, and `GUIAction::flashlightImpl()` found
neither `/sys/class/leds/flashlight` nor the `led:torch_0`/`led:switch_0`
pair, so the button answered "Flashlight file not found".

The patch keeps the existing sysfs attempts and adds the vendor path as the
last resort: load `camera.ko` with its flash dependencies (`qcom-scm`,
`mem-prot`, `secure_buffer`, `mem_buf_dev`, `leds-qti-flash`) from whichever
module directory is visible, map and mount `vendor_dlkm` read-only through
`lptools` when it is not, open `cam-flash-dev`, send the acquire/config/
session packets, and toggle the torch current. The session is kept open
between presses, so the second press only rewrites the enable register.

Not done instead: porting `leds-ktd2691.c` from mainline, which needs a
device-tree node the stock DT does not have, and editing the camera driver
to register an LED class device, which would have to be repeated on every
vendor drop.

## 0004 — ignore dynamic partitions that are already gone

`Unmap_Super_Devices()` destroys every logical partition it knows about and
aborts the whole operation the moment one of them cannot be destroyed. After a
`super.img` flash (or a second Format Data) the mapper nodes are already gone,
so `DestroyLogicalPartition()` fails and Format Data stops with "Unable to
unmap dynamic partitions" before it ever reaches the filesystem.

The patch checks `lstat("/dev/block/mapper/<name>")` first and treats a missing
node as already destroyed. The `-cow` counterpart was already guarded this
way; only the main partition was not. The second loop in the same function
walks `/dev/block/mapper` itself and needs no change.
