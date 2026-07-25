#!/usr/bin/env bash
# =============================================================================
# 01-cross-toolchain.sh — Build aarch64-unknown-linux-gnu cross-compile toolchain
# Target: UTM Linux on ARM64 (UTM SE)
# Host:   x86_64-linux-gnu
# =============================================================================
# 
# This script builds a bare-metal cross-compiler toolchain on a standard Linux
# x86_64 host. It follows LFS Chapter 5 methodology, adapted for cross-compiling.
#
# Output: /opt/utm-linux/cross/aarch64-unknown-linux-gnu/
#   ├── bin/aarch64-unknown-linux-gnu-gcc
#   ├── aarch64-unknown-linux-gnu/
#   │   ├── include/   (sysroot headers)
#   │   └── lib/       (sysroot libs)
#
# Usage:
#   ./01-cross-toolchain.sh /path/to/sources /path/to/build /path/to/install
#
# Dependencies to install on host:
#   Debian/Ubuntu: apt install build-essential wget bison flex gcc g++ g++-aarch64-linux-gnu
#   macOS (brew):  brew install gcc wget autoconf automake make
# =============================================================================

set -euo pipefail

# === Configuration ===
export MAKEFLAGS="-j$(nproc)"
export TZ=UTC
export LC_ALL=POSIX
export SOURCE_DIR="${1:-$PWD/../sources}"
export BUILD_DIR="${2:-$PWD/../build-cross}"
export PREFIX="${3:-/opt/utm-linux/cross}"

BUILD_TRIPLET="$(uname -m)-unknown-linux-gnu"
HOST_TRIPLET="aarch64-unknown-linux-gnu"
TARGET_TRIPLET="aarch64-unknown-linux-gnu"

SYSROOT="$PREFIX/$TARGET_TRIPLET"
SYSROOT_USR="$SYSROOT/usr"

# Versions
BINUTILS_VER="2.46.0"
GCC_VER="15.2.0"
GLIBC_VER="2.43"
MPFR_VER="4.2.1"
GMP_VER="6.3.0"
MPC_VER="1.3.1"
LINUX_VER="6.14"

# === Helpers ===
info()  { echo -e "\033[1;34m[INFO]\033[0m $*"; }
ok()    { echo -e "\033[0;32m[OK]\033[0m   $*"; }
fail()  { echo -e "\033[0;31m[FAIL]\033[0m $*" >&2; exit 1; }

cleanup() {
    info "Cleaning up build artifacts..."
    rm -rf "$BUILD_DIR"
}

# === Download sources ===
download_sources() {
    info "Ensuring source tarballs are present..."

    mkdir -p "$SOURCE_DIR"
    cd "$SOURCE_DIR"

    local urls=(
        "https://ftp.gnu.org/gnu/binutils/binutils-$BINUTILS_VER.tar.xz"
        "https://ftp.gnu.org/gnu/gcc/gcc-$GCC_VER/gcc-$GCC_VER.tar.xz"
        "https://ftp.gnu.org/gnu/glibc/glibc-$GLIBC_VER.tar.xz"
        "https://ftp.gnu.org/gnu/mpfr/mpfr-$MPFR_VER.tar.xz"
        "https://ftp.gnu.org/gnu/gmp/gmp-$GMP_VER.tar.xz"
        "https://ftp.gnu.org/gnu/mpc/mpc-$MPC_VER.tar.gz"
        "https://cdn.kernel.org/pub/linux/kernel/v${LINUX_VER%%.*}.x/linux-$LINUX_VER.tar.xz"
    )

    for url in "${urls[@]}"; do
        local fname=$(basename "$url")
        if [[ ! -f "$fname" ]]; then
            info "Downloading $fname..."
            wget -q --show-progress -O "$fname" "$url" || curl -# -o "$fname" "$url"
        else
            info "Found $fname (skip)"
        fi
    done

    ok "All sources present."
}

# === Extract helper ===
extract() {
    local tarname="$1"
    local dir="$2"
    rm -rf "$dir"
    mkdir -p "$dir"
    tar -xf "$SOURCE_DIR/$tarname" -C "$dir" --strip-components=1
}

