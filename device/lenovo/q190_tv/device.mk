#
# Q190 TV OS - Device Configuration for Lenovo IdeaCentre Q190 (8 GB DDR3)
#
LOCAL_PATH := device/lenovo/q190_tv

# Replace Catapult / competing launchers with CleanYourTV Q190 Edition (sole integrated OS Home shell)
# plus Q190 bare-metal native kernel daemons
PRODUCT_PACKAGES += \
    CleanYourTV \
    q190-resmgrd \
    q190-sysopt \
    q190-fbsplash

# Q190 TV OS v1.5 (Final) adaptive scripts, Dual-WiFi Auto-Switcher, native kernel daemons, M5 input maps, configs & permissions
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/init.q190.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/init.q190.rc \
    $(LOCAL_PATH)/scripts/q190-hw-detect.sh:$(TARGET_COPY_OUT_VENDOR)/bin/q190-hw-detect.sh \
    $(LOCAL_PATH)/scripts/q190-wifi-mux.sh:$(TARGET_COPY_OUT_VENDOR)/bin/q190-wifi-mux.sh \
    $(LOCAL_PATH)/scripts/q190-resmgr-ctl.sh:$(TARGET_COPY_OUT_VENDOR)/bin/q190-resmgr-ctl.sh \
    $(LOCAL_PATH)/scripts/q190-audio-setup.sh:$(TARGET_COPY_OUT_VENDOR)/bin/q190-audio-setup.sh \
    $(LOCAL_PATH)/scripts/q190-selfheal.sh:$(TARGET_COPY_OUT_VENDOR)/bin/q190-selfheal.sh \
    $(LOCAL_PATH)/scripts/init.zram.q190.sh:$(TARGET_COPY_OUT_VENDOR)/etc/init.zram.sh \
    $(LOCAL_PATH)/scripts/q190-root-ctl.sh:$(TARGET_COPY_OUT_SYSTEM)/bin/q190-root-ctl \
    $(LOCAL_PATH)/scripts/q190-boot-mode.sh:$(TARGET_COPY_OUT_SYSTEM)/bin/q190-boot-mode \
    $(LOCAL_PATH)/scripts/q190-install-gapps.sh:$(TARGET_COPY_OUT_SYSTEM)/bin/q190-install-gapps \
    $(LOCAL_PATH)/scripts/q190-play-cert.sh:$(TARGET_COPY_OUT_SYSTEM)/bin/q190-play-cert \
    $(LOCAL_PATH)/scripts/q190-ota-tool.sh:$(TARGET_COPY_OUT_SYSTEM)/bin/q190-ota-tool \
    $(LOCAL_PATH)/input/M5.kl:$(TARGET_COPY_OUT_VENDOR)/usr/keylayout/M5.kl \
    $(LOCAL_PATH)/input/M5.idc:$(TARGET_COPY_OUT_VENDOR)/usr/idc/M5.idc \
    $(LOCAL_PATH)/configs/media_codecs_ffmpeg_c2_q190.xml:$(TARGET_COPY_OUT_VENDOR)/etc/media_codecs_ffmpeg_c2.xml \
    $(LOCAL_PATH)/configs/thermal-conf.q190.xml:$(TARGET_COPY_OUT_VENDOR)/etc/thermal-daemon/thermal-conf.xml \
    $(LOCAL_PATH)/permissions/privapp-permissions-q190.xml:$(TARGET_COPY_OUT_SYSTEM_EXT)/etc/permissions/privapp-permissions-q190.xml \
    $(LOCAL_PATH)/permissions/default-permissions-q190.xml:$(TARGET_COPY_OUT_PRODUCT)/etc/default-permissions/default-permissions-q190.xml

# Q190 TV OS v1.5 (Final) 8 GB RAM, Bare-Metal Kernel Resource Manager, Dual-WiFi Mux, Ultra-Light OS Home Shell & Security Properties
PRODUCT_SYSTEM_PROPERTIES += \
    ro.q190.version=Q190 TV OS v1.5 \
    ro.q190.build.channel=final \
    ro.q190.resmgr=1 \
    ro.q190.wifi.mux=1 \
    ro.q190.airmouse.m5=1 \
    ro.q190.home.mode=os_integrated_ultralight \
    ro.HOME_APP_ADJ=1 \
    ro.config.low_ram=false \
    ro.adb.secure=1 \
    persist.sys.root_access=0 \
    persist.device_config.activity_manager_native_boot.use_freezer=true \
    dalvik.vm.heapstartsize=16m \
    dalvik.vm.heapgrowthlimit=256m \
    dalvik.vm.heapsize=512m \
    dalvik.vm.heaptargetutilization=0.75 \
    dalvik.vm.heapminfree=4m \
    dalvik.vm.heapmaxfree=16m \
    ro.lmk.low=1001 \
    ro.lmk.medium=800 \
    ro.lmk.critical=0 \
    ro.lmk.psi_partial_stall_ms=70 \
    ro.lmk.psi_complete_stall_ms=700 \
    ro.lmk.swap_free_low_percentage=10 \
    ro.surface_flinger.max_frame_buffer_acquired_buffers=3 \
    ro.surface_flinger.enable_frame_rate_override=false \
    ro.surface_flinger.use_content_detection_for_refresh_rate=false \
    debug.sf.latch_unsignaled=1 \
    persist.sys.locale=de-DE \
    persist.sys.timezone=Europe/Berlin
