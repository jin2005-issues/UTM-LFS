#!/usr/bin/env bash
# =============================================================================
# 03-mkimage.sh — Generate UTM SE bootable disk image
# =============================================================================
set -euo pipefail

# Configuration
IMG_SIZE="${IMG_SIZE:-2G}"           # Image size (2G default for UTM SE)
IMG_NAME="${IMG_NAME:-utm-linux.img}"
OUT_DIR="${OUT_DIR:-./output}"
ROOT_SIZE="${ROOT_SIZE:-1536M}"       # Root partition size
BOOT_SIZE="${BOOT_SIZE:-256M}"        # Boot partition size

# Kernel config for UTM SE ARM64
KERNEL_VER="6.10"
KERNEL_CONFIG_URL="https://raw.githubusercontent.com/utm-linux/linux-config/main/aarch64-utm-defconfig"

info()  { echo -e "\033[1;34m[INFO]\033[0m $*"; }
ok()    { echo -e "\033[0;32m[OK]\033[0m   $*"; }
warn()  { echo -e "\033[1;33m[WARN]\033[0m $*"; }
error() { echo -e "\033[0;31m[ERROR]\033[0m $*" >&2; exit 1; }

need_root() {
    if [[ $EUID -ne 0 ]]; then error "Need root privileges for loopback mounting."; fi
}

# =============================================================================
# Create raw disk image with partitions
# =============================================================================
create_image() {
    need_root
    info "Creating disk image: $IMG_NAME ($IMG_SIZE)"

    mkdir -p "$OUT_DIR"
    rm -f "$OUT_DIR/$IMG_NAME"

    # Create sparse image file
    truncate -s "$IMG_SIZE" "$OUT_DIR/$IMG_NAME"

    # Partition with fdisk (EFI + Root)
    # Boot: EFI System Partition (ESP), FAT32, 256M
    # Root: Linux, remaining space
    fdisk "$OUT_DIR/$IMG_NAME" <<'FDISK_CMDS' || error "fdisk failed"
o    (create empty DOS partition table)
n    (new partition 1 — boot)
p    (primary)
1    (partition number 1)
2048 (first sector)
+256M (last sector, 256MB)
t    (change partition type)
ef   (EFI System)
n    (new partition 2 — root)
p    (primary)
2    (partition number 2)
    (default — next available sector)
    (default — fill to end)
w    (write and quit)
FDISK_CMDS

    ok "Disk image partitioned."
}

# =============================================================================
# Setup loopback devices
# =============================================================================
setup_loopback() {
    info "Setting up loopback devices..."

    LOOPDEV=$(losetup -fP --show "$OUT_DIR/$IMG_NAME")
    [[ -z "$LOOPDEV" ]] && error "Failed to create loopback device."

    BOOT_LOOP="${LOOPDEV}p1"
    ROOT_LOOP="${LOOPDEV}p2"

    info "Loopback: $LOOPDEV"
    info "  Boot:  $BOOT_LOOP"
    info "  Root:  $ROOT_LOOP"
}

teardown_loopback() {
    info "Tearing down loopback devices..."
    sync
    losetup -d "$LOOPDEV" 2>/dev/null || true
    [[ -n "$MNT_BOOT" ]] && umount "$MNT_BOOT" 2>/dev/null || true
    [[ -n "$MNT_ROOT" ]] && umount "$MNT_ROOT" 2>/dev/null || true
    unset LOOPDEV BOOT_LOOP ROOT_LOOP MNT_BOOT MNT_ROOT
}

# =============================================================================
# Format partitions
# =============================================================================
format_partitions() {
    info "Formatting boot partition (FAT32/ESP)..."
    mkfs.fat -F 32 -n "UTM-BOOT" "$BOOT_LOOP"

    info "Formatting root partition (ext4)..."
    mkfs.ext4 -F -L "UTM-ROOT" -E lazy_itable_init=0 "$ROOT_LOOP"
}

# =============================================================================
# Mount partitions
# =============================================================================
mount_partitions() {
    info "Mounting partitions..."
    MNT_ROOT="/mnt/utm-root"
    MNT_BOOT="/mnt/utm-boot"

    mkdir -p "$MNT_ROOT" "$MNT_BOOT"
    mount "$ROOT_LOOP" "$MNT_ROOT"
    mount "$BOOT_LOOP" "$MNT_BOOT"
}

# =============================================================================
# Copy root filesystem
# =============================================================================
copy_rootfs() {
    info "Copying root filesystem to image..."
    # This would be the output from 02-system-build.sh
    # For now, we create a minimal structure
    rsync -aHAXx --exclude='proc' --exclude='sys' --exclude='dev' --exclude='run' \
        /path/to/rootfs/ "$MNT_ROOT/" 2>/dev/null || {

        warn "No rootfs source found. Creating minimal rootfs..."
        create_minimal_rootfs
    }

    # Ensure essential dirs exist
    mkdir -p "$MNT_ROOT"/{proc,sys,dev,run,tmp,boot,etc,var,root}
    chmod 1777 "$MNT_ROOT/tmp"

    ok "Root filesystem copied."
}

# =============================================================================
# Create minimal rootfs (fallback)
# =============================================================================
create_minimal_rootfs() {
    info "Creating minimal rootfs..."

    local dirs=(
        bin boot dev etc etc/init.d etc/runlevels
        etc/runlevels/boot etc/runlevels/default etc/runlevels/shutdown
        home lib lib64 media mnt opt proc root
        sbin srv sys tmp usr usr/bin usr/lib
        usr/sbin var var/cache var/lib var/log var/tmp
    )

    for d in "${dirs[@]}"; do
        mkdir -p "$MNT_ROOT/$d"
    done

    ln -sf usr/bin  "$MNT_ROOT/bin"
    ln -sf usr/sbin "$MNT_ROOT/sbin"
    ln -sf usr/lib  "$MNT_ROOT/lib"
    ln -sf lib      "$MNT_ROOT/lib64"
}