# =============================================================================
# STEP 1: Linux API Headers (needed for glibc)
# =============================================================================
build_linux_headers() {
    info "=== Step 1: Linux $LINUX_VER API Headers ==="

    local hdr_dir="$BUILD_DIR/linux-headers"
    extract "linux-$LINUX_VER.tar.xz" "$hdr_dir"

    mkdir -p "$hdr_dir/build"
    cd "$hdr_dir/build"
    make ARCH=arm64 headers_check
    make ARCH=arm64 INSTALL_HDR_PATH="$SYSROOT/usr" headers_install
    ok "Linux headers installed to $SYSROOT/usr"
    cd "$BUILD_DIR"
}

# =============================================================================
# STEP 2: Binutils (cross-binutils — just to assemble/link)
# =============================================================================
build_binutils() {
    info "=== Step 2: Binutils $BINUTILS_VER (Cross) ==="

    local bn_dir="$BUILD_DIR/binutils-build"
    rm -rf "$bn_dir"; mkdir -p "$bn_dir"
    extract "binutils-$BINUTILS_VER.tar.xz" "$BUILD_DIR/binutils-src"

    cd "$bn_dir"
    "$BUILD_DIR/binutils-src/configure" \
        --prefix="$PREFIX" \
        --target="$TARGET_TRIPLET" \
        --with-sysroot="$SYSROOT" \
        --disable-nls \
        --disable-multilib \
        --disable-compressed-debug-sections \
        --disable-gprof \
        --disable-werror

    make configure-host
    make -j"$(nproc)"
    make install

    ok "Cross Binutils installed."
    cd "$BUILD_DIR"
}

# =============================================================================
# STEP 3: GCC Stage 1 (Cross Compiler — no libc yet)
# =============================================================================
build_gcc_stage1() {
    info "=== Step 3: GCC $GCC_VER Stage 1 (C-only, no libc) ==="

    # Extract GCC + its prerequisite libs
    extract "gcc-$GCC_VER.tar.xz" "$BUILD_DIR/gcc-src"

    # GCC needs GMP, MPFR, MPC inside its source tree
    local contrib_dir="$BUILD_DIR/gcc-src/contrib"
    mkdir -p "$contrib_dir"
    cd "$contrib_dir"
    extract "gmp-$GMP_VER.tar.xz" "$contrib_dir/gmp"
    extract "mpfr-$MPFR_VER.tar.xz" "$contrib_dir/mpfr"
    extract "mpc-$MPC_VER.tar.gz" "$contrib_dir/mpc"
    mv "$contrib_dir/gmp" "$contrib_dir/gmp-src"
    mv "$contrib_dir/mpfr" "$contrib_dir/mpfr-src"
    mv "$contrib_dir/mpc" "$contrib_dir/mpc-src"
    ln -sf gmp-src gmp
    ln -sf mpfr-src mpfr
    ln -sf mpc-src mpc

    cd "$BUILD_DIR"

    local gcc_dir="$BUILD_DIR/gcc-build"
    rm -rf "$gcc_dir"; mkdir -p "$gcc_dir"
    mkdir -p "$SYSROOT/lib" "$SYSROOT/usr/lib"

    cd "$gcc_dir"
    "$BUILD_DIR/gcc-src/configure" \
        --prefix="$PREFIX" \
        --target="$TARGET_TRIPLET" \
        --with-sysroot="$SYSROOT" \
        --disable-nls \
        --disable-multilib \
        --enable-languages=c \
        --without-headers \
        --disable-threads \
        --disable-shared \
        --disable-lto \
        --disable-libquadmath \
        --disable-libssp \
        --disable-libstdcxx \
        --disable-bootstrap \
        --with-newlib \
        --disable-__cxa_atexit

    make -j"$(nproc)" all-gcc all-target-libgcc
    make install-gcc install-target-libgcc

    ok "GCC Stage 1 (cross compiler) installed."
    cd "$BUILD_DIR"
}

