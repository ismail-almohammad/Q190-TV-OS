#!/vendor/bin/sh
# Q190 TV OS v1.5 - 8 GB DDR3 RAM & ZRAM Optimization
# Avoids aggressive Android Go / low-RAM swapping on 8 GB Lenovo Q190 systems.

configure_q190_memory() {
    local mem_kb mem_mb zram_mb comp="lz4" swap_val="30"
    mem_kb=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null)
    mem_mb=$(( ${mem_kb:-4194304} / 1024 ))

    if [ "$mem_mb" -ge 6144 ]; then
        zram_mb=2048
        swap_val=30
    elif [ "$mem_mb" -ge 3072 ]; then
        zram_mb=1536
        swap_val=45
    else
        zram_mb=$(( mem_mb / 2 ))
        swap_val=60
    fi

    echo 0 > /proc/sys/vm/page-cluster 2>/dev/null || true
    echo "$swap_val" > /proc/sys/vm/swappiness 2>/dev/null || true
    echo 60 > /proc/sys/vm/vfs_cache_pressure 2>/dev/null || true
    echo 15 > /proc/sys/vm/dirty_ratio 2>/dev/null || true
    echo 5 > /proc/sys/vm/dirty_background_ratio 2>/dev/null || true

    if [ -f /sys/block/zram0/disksize ]; then
        if ! grep -q '^/dev/block/zram0 ' /proc/swaps 2>/dev/null; then
            swapoff /dev/block/zram0 2>/dev/null || true
            echo 1 > /sys/block/zram0/reset 2>/dev/null || true
            if grep -qw "$comp" /sys/block/zram0/comp_algorithm 2>/dev/null; then
                echo "$comp" > /sys/block/zram0/comp_algorithm 2>/dev/null || true
            fi
            echo "${zram_mb}M" > /sys/block/zram0/disksize 2>/dev/null || true
            if [ -e /sys/kernel/slab/zs_handle/store_user ]; then
                echo 0 > /sys/kernel/slab/zs_handle/store_user 2>/dev/null || true
            fi
            if [ -e /sys/kernel/slab/zspage/store_user ]; then
                echo 0 > /sys/kernel/slab/zspage/store_user 2>/dev/null || true
            fi
            mkswap /dev/block/zram0 >/dev/null 2>&1 || true
            swapon /dev/block/zram0 -p 32758 >/dev/null 2>&1 || true
        fi
        if grep -q '^/dev/block/zram0 ' /proc/swaps 2>/dev/null; then
            setprop vendor.q190.zram.size "${zram_mb} MB (${comp})" 2>/dev/null || true
            [ -z "$(getprop ro.q190.zram.size 2>/dev/null)" ] && setprop ro.q190.zram.size "${zram_mb} MB (${comp})" 2>/dev/null || true
            [ -z "$(getprop ro.q190.zram.active 2>/dev/null)" ] && setprop ro.q190.zram.active "1" 2>/dev/null || true
        else
            setprop vendor.q190.zram.size "inactive" 2>/dev/null || true
            [ -z "$(getprop ro.q190.zram.active 2>/dev/null)" ] && setprop ro.q190.zram.active "0" 2>/dev/null || true
        fi
        [ -z "$(getprop ro.q190.vm.swappiness 2>/dev/null)" ] && setprop ro.q190.vm.swappiness "${swap_val}" 2>/dev/null || true
        [ -z "$(getprop ro.q190.vm.page_cluster 2>/dev/null)" ] && setprop ro.q190.vm.page_cluster "0" 2>/dev/null || true
    fi
}

if ! grep -q 'DISABLE_ZRAM=1' /proc/cmdline 2>/dev/null; then
    configure_q190_memory
fi
exit 0
