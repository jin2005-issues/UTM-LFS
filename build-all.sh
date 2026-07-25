#!/usr/bin/env bash
# =============================================================================
# build-all.sh — UTM Linux one-shot build orchestrator
# Run on a Linux x86_64 host with: sudo apt install build-essential wget qemu-user-static
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# Colours
R='\033[0;31m'; G='\033[0;32m'; Y='\033[1;33m'; B='\033[0;34m'; NC='\033[0m'

info()  { echo -e "${B}[INFO]${NC} $*"; }
ok()    { echo -e "${G}[ OK ]${NC} $*"; }
warn()  { echo -e "${Y}[WARN]${NC} $*"; }
fail()  { echo -e "${R}[FAIL]${NC} $*" >&2; exit 1; }

echo "╔══════════════════════════════════════════════╗"
echo "║       UTM Linux — Full Build Pipeline        ║"
echo "╚══════════════════════════════════════════════╝"

# — Step 1: Download all sources —
echo ""
info "Step 1: Downloading source tarballs..."
mkdir -p sources
bash scripts/01-cross-toolchain.sh sources "$PWD/build-cross" /opt/utm-linux/cross \
    || fail "Cross-toolchain build failed"

# — Step 2: Build root filesystem (QEMU chroot) —
info "Step 2: Building root filesystem..."
# Requires: qemu-aarch64-static, debootstrap or manual chroot
if ! command -v qemu-aarch64-static &>/dev/null; then
    warn "qemu-aarch64-static not found. Install with: apt install qemu-user-static"
    warn "Skipping Step 2. Run manually on an ARM64 machine or with QEMU."
else
    info "QEMU user-mode available. Building rootfs..."
    # Build rootfs in a chroot
    bash scripts/02-system-build.sh \
        || fail "System build failed"
fi

# — Step 3: Generate disk image —
info "Step 3: Generating disk image..."
bash scripts/03-mkimage.sh \
    || fail "Disk image generation failed"

# — Done —
echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║       Build Complete!                        ║"
echo "╚══════════════════════════════════════════════╝"
ok "Output: output/utm-linux-$(date +%Y%m%d)-aarch64.img.gz"
echo ""
ok "To use:"
echo "  1. gunzip output/utm-linux-*-aarch64.img.gz"
echo "  2. Open UTM SE → New → Emulate → Linux"
echo "  3. Architecture: ARM64, Boot: UEFI"
echo "  4. Import the .img as disk"
echo "  5. Boot!"
