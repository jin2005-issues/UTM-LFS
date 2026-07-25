# =============================================================================
# UTM Linux — Makefile
# =============================================================================

.PHONY: all toolchain system image clean help

# Defaults
SOURCES_DIR := sources
BUILD_DIR   := build
PREFIX      := /opt/utm-linux/cross
IMG_SIZE    ?= 2G
IMG_NAME    ?= utm-linux.img

# Colours
RED   := \033[0;31m
GREEN := \033[0;32m
YELLOW:= \033[1;33m
NC    := \033[0m

# ——— Help ———
help:
	@echo "UTM Linux — Build System"
	@echo ""
	@echo "Usage: make <target>"
	@echo ""
	@echo "Targets:"
	@echo "  all          Full build: toolchain + system + image (default)"
	@echo "  toolchain    Build cross-compile toolchain (aarch64)"
	@echo "  system       Build root filesystem (requires qemu-user-static)"
	@echo "  image        Generate disk image from rootfs"
	@echo "  package      Build all packages in packages/"
	@echo "  verify       Verify toolchain (test cross-compiler)"
	@echo "  clean        Remove build artifacts"
	@echo "  help         Show this help"
	@echo ""
	@echo "Variables:"
	@echo "  PREFIX=$(PREFIX)"
	@echo "  SOURCES_DIR=$(SOURCES_DIR)"
	@echo "  IMG_SIZE=$(IMG_SIZE)"
	@echo ""

# ——— Check prerequisites ———
check-deps:
	@echo "Checking build dependencies..."
	@for cmd in gcc make wget tar xz patch sed awk; do \
		which $$cmd > /dev/null 2>&1 || (echo "$(RED)Missing: $$cmd$(NC)" && exit 1); \
	done
	@echo "$(GREEN)All basic dependencies found.$(NC)"
	@echo ""
	@echo "For cross-compilation (toolchain), install:"
	@echo "  apt install binutils-aarch64-linux-gnu gcc-aarch64-linux-gnu"
	@echo ""
	@echo "For rootfs build (QEMU chroot), install:"
	@echo "  apt install qemu-user-static debootstrap"
	@echo ""
	@echo "For disk image, install:"
	@echo "  apt install dosfstools e2fsprogs grub-efi-arm64"

# ——— Toolchain ———
toolchain: check-deps
	@echo "Building cross-compile toolchain..."
	@mkdir -p "$(BUILD_DIR)/cross"
	@sudo bash scripts/01-cross-toolchain.sh "$(SOURCES_DIR)" "$(BUILD_DIR)/cross" "$(PREFIX)"

# ——— System ———
system: check-deps toolchain
	@echo "Building root filesystem..."
	@sudo bash scripts/02-system-build.sh

# ——— Image ———
image: check-deps
	@echo "Generating disk image..."
	@sudo IMG_SIZE=$(IMG_SIZE) IMG_NAME=$(IMG_NAME) bash scripts/03-mkimage.sh

# ——— All ———
all: check-deps toolchain system image
	@echo ""
	@echo "=========================================="
	@echo "  UTM Linux — Build Complete!"
	@echo "=========================================="
	@echo "  Image: output/$(IMG_NAME).gz"

# ——— Packages ———
package:
	@echo "Building packages..."
	@mkdir -p output/packages
	@for pkg in packages/*/; do \
		pkgname=$$(basename "$$pkg"); \
		echo "Building $$pkgname..."; \
		pkgmake build "$$pkg" || true; \
	done
	@mv *.utm.tar.gz output/packages/ 2>/dev/null || true
	@echo "Packages built in output/packages/"

# ——— Verify toolchain ———
verify: toolchain
	@export PATH="$(PREFIX)/bin:$$PATH"; \
	echo 'int main(){return 0;}' | aarch64-unknown-linux-gnu-gcc -x c - -o /tmp/test-aarch64; \
	file /tmp/test-aarch64 | grep -q aarch64 && \
		echo "$(GREEN)✓ Cross-compiler verified (ARM64 binary)$(NC)" || \
		echo "$(RED)✗ Cross-compiler verification failed$(NC)"; \
	rm -f /tmp/test-aarch64

# ——— Clean ———
clean:
	@echo "Cleaning build artifacts..."
	@rm -rf build/ output/ toolchain/ logs/
	@echo "$(GREEN)Clean complete.$(NC)"

# ——— Test QEMU availability ———
check-qemu:
	@if command -v qemu-aarch64-static >/dev/null 2>&1; then \
		echo "$(GREEN)✓ qemu-aarch64-static available$(NC)"; \
	else \
		echo "$(YELLOW)⚠ qemu-aarch64-static not found$(NC)"; \
		echo "  Install: sudo apt install qemu-user-static"; \
	fi

# ——— Interactive shell in chroot (for debugging) ———
chroot:
	@echo "Starting chroot environment (requires qemu-user-static)..."
	@sudo bash -c 'cp scripts/02-system-build.sh /tmp/ && mount --bind /proc /mnt/utm-root/proc && mount --bind /sys /mnt/utm-root/sys && mount --bind /dev /mnt/utm-root/dev && chroot /mnt/utm-root /bin/bash'
