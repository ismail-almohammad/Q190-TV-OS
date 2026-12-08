#
# Q190 TV OS - LineageOS 21 TV (Android 14) Target for Lenovo IdeaCentre Q190
#
$(call inherit-product,$(SRC_TARGET_DIR)/product/core_64_bit.mk)
$(call inherit-product, device/google/atv/products/atv_base.mk)

TARGET_ATV_FORCE_1080_SCALING := false
$(call inherit-product, vendor/lineage/config/common_tv.mk)

# Use Zenith Linux 6.18+ kernel (NOT Android Go low_ram)
BOARD_IS_ZENITH_BUILD := true
BOARD_IS_GO_BUILD := false

$(call inherit-product, device/generic/x86_64_tv/device.mk)
$(call inherit-product, $(LOCAL_PATH)/device.mk)

PRODUCT_NAME := lineage_q190_tv
PRODUCT_DEVICE := q190_tv
PRODUCT_BRAND := Q190-TV-OS
PRODUCT_MANUFACTURER := Lenovo
PRODUCT_MODEL := IdeaCentre Q190 (Q190 TV OS)
