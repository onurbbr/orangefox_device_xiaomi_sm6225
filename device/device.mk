#
# Copyright (C) 2023 The Android Open Source Project
#
# SPDX-License-Identifier: Apache-2.0
#
# Copyright (C) 2024-2026 The OrangeFox Recovery Project
# SPDX-License-Identifier: GPL-3.0-or-later
#

# Configure base.mk
$(call inherit-product, $(SRC_TARGET_DIR)/product/base.mk)

# Configure core_64_bit_only.mk
$(call inherit-product, $(SRC_TARGET_DIR)/product/core_64_bit_only.mk)

# Configure virtual A/B
$(call inherit-product, $(SRC_TARGET_DIR)/product/virtual_ab_ota.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/virtual_ab_ota/launch_with_vendor_ramdisk.mk)

# Enable updating of APEXes
$(call inherit-product, $(SRC_TARGET_DIR)/product/updatable_apex.mk)

# Enable developer GSI keys
$(call inherit-product, $(SRC_TARGET_DIR)/product/developer_gsi_keys.mk)

# Configure emulated_storage.mk
$(call inherit-product, $(SRC_TARGET_DIR)/product/emulated_storage.mk)

# devices
TARGET_OTA_ASSERT_DEVICE := topaz,tapas,sapphire,sapphiren

# Boot control, Firmware
PRODUCT_PACKAGES += \
    android.hardware.boot@1.2-impl-qti.recovery \
    miui_prebuilt

# FastbootD support
PRODUCT_PACKAGES += \
    android.hardware.fastboot@1.1-impl-mock \
    fastbootd

# Update engine
PRODUCT_PACKAGES += \
    update_engine \
    update_engine_sideload \
    update_verifier

PRODUCT_PACKAGES_DEBUG += \
    update_engine_client

PRODUCT_PACKAGES += \
    otapreopt_script \
    checkpoint_gc

# API
PRODUCT_SHIPPING_API_LEVEL  := 31
PRODUCT_TARGET_VNDK_VERSION := 33
BOARD_SHIPPING_API_LEVEL := 31
SHIPPING_API_LEVEL := 31

# Dynamic partitions
PRODUCT_USE_DYNAMIC_PARTITIONS := true
PRODUCT_BUILD_SUPER_PARTITION  := false

# Virtual A/B
AB_OTA_UPDATER := true
AB_OTA_PARTITIONS += \
    boot \
    dtbo \
    init_boot \
    odm \
    product \
    recovery \
    system \
    system_dlkm \
    system_ext \
    vbmeta \
    vbmeta_system \
    vendor \
    vendor_boot \
    vendor_dlkm

AB_OTA_POSTINSTALL_CONFIG += \
    RUN_POSTINSTALL_system=true \
    POSTINSTALL_PATH_system=system/bin/otapreopt_script \
    FILESYSTEM_TYPE_system=erofs \
    POSTINSTALL_OPTIONAL_system=true

AB_OTA_POSTINSTALL_CONFIG += \
    RUN_POSTINSTALL_vendor=true \
    POSTINSTALL_PATH_vendor=bin/checkpoint_gc \
    FILESYSTEM_TYPE_vendor=erofs \
    POSTINSTALL_OPTIONAL_vendor=true

PRODUCT_EXTRA_RECOVERY_KEYS += \
    vendor/recovery/security/miui

# Soong namespaces
PRODUCT_SOONG_NAMESPACES += \
	$(DEVICE_PATH) \
	vendor/qcom/opensource/commonsys-intf/display

# TWRP - Specifics
TW_THEME                := portrait_hdpi
TW_DEFAULT_LANGUAGE     := en
TW_USE_TOOLBOX          := true
TW_INCLUDE_NTFS_3G      := true
TW_INCLUDE_FUSE_EXFAT   := true
TW_INCLUDE_FUSE_NTFS    := true
TW_INCLUDE_REPACKTOOLS  := true
TW_INCLUDE_RESETPROP    := true
TW_INCLUDE_LIBRESETPROP := true
TW_DEFAULT_BRIGHTNESS   := 1020
TW_MAX_BRIGHTNESS       := 2047
TW_EXTRA_LANGUAGES      := true
TW_EXCLUDE_APEX         := true
TW_INCLUDE_FASTBOOTD    := true
TWRP_INCLUDE_LOGCAT     := true
TW_INCLUDE_PYTHON       := true
TW_NO_SCREEN_BLANK      := true
TW_FRAMERATE            := 120

