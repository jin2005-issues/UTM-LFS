# UTM Linux — Specification

## 1. Project Overview

**Name:** UTM Linux
**Type:** Custom Linux Distribution
**Goal:** Build an ARM64 Linux OS from scratch via Linux From Scratch methodology, targeting UTM SE (iOS/macOS virtualizer).  
**Key Constraint:** Must boot natively on UTM SE ARM64 virtual hardware.

## 2. Target Platform

| Item | Value |
|------|-------|
| **Architecture** | aarch64 (ARM64) |
| **Hypervisor** | UTM SE (Apple Silicon Mac / iOS) |
| **CPU** | Cortex-A series (virtualized) |
| **RAM** | 2–8 GB (configurable) |
| **Storage** | VirtIO Block or raw QCOW2-img |
| **Firmware** | UEFI (QEMU_EFI) |
| **Console** | Serial (ttyAMA0) + virtio-gpu framebuffer |

## 3. System Architecture

### 3.1 Boot Chain
```
UEFI Firmware → GRUB (EFI) → /boot/vmlinuz → /initramfs
```

### 3.2 Init System
- **OpenRC** as primary init (Gentoo-style)
- SysVinit compatibility symlinks included
- No systemd

### 3.3 Package Management

**Format:** `.utm.tar` (tar + gzip, POSIX.1-2001 ustar)

**Package naming:** `pkgname-version-revision.utm.tar.gz`

**Database:** `/var/lib/utmpkg/` — one directory per package with:
```
pkgname/
  INSTALL      # post-install script
  REMOVE       # pre-removal script
  FILES        # list of installed files
  METADATA     # name|version|revision|description
```

**PKGMAKE tool:** `/usr/bin/pkgmake`
- Ports-style build from source
- Reads `Pkgfile` in each package source dir
- Supports: fetch, extract, patch, build, install, package, clean
- Cross-compile aware (BUILD_TRIPLET / HOST_TRIPLET / TARGET_TRIPLET)

**Repository:** `/var/lib/utmpkg/db/` — installed package registry

### 3.4 Filesystem Hierarchy

| Path | Contents |
|------|----------|
| `/` | Root |
| `/bin` | Essential user binaries (symlink → `/usr/bin`) |
| `/sbin` | Essential admin binaries (symlink → `/usr/sbin`) |
| `/usr` | OS programs, libraries, headers |
| `/etc` | Configuration files |
| `/var` | Variable data (logs, spools, pkg db) |
| `/tmp` | Temporary files |
| `/home` | User home directories |
| `/opt` | Add-on software packages |
| `/boot` | Kernel + initramfs + grub |
| `/root` | Root home |

## 4. Core Toolchain

| Component | Version | Notes |
|-----------|---------|-------|
| Linux API Headers | 6.14 | For kernel ABI |
| Binutils | 2.46 | bfd, ld, as |
| GCC | 15.2 | C/C++ compiler (no LTO) |
| Glibc | 2.43 | GNU C Library |
| musl (alt) | 1.2.5 | Optional, alternative libc |
| OpenRC | 0.54 | Init system |
| BusyBox | 1.36 | Core utilities (static build) |
| GRUB | 2.12 | UEFI bootloader |

## 5. Build Workflow

### Phase 1 — Cross-Compile Toolchain (on x86_64 host)
```
scripts/01-cross-gcc.sh   # Build aarch64-unknown-linux-gnu cross GCC
scripts/02-glibc.sh       # Cross-compile glibc
scripts/03-binutils.sh    # Cross-compile binutils
```

### Phase 2 — Root Filesystem (chroot or QEMU user-mode)
```
scripts/10-kernel-headers.sh
scripts/11-gcc-pass2.sh   # Native GCC using cross-compiled libs
scripts/12-libc-final.sh
```

### Phase 3 — Core System
```
scripts/20-coreutils.sh
scripts/21-bash.sh
scripts/22-openrc.sh
scripts/23-grub-efi.sh
scripts/24-kernel.sh
```

### Phase 4 — Package Manager
```
scripts/30-pkgmake.sh     # Install PKGMAKE tool
scripts/31-base-pkgs.sh   # tar, gzip, xz, wget, etc.
```

### Phase 5 — Disk Image
```
scripts/40-mkimage.sh     # Assemble .img, partition, mount, rsync
scripts/41-grub-install.sh
scripts/42-compress.sh    # Output: utm-linux-<date>.img.gz
```

## 6. Package Manager — PKGMAKE

### Pkgfile Format
```bash
# Pkgfile for example-pkg
name=example-pkg
version=1.2.3
revision=1
description="An example package"
depends="glibc bash"
makedepends="gcc make"
source="https://example.com/$name-$version.tar.gz"

build() {
    ./configure --prefix=/usr
    make
    make DESTDIR=$PKGDEST install
}
```

### Commands
```
pkgmake install <pkg.utm.tar.gz>   # Extract + run INSTALL script
pkgmake remove <pkgname>           # Run REMOVE script + delete files
pkgmake list                       # Show installed packages
pkgmake search <query>             # Search in package DB
pkgmake update                     # Refresh package database
pkgmake depends <pkgname>          # Show dependency tree
```

## 7. Base System Packages

| Package | Purpose |
|---------|---------|
| base-files | Root filesystem skeleton |
| glibc | C library |
| gcc | Compiler |
| bash | Shell |
| coreutils | GNU core utilities |
| tar | Archive tool |
| gzip / xz | Compression |
| wget | Downloader |
| openssl | TLS/SSL |
| zlib | Compression library |
| mpfr, gmp, mpc | GCC dependencies |
| linux-api-headers | Kernel headers |
| openrc | Init system |
| grub-efi | Bootloader |

## 8. Kernel Config (UTM SE specific)

Key options for UTM SE ARM64:
```
CONFIG_ARM64=y
CONFIG_VIRTIO=y            # VirtIO devices (block, net, console)
CONFIG_SERIAL_AMBA_PL011=y # ARM UART (ttyAMA0)
CONFIG_EFI=y
CONFIG_FB_EFI=y
CONFIG_VIRTIO_BLK=y
CONFIG_VIRTIO_NET=y
CONFIG_VIRTIO_CONSOLE=y
CONFIG_CMA=y               # Contiguous Memory Allocator
CONFIG_DEVTMPFS=y
CONFIG_TTY=y
CONFIG_VT=y
```

## 9. Output

- **Disk Image:** `utm-linux-<YYYYMMDD>-aarch64.img.gz`
- **Packages:** `./packages/*.utm.tar.gz`
- **Build Logs:** `./logs/`
- **Toolchain:** `./toolchain/`

## 10. License

Custom — all source scripts MIT, base system inherits upstream licenses.
