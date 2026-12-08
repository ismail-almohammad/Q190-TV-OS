#
# Q190 TV OS - BoardConfig for Lenovo IdeaCentre Q190
# Supports ALL documented Q190 CPUs: Celeron 887/1007U/1017U, Pentium 2117U/2127U,
# Core i3-2365M, Core i3-3217U (Sandy Bridge / Ivy Bridge — NO AVX2, Celeron/Pentium NO AVX1!)
#
include device/generic/x86_64_tv/BoardConfig.mk

# Safe baseline ISA across ALL Q190 CPUs (SSE4.2 + POPCNT; never requires AVX1/AVX2)
TARGET_ARCH_VARIANT := silvermont
TARGET_2ND_ARCH_VARIANT := silvermont
TARGET_CPU_VARIANT := generic
TARGET_2ND_CPU_VARIANT := generic

# Mesa Crocus (Intel Gen 6 Sandy Bridge & Gen 7 Ivy Bridge) + safe software fallbacks
BOARD_GPU_DRIVERS := crocus i915 virgl
BOARD_MESA3D_GALLIUM_DRIVERS := crocus i915 virgl softpipe llvmpipe
BOARD_MESA3D_VULKAN_DRIVERS := intel_hasvk virtio swrast
BOARD_MESA3D_GALLIUM_VA := enabled
BOARD_MESA3D_VIDEO_CODECS := h264dec vc1dec

# Kernel: Zenith 6.18 + Q190 diffconfig fragment + SELinux Enforcing
KERNEL_DIR := kernel/x86/zenith
TARGET_KERNEL_SOURCE := $(KERNEL_DIR)
TARGET_KERNEL_DIFFCONFIG := \
    device/generic/x86_64_tv/selinux_diffconfig \
    device/lenovo/q190_tv/kernel/q190_defconfig.fragment

# Bootloader / Kernel cmdline tuned for bare-metal Q190 Sandy/Ivy Bridge
BOARD_KERNEL_CMDLINE := \
    intel_pstate=passive \
    drm.vblankoffdelay=1 \
    snd_hda_intel.index=0 \
    snd_usb_audio.index=1 \
    snd_hda_intel.power_save=0 \
    btusb.enable_autosuspend=n \
    rtl8188ee.aspm=0 \
    rtl8188ee.ips=0 \
    rtl8188ee.fwlps=0 \
    rtl8188ee.swlps=0 \
    rtl8188ee.swenc=1 \
    audit_backlog_limit=4096

# SELinux Enforcing
BOARD_SEPOLICY_DIRS += device/lenovo/q190_tv/sepolicy