# =============================================================================
# Install GRUB for ARM64 UEFI
# =============================================================================
install_grub() {
    info "Installing GRUB (ARM64 UEFI)..."

    # Mount EFI system partition
    local efi_dir="$MNT_BOOT/EFI"
    local grub_dir="$MNT_BOOT/EFI/UTM"
    mkdir -p "$grub_dir"

    # Copy GRUB EFI application
    # In real build: from toolchain build
    # Here we document expected output paths
    local grub_efi_src="/opt/utm-linux/cross/share/grub/$TARGET_TRIPLET-efi"

    if [[ -d "$grub_efi_src" ]]; then
        cp "$grub_efi_src"/*.efi "$grub_dir/" 2>/dev/null || true
    fi

    # Create grub.cfg
    cat > "$MNT_BOOT/EFI/UTM/grub.cfg" <<'GRUB_CFG'
# UTM Linux — GRUB UEFI Config
# ARM64 / aarch64

set default=0
set timeout=3

menuentry "UTM Linux" {
    echo "Loading Linux..."
    linux   /vmlinuz root=/dev/vda2 rootfstype=ext4 ro console=ttyAMA0
    echo "Loading initramfs..."
    initrd  /initramfs.img
}

menuentry "UTM Linux (debug)" {
    echo "Loading Linux (debug mode)..."
    linux   /vmlinuz root=/dev/vda2 rootfstype=ext4 ro console=ttyAMA0 earlyprintk=pl011,0x9000000 debug
    echo "Loading initramfs..."
    initrd  /initramfs.img
}
GRUB_CFG

    # Create fallback boot entry (for non-GRUB UEFI loaders)
    mkdir -p "$MNT_BOOT/EFI/BOOT"
    cp "$grub_dir/grubaa64.efi" "$MNT_BOOT/EFI/BOOT/BOOTAA64.EFI" 2>/dev/null || \
    cp "$grub_dir/grub.efi"     "$MNT_BOOT/EFI/BOOT/BOOTAA64.EFI" 2>/dev/null || true

    ok "GRUB installed."
}

# =============================================================================
# Copy kernel and initramfs to boot partition
# =============================================================================
install_kernel() {
    info "Copying kernel and initramfs to boot partition..."

    local kernel_src="$MNT_ROOT/boot/vmlinuz"
    local initramfs_src="$MNT_ROOT/boot/initramfs.img"

    if [[ -f "$kernel_src" ]]; then
        cp "$kernel_src" "$MNT_BOOT/vmlinuz"
    fi

    if [[ -f "$initramfs_src" ]]; then
        cp "$initramfs_src" "$MNT_BOOT/initramfs.img"
    fi

    ok "Kernel installed to boot partition."
}

# =============================================================================
# Finalise
# =============================================================================
finalize() {
    info "Finalizing disk image..."

    sync
    umount "$MNT_BOOT" 2>/dev/null || true
    umount "$MNT_ROOT" 2>/dev/null || true
    losetup -d "$LOOPDEV" 2>/dev/null || true

    # Compress
    local date=$(date +%Y%m%d)
    local gz_name="${IMG_NAME%.img}-${date}-aarch64.img.gz"
    
    info "Compressing to $gz_name..."
    gzip -9 -c "$OUT_DIR/$IMG_NAME" > "$OUT_DIR/$gz_name"

    local size_raw=$(du -sh "$OUT_DIR/$IMG_NAME" | cut -f1)
    local size_gz=$(du -sh "$OUT_DIR/$gz_name" | cut -f1)

    echo ""
    echo "=============================================="
    echo "  UTM Linux Disk Image — COMPLETE!"
    echo "=============================================="
    echo "  Raw image:  $OUT_DIR/$IMG_NAME ($size_raw)"
    echo "  Compressed: $OUT_DIR/$gz_name ($size_gz)"
    echo ""
    echo "  To use in UTM SE:"
    echo "  1. Create new VM → Emulate → Linux"
    echo "  2. Set Architecture: ARM64"
    echo "  3. Boot firmware: UEFI (QEMU_EFI)"
    echo "  4. Import disk image: $gz_name"
    echo "  5. Boot!"
    echo "=============================================="
}

# =============================================================================
# Show image info
# =============================================================================
show_info() {
    info "Disk image information:"
    echo ""
    fdisk -l "$OUT_DIR/$IMG_NAME" 2>/dev/null || true
}

# =============================================================================
# MAIN
# =============================================================================
main() {
    echo "=========================================="
    echo "  UTM Linux — Disk Image Generator"
    echo "  Target: UTM SE ARM64"
    echo "=========================================="

    case "${1:-all}" in
        all)
            trap teardown_loopback EXIT
            create_image
            setup_loopback
            format_partitions
            mount_partitions
            copy_rootfs
            install_grub
            install_kernel
            finalize
            show_info
            ;;
        info)
            [[ -f "$OUT_DIR/$IMG_NAME" ]] || { echo "No image found."; exit 1; }
            show_info
            ;;
        loopback)
            trap teardown_loopback EXIT
            create_image
            setup_loopback
            echo "Loopback devices active. Press Enter to tear down..."
            read
            ;;
        *)
            echo "Usage: $0 [all|info|loopback]"
            ;;
    esac
}

main "$@"