# Blacklist Goodix fingerprint. There's no reason to include this input in recovery
TW_INPUT_BLACKLIST := "uinput-goodix"

# CPU temperature needs the tsens block, and the kernel has no driver bound to
# it: the sensor node describes itself as qcom,tsens24xx, which 6.18 does not
# match, and the port that taught it was dropped because Android stopped
# booting with it. Until that is fixed properly the only thermal zones are the
# battery sensors, and pointing this at one of those would label a battery
# reading as the CPU. TWRP disables the reading when the path does not exist.
TW_BRIGHTNESS_PATH      := "/sys/class/backlight/panel0-backlight/brightness"
# 6.18.39 names: ashmem, the touch drivers and the charger fuel gauge.
# qti_battery_charger.ko does not exist in this kernel; the board charges through
# nopmi-chg and sm5602_fg, and ashmem is a module rather than built in.
#
# Only the modules the recovery needs before it can draw are loaded here. The
# WLAN stack is deliberately not in this list: icnss2 waits for firmware and for
# a modem that is not running in recovery, so insmod sits there instead of
# returning, and the boot never reaches the UI. The WLAN modules are staged after
# decryption instead (TW_POST_DECRYPT_MODULES), and only if OF_ENABLE_WLAN is on.
TW_LOAD_VENDOR_MODULES  += "ashmem.ko xiaomi_touch.ko focaltech_fts_i2c.ko
TW_LOAD_VENDOR_MODULES  += goodix_ts.ko nt36xxx-i2c.ko synaptics_tcm_ts.ko
TW_LOAD_VENDOR_MODULES  += leds-qpnp-vibrator-ldo-tz.ko nopmi-chg.ko sm5602_fg.ko"
# The 6.18 modules live in vendor/lib/modules/1.1 only; scanning the -gki
# directories finds nothing and costs a probe per module.
TW_LOAD_VENDOR_MODULES_EXCLUDE_GKI := true
# qca_cld3_wlan depends on icnss2, and icnss2 in turn needs cnss_prealloc and
# wlan_firmware_service; without them insmod rejects the WLAN module with "No
# such file or directory" because the dependency symbol is missing. They are
# listed before it in load order. icnss2 is safe here: by this point /vendor is
# mounted, so the firmware it asks for is available.
TW_POST_DECRYPT_MODULES := "cfg80211.ko cnss_prealloc.ko wlan_firmware_service.ko icnss2.ko gsim.ko ipam.ko qca_cld3_wlan.ko"

TW_BATTERY_SYSFS_WAIT_SECONDS := 6
TW_EXCLUDE_DEFAULT_USB_INIT   := true
TW_USE_SERIALNO_PROPERTY_FOR_DEVICE_ID := true

ifeq ($(FIXED_HAPTICS),1)
  TW_SUPPORT_INPUT_AIDL_HAPTICS := true
  TW_SUPPORT_INPUT_AIDL_HAPTICS_FQNAME := "IVibrator/vibratorfeature"
  TW_SUPPORT_INPUT_AIDL_HAPTICS_FIX_OFF := true
else
   TW_NO_HAPTICS := true
endif

# TWRP - Crypto
TW_INCLUDE_CRYPTO               := true
TW_INCLUDE_CRYPTO_FBE           := true
TW_INCLUDE_FBE_METADATA_DECRYPT := true
BOARD_USES_QCOM_FBE_DECRYPTION  := true
PLATFORM_VERSION                := 99.87.36
PLATFORM_VERSION_LAST_STABLE    := $(PLATFORM_VERSION)

PLATFORM_SECURITY_PATCH := 2127-12-31
VENDOR_SECURITY_PATCH   := $(PLATFORM_SECURITY_PATCH)
BOOT_SECURITY_PATCH     := $(PLATFORM_SECURITY_PATCH)

# set the fscrypt policy - currently needed for backup/restore in the 14.1 branch
TW_USE_FSCRYPT_POLICY := 2
#