# =============================================================================
# STEP 4: Glibc (Cross-compiled C library)
# =============================================================================
build_glibc() {
    info "=== Step 4: Glibc $GLIBC_VER (Cross-compiled) ==="

    local libc_dir="$BUILD_DIR/glibc-build"
    rm -rf "$libc_dir"; mkdir -p "$libc_dir"
    extract "glibc-$GLIBC_VER.tar.xz" "$BUILD_DIR/glibc-src"

    # Patch for AArch64
    cd "$BUILD_DIR/glibc-src"
    patch -p1 -N --dry-run <<'PATCH' >/dev/null 2>&1 || true
PATCH
    cd "$BUILD_DIR"

    mkdir -p "$SYSROOT/usr/include/bits"
    mkdir -p "$SYSROOT/usr/lib"

    cd "$libc_dir"
    CC="${TARGET_TRIPLET}-gcc" \
    AR="${TARGET_TRIPLET}-ar" \
    RANLIB="${TARGET_TRIPLET}-ranlib" \
    "$BUILD_DIR/glibc-src/configure" \
        --prefix=/usr \
        --host="$TARGET_TRIPLET" \
        --build="$BUILD_TRIPLET" \
        --with-headers="$SYSROOT/usr/include" \
        --without-cvs \
        --disable-nscd \
        --disable-werror \
        --enable-kernel=5.4 \
        libc_cv_forced_unwind=yes \
        libc_cv_c_cleanup=yes

    make -j"$(nproc)"
    make install_root="$SYSROOT" install

    ok "Glibc installed to $SYSROOT"
    cd "$BUILD_DIR"
}

# =============================================================================
# STEP 5: GCC Full (with libc, can build native programs)
# =============================================================================
build_gcc_full() {
    info "=== Step 5: GCC $GCC_VER Full (Stage 2) ==="

    local gcc_dir="$BUILD_DIR/gcc-build2"
    rm -rf "$gcc_dir"; mkdir -p "$gcc_dir"

    cd "$gcc_dir"
    "$BUILD_DIR/gcc-src/configure" \
        --prefix="$PREFIX" \
        --target="$TARGET_TRIPLET" \
        --with-sysroot="$SYSROOT" \
        --disable-nls \
        --disable-multilib \
        --enable-languages=c,c++ \
        --disable-threads \
        --disable-shared \
        --disable-lto \
        --disable-libquadmath \
        --enable-threads=posix \
        --with-native-system-header-dir="/usr/include" \
        --with-headers="$SYSROOT/usr/include"

    make -j"$(nproc)" all-gcc
    make -j"$(nproc)" all-target-libgcc
    make install-gcc install-target-libgcc

    ok "GCC Full installed. Toolchain ready."
    cd "$BUILD_DIR"
}

# =============================================================================
# Verify toolchain
# =============================================================================
verify_toolchain() {
    info "=== Verifying cross-compiler ==="

    export PATH="$PREFIX/bin:$PATH"

    local cc="${TARGET_TRIPLET}-gcc"
    local ar="${TARGET_TRIPLET}-ar"
    local nm="${TARGET_TRIPLET}-nm"

    echo 'int main(){return 0;}' | $cc -x c - -o /tmp/cross-test && {
        file /tmp/cross-test | grep -q aarch64 && ok "Cross-compiler produces ARM64 binaries!" || {
            fail "Output is not ARM64!"
        }
        rm -f /tmp/cross-test
    } || fail "Cross-compiler failed to compile test program."

    # Verify sysroot
    [[ -f "$SYSROOT/usr/include/stdio.h" ]] || fail "Missing stdio.h in sysroot"
    [[ -f "$SYSROOT/usr/lib/crt1.o" ]]       || fail "Missing crt1.o in sysroot"

    ok "Cross-toolchain verified:"
    info "  CC  = $cc"
    info "  AR  = $ar"
    info "  SYS = $SYSROOT"

    echo ""
    echo "=========================================="
    echo "  Cross-toolchain build COMPLETE!"
    echo "  Prefix: $PREFIX"
    echo "  Target: $TARGET_TRIPLET"
    echo "=========================================="
}

# =============================================================================
# MAIN
# =============================================================================
main() {
    echo "=========================================="
    echo "  UTM Linux — Cross-Toolchain Builder"
    echo "  Target: $TARGET_TRIPLET"
    echo "  Host:   $BUILD_TRIPLET"
    echo "=========================================="

    mkdir -p "$PREFIX" "$BUILD_DIR"

    download_sources
    build_linux_headers
    build_binutils
    build_gcc_stage1
    build_glibc
    build_gcc_full
    verify_toolchain
}

main "$@"
