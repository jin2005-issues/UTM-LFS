#!/usr/bin/env bash
# =============================================================================
# 02-system-build.sh — Build the UTM Linux root filesystem
# Runs inside QEMU user-mode chroot (or native ARM64 machine)
# =============================================================================
set -euo pipefail

export MAKEFLAGS="-j$(nproc)"
export TZ=UTC
export LC_ALL=POSIX

PREFIX="/usr"
SYSROOT="${SYSROOT:-/opt/utm-linux/cross/aarch64-unknown-linux-gnu}"
CROSS_PREFIX="${SYSROOT}/bin/aarch64-unknown-linux-gnu-"

CC="${CROSS_PREFIX}gcc"
AR="${CROSS_PREFIX}ar"
RANLIB="${CROSS_PREFIX}ranlib"
STRIP="${CROSS_PREFIX}strip"
SYSROOT_USR="$SYSROOT/usr"

# Versions
BUSYBOX_VER="1.36.1"
BASH_VER="5.2"
COREUTILS_VER="9.5"
ZLIB_VER="1.3.1"
OPENSSL_VER="3.3.1"
WGET_VER="1.24.5"
XZ_VER="5.6.2"
OPENRC_VER="0.54"
GRUB_VER="2.14"
LINUX_VER="6.14"
MPFR_VER="4.2.1"
GMP_VER="6.3.0"
MPC_VER="1.3.1"

info() { echo -e "\033[1;34m[INFO]\033[0m $*"; }
ok()   { echo -e "\033[0;32m[OK]\033[0m   $*"; }

need_root() {
    if [[ $EUID -ne 0 ]]; then echo "[ERROR] Need root." >&2; exit 1; fi
}

# =============================================================================
# 1. Directory skeleton
# =============================================================================
create_skeleton() {
    need_root
    info "Creating root filesystem skeleton..."

    local dirs=(
        bin boot dev etc etc/init.d etc/runlevels
        etc/runlevels/boot etc/runlevels/default etc/runlevels/shutdown etc/runlevels/sysinit
        home lib lib64 media mnt opt proc root
        sbin srv sys tmp usr usr/bin usr/lib
        usr/sbin usr/share usr/share/zoneinfo usr/share/zoneinfo/Asia
        var var/cache var/lib var/log var/tmp
        opt/utmpkg opt/utmpkg/db opt/utmpkg/cache opt/utmpkg/tmp
        opt/utmpkg/log
        boot/grub boot/grub/i386-pc
    )

    for d in "${dirs[@]}"; do
        mkdir -p "/$d"
    done

    # FHS symlinks
    ln -sf usr/bin     /bin
    ln -sf usr/sbin    /sbin
    ln -sf usr/lib     /lib
    ln -sf usr/lib     /lib64
    ln -sf ../usr/bin  /bin
    ln -sf ../usr/sbin /sbin
    ln -sf ../usr/lib  /lib
    ln -sf lib         /lib64

    ok "Skeleton created."
}

