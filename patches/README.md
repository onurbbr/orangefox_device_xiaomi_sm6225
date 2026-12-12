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