# =============================================================================
# 2. Compile BusyBox (static, all-in-one utilities)
# =============================================================================
build_busybox() {
    info "Building BusyBox $BUSYBOX_VER (static)..."
    rm -rf /tmp/busybox-src
    mkdir -p /tmp/busybox-src
    tar -xzf "sources/busybox-$BUSYBOX_VER.tar.bz2" -C /tmp/busybox-src --strip-components=1
    cd /tmp/busybox-src

    # Static build with all applets
    make defconfig
    sed -i 's/# CONFIG_STATIC is not set/CONFIG_STATIC=y/' .config
    sed -i 's/CONFIG_FEATURE_IPV6=y/# CONFIG_FEATURE_IPV6 is not set/' .config

    make -j"$(nproc)" CC="${CC}" AR="${AR}" CROSS_COMPILE="${CROSS_PREFIX}"
    make install CC="${CC}" AR="${AR}" CROSS_COMPILE="${CROSS_PREFIX}"

    # Install to system
    cp -a _install/* /

    # Create essential symlinks busybox doesn't install
    [[ ! -e /sbin/reboot   ]] && ln -s /bin/busybox /sbin/reboot
    [[ ! -e /sbin/poweroff ]] && ln -s /bin/busybox /sbin/poweroff
    [[ ! -e /sbin/halt     ]] && ln -s /bin/busybox /sbin/halt
    [[ ! -e /sbin/shutdown ]] && ln -s /bin/busybox /sbin/shutdown

    ok "BusyBox installed."
    cd /
}

# =============================================================================
# 3. Compile Bash
# =============================================================================
build_bash() {
    info "Building Bash $BASH_VER..."
    rm -rf /tmp/bash-src
    mkdir -p /tmp/bash-src
    tar -xzf "sources/bash-$BASH_VER.tar.gz" -C /tmp/bash-src --strip-components=1
    cd /tmp/bash-src

    ./configure --prefix=/usr \
        --without-bash-malloc \
        --with-installed-readline \
        ac_cv_func_working_gtty=yes \
        ac_cv_func_getpgrp_void=yes

    make -j"$(nproc)" CC="${CC}"
    make install

    # Replace sh symlink
    rm -f /bin/sh
    ln -s bash /bin/sh

    ok "Bash installed."
    cd /
}

# =============================================================================
# 4. Compile zlib
# =============================================================================
build_zlib() {
    info "Building zlib $ZLIB_VER..."
    rm -rf /tmp/zlib-src
    mkdir -p /tmp/zlib-src
    tar -xzf "sources/zlib-$ZLIB_VER.tar.gz" -C /tmp/zlib-src --strip-components=1
    cd /tmp/zlib-src

    CHOST=aarch64-unknown-linux-gnu \
    ./configure --prefix=/usr --shared

    make -j"$(nproc)" CC="${CC}" AR="${AR}"
    make install

    ok "zlib installed."
    cd /
}

# =============================================================================
# 5. Compile OpenSSL
# =============================================================================
build_openssl() {
    info "Building OpenSSL $OPENSSL_VER..."
    rm -rf /tmp/openssl-src
    mkdir -p /tmp/openssl-src
    tar -xzf "sources/openssl-$OPENSSL_VER.tar.gz" -C /tmp/openssl-src --strip-components=1
    cd /tmp/openssl-src

    # Configure for aarch64
    ./Configure --prefix=/usr shared linux-aarch64 \
        -fPIC -Wa,--noexecstack \
        --with-zlib-include=/usr/include \
        --with-zlib-lib=/usr/lib

    make -j"$(nproc)" CC="${CC}" AR="${AR}" RANLIB="${RANLIB}"
    make install INSTALL_PREFIX=/ DESTDIR=

    # Fix lib naming
    [[ -f /usr/lib/libcrypto.so.3 ]] || {
        ln -sf /usr/lib/libcrypto.so.3 /usr/lib/libcrypto.so
        ln -sf /usr/lib/libssl.so.3   /usr/lib/libssl.so
    }

    ok "OpenSSL installed."
    cd /
}

# =============================================================================
# 6. Compile wget (depends: OpenSSL, zlib)
# =============================================================================
build_wget() {
    info "Building wget $WGET_VER..."
    rm -rf /tmp/wget-src
    mkdir -p /tmp/wget-src
    tar -xzf "sources/wget-$WGET_VER.tar.gz" -C /tmp/wget-src --strip-components=1
    cd /tmp/wget-src

    ./configure --prefix=/usr \
        --with-ssl=openssl \
        --with-libssl-prefix=/usr \
        --disable-debug \
        --disable-iri

    make -j"$(nproc)" CC="${CC}" LDFLAGS="-lz -lssl -lcrypto"
    make install

    ok "wget installed."
    cd /
}

# =============================================================================
# 7. Compile xz (lzma utils)
# =============================================================================
build_xz() {
    info "Building xz $XZ_VER..."
    rm -rf /tmp/xz-src
    mkdir -p /tmp/xz-src
    tar -xzf "sources/xz-$XZ_VER.tar.gz" -C /tmp/xz-src --strip-components=1
    cd /tmp/xz-src

    ./configure --prefix=/usr --disable-doc --disable-werror

    make -j"$(nproc)" CC="${CC}"
    make install

    ok "xz installed."
    cd /
}

# =============================================================================
# 8. Install pkgmake (our package manager)
# =============================================================================
install_pkgmake() {
    info "Installing pkgmake package manager..."
    cp /path/to/pkgmk/pkgmake /usr/bin/pkgmake
    chmod +x /usr/bin/pkgmake
    ok "pkgmake installed."
}

# =============================================================================
# 9. Build OpenRC init system
# =============================================================================
build_openrc() {
    info "Building OpenRC $OPENRC_VER..."
    rm -rf /tmp/openrc-src
    mkdir -p /tmp/openrc-src
    tar -xzf "sources/openrc-$OPENRC_VER.tar.gz" -C /tmp/openrc-src --strip-components=1
    cd /tmp/openrc-src

    # OpenRC needs ncurses for openrc-update, but we can skip it
    mkdir -p build
    cd build

    meson setup .. \
        --prefix=/usr \
        --localedir=/usr/share/locale \
        -Dsplit-usr=true \
        -Dbrand=UTM \
        -Dos=UTMLinux

    ninja
    ninja install

    ok "OpenRC installed."
    cd /
}

# =============================================================================
# 10. Create /etc/passwd, /etc/group, /etc/fstab, etc.
# =============================================================================
create_configs() {
    need_root
    info "Creating system configuration files..."

    # /etc/passwd
    cat > /etc/passwd <<'EOF'
root:x:0:0:root:/root:/bin/bash
daemon:x:1:1:daemon:/usr/sbin:/bin/false
bin:x:2:2:bin:/bin:/bin/false
sys:x:3:3:sys:/dev:/bin/false
adm:x:4:4:adm:/var/adm:/bin/false
nobody:x:99:99:nobody:/:/bin/false
EOF

    # /etc/group
    cat > /etc/group <<'EOF'
root:x:0:
daemon:x:1:
bin:x:2:
sys:x:3:
adm:x:4:
nobody:x:99:
tty:x:5:
uucp:x:10:
audio:x:18:
video:x:27:
cdrom:x:30:
dialout:x:83:
floppy:x:19:
EOF

    # /etc/fstab
    cat > /etc/fstab <<'EOF'
# <file system>  <mount point>  <type>  <options>        <dump>  <pass>
tmpfs           /tmp           tmpfs   defaults,nosuid  0       0
proc            /proc          proc    defaults         0       0
devpts          /dev/pts       devpts  defaults         0       0
sysfs           /sys           sysfs   defaults         0       0
EOF

    # /etc/inittab
    cat > /etc/inittab <<'EOF'
# /etc/inittab — UTM Linux
::sysinit:/sbin/openrc sysinit
::sysinit:/sbin/swapon -a
::boot:/sbin/openrc boot
::default:/sbin/openrc default
# Start getty on serial console
ttyAMA0::respawn:/sbin/getty -L ttyAMA0 115200 vt100
# Allow Ctrl-Alt-Del
::ctrlaltdel:/sbin/reboot
# Shutdown
::shutdown:/sbin/openrc shutdown
::shutdown:/sbin/swapoff -a
::shutdown:/sbin/sync && /sbin/sync
EOF

    # /etc/profile (shell environment)
    cat > /etc/profile <<'EOF'
# /etc/profile — UTM Linux
export PATH="/usr/local/bin:/usr/bin:/bin:/usr/local/sbin:/usr/sbin:/sbin"
export TZ=:/etc/localtime
export EDITOR=vi
export PAGER=less
ulimit -c unlimited
stty rows 50 cols 200
EOF

    cat > /etc/profile.d/utm.sh <<'EOF'
export PS1='\[\033[1;32m\]\u@\h\[\033[0m\]:\[\033[1;34m\]\w\[\033[0m\]\$ '
alias ll='ls -la --color=auto'
alias la='ls -A --color=auto'
alias l='ls -CF --color=auto'
EOF

    # /etc/hostname
    echo "utmlinux" > /etc/hostname

    # /etc/hosts
    cat > /etc/hosts <<'EOF'
127.0.0.1   localhost utmlinux
::1         localhost ip6-localhost ip6-loopback
EOF

    # /etc/shadow
    cat > /etc/shadow <<'EOF'
root:*:0:0:99999:7:::
daemon:*:0:0:99999:7:::
bin:*:0:0:99999:7:::
sys:*:0:0:99999:7:::
adm:*:0:0:99999:7:::
nobody:*:0:0:99999:7:::
EOF

    # Timezone
    ln -sf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime 2>/dev/null || \
    ln -sf /usr/share/zoneinfo/UTC /etc/localtime

    ok "System configs created."
}

# =============================================================================
# 11. OpenRC service scripts
# =============================================================================
create_openrc_services() {
    need_root
    info "Creating OpenRC service scripts..."

    # Device manager
    cat > /etc/init.d/devfs <<'EOF'
#!/sbin/openrc-run
name="devfs"
description="Virtual File System Manager"
command="/sbin/devfsd"
command_args="/dev"
EOF
    chmod +x /etc/init.d/devfs

    # sysfs
    cat > /etc/init.d/sysfs <<'EOF'
#!/sbin/openrc-run
name="sysfs"
description="Sysfs File System Manager"
command="/sbin/sysfsd"
command_args=""
EOF
    chmod +x /etc/init.d/sysfs

    # Module loading
    cat > /etc/init.d/modules <<'EOF'
#!/sbin/openrc-run
name="modules"
description="Load Kernel Modules"
command="/sbin/modprobe"
command_args="-a"
EOF
    chmod +x /etc/init.d/modules

    # Hostname service
    cat > /etc/init.d/hostname <<'EOF'
#!/sbin/openrc-run
name="hostname"
description="Set Hostname"
command="/bin/hostname"
command_args="-F /etc/hostname"
EOF
    chmod +x /etc/init.d/hostname

    # Network
    cat > /etc/init.d/net.lo <<'EOF'
#!/sbin/openrc-run
name="net.lo"
description="Loopback Network Interface"
command="/sbin/ip"
command_background=true
command_args="link set lo up"
pidfile="/run/openrc/net.lo.pid"
EOF
    chmod +x /etc/init.d/net.lo

    # Create runlevel symlinks
    rc-update add devfs sysinit
    rc-update add sysfs sysinit
    rc-update add modules boot
    rc-update add hostname boot
    rc-update add modules default
    rc-update add net.lo default

    ok "OpenRC services configured."
}

# =============================================================================
# 12. Linux kernel build
# =============================================================================
build_kernel() {
    info "Building Linux $LINUX_VER kernel for UTM SE..."
    rm -rf /tmp/linux-src
    mkdir -p /tmp/linux-src
    tar -xzf "sources/linux-$LINUX_VER.tar.xz" -C /tmp/linux-src --strip-components=1

    cd /tmp/linux-src

    # Copy UTM-optimized config
    cp /path/to/configs/kernel-aarch64-utm .config

    # Update to current kernel version
    yes "" | make ARCH=arm64 CROSS_COMPILE="${CROSS_PREFIX}" oldconfig 2>/dev/null || true

    # Build kernel and modules
    make ARCH=arm64 \
        CROSS_COMPILE="${CROSS_PREFIX}" \
        Image \
        -j"$(nproc)"

    # Install kernel
    mkdir -p /boot
    cp arch/arm64/boot/Image /boot/vmlinuz
    cp System.map /boot/System.map

    # Build initramfs
    build_initramfs

    ok "Kernel installed."
    cd /
}

# =============================================================================
# 13. Initramfs
# =============================================================================
build_initramfs() {
    info "Building initramfs..."

    local initramfs_dir="/tmp/initramfs-src"
    rm -rf "$initramfs_dir"
    mkdir -p "$initramfs_dir"/{bin,sbin,etc,proc,sys,dev,lib,lib64,mnt/root,usr/bin,usr/sbin}

    # Copy busybox
    cp /bin/busybox "$initramfs_dir/bin/"

    # Copy shared libs for busybox
    ldd /bin/busybox 2>/dev/null | grep -v 'not a dynamic' | awk '{print $3}' | while read lib; do
        [[ -f "$lib" ]] && cp -a "$lib" "$initramfs_dir/lib/" 2>/dev/null
        [[ -f "/lib64/$(basename $lib)" ]] && cp -a "/lib64/$(basename $lib)" "$initramfs_dir/lib64/" 2>/dev/null
    done

    # Copy essential libs
    for lib in libc.so.6 libm.so.6 libdl.so.2 libpthread.so.0 libresolv.so.2; do
        [[ -f "/lib/$lib" ]]  && cp -a "/lib/$lib"  "$initramfs_dir/lib/"  2>/dev/null || true
        [[ -f "/lib64/$lib" ]] && cp -a "/lib64/$lib" "$initramfs_dir/lib64/" 2>/dev/null || true
        [[ -f "/usr/lib/$lib" ]] && cp -a "/usr/lib/$lib" "$initramfs_dir/lib/" 2>/dev/null || true
    done

    # Copy /etc files needed at boot
    cp /etc/passwd "$initramfs_dir/etc/"
    cp /etc/group  "$initramfs_dir/etc/"

    # /init script
    cat > "$initramfs_dir/init" <<'INITEOF'
#!/bin/busybox sh
# UTM Linux initramfs /init
# Mounts essential filesystems and switches to real root

mount -t proc none /proc
mount -t sysfs none /sys
mount -t devtmpfs none /dev 2>/dev/null || mdev -s

echo ""
echo "UTM Linux — booting..."
echo "================================"

# Wait for device nodes
sleep 1

# Root is already mounted by kernel? Check.
ROOTDEV=$(cat /proc/cmdline | sed -n 's/.*root=\([^ ]*\).*/\1/p')
ROOTFS=$(cat /proc/cmdline | sed -n 's/.*rootfstype=\([^ ]*\).*/\1/p')

echo "Root device: $ROOTDEV"
echo "Root fs type: $ROOTFS"

# Switch to real root
exec switch_root /mnt/root /sbin/init
INITEOF

    chmod +x "$initramfs_dir/init"

    # Create cpio archive
    cd "$initramfs_dir"
    find . -depth | cpio -R root:root -o -H newc | gzip -9 > /boot/initramfs.img
    cd /

    ok "initramfs created."
}

# =============================================================================
# MAIN
# =============================================================================
main() {
    echo "=========================================="
    echo "  UTM Linux — System Build"
    echo "=========================================="

    if [[ $# -eq 0 ]]; then
        # Run all steps
        create_skeleton
        build_busybox
        build_bash
        build_zlib
        build_openssl
        build_wget
        build_xz
        install_pkgmake
        build_openrc
        create_configs
        create_openrc_services
        build_kernel
        ok "System build complete!"
    else
        # Run specific step
        "$@"
    fi
}

main "$@"
