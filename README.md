# UTM Linux

> 从零构建，面向 UTM SE 的 ARM64 Linux 发行版

```
    从 LFS 出发  ──►  交叉编译工具链  ──►  根文件系统  ──►  磁盘镜像
    (Linux From Scratch)     (aarch64-gcc)      (QEMU chroot)     (UEFI + GRUB)
```

## 系统规格

| 项目 | 值 |
|------|-----|
| 架构 | ARM64 (aarch64) |
| 目标平台 | UTM SE (macOS/iOS 虚拟化) |
| 固件 | UEFI (QEMU_EFI) |
| Init 系统 | OpenRC |
| 包管理器 | **pkgmake** — `.utm.tar.gz` 格式 |
| 工具链 | GCC 14.2 + Glibc 2.40 + Binutils 2.43 |
| 内核 | Linux 6.10 (VirtIO 优化) |

## 目录结构

```
utm-linux/
├── SPEC.md                          # 项目规格说明书
├── README.md                         # 本文件
├── build-all.sh                      # 一键构建脚本
├── scripts/
│   ├── 01-cross-toolchain.sh        # 交叉编译工具链 (x86_64 → ARM64)
│   ├── 02-system-build.sh           # 根文件系统构建 (QEMU chroot 或 ARM64 机器)
│   └── 03-mkimage.sh                # 磁盘镜像生成 (分区 + GRUB + UEFI)
├── configs/
│   └── kernel-aarch64-utm-defconfig # 内核配置 (UTM SE 优化)
├── pkgmk/
│   └── pkgmake                      # 包管理器主程序
└── sources/                          # 下载的源码 tarball（构建时自动填充）
    └── output/                       # 输出镜像目录
```

## 快速开始

### 在 x86_64 Linux 主机上构建

```bash
# 1. 安装构建依赖
sudo apt install build-essential wget bison flex gcc g++ \
  qemu-user-static binutils-aarch64-linux-gnu gcc-aarch64-linux-gnu \
  dosfstools e2fsprogs grub-efi-arm64 cpio gzip xz-utils rsync fdisk

# 2. 克隆 / 复制项目
git clone https://github.com/yourname/utm-linux.git
cd utm-linux

# 3. 一键构建（需要 root）
sudo bash build-all.sh
```

### 分步构建

```bash
# Step 1: 构建交叉编译工具链
sudo bash scripts/01-cross-toolchain.sh sources/ build/ /opt/utm-linux/cross

# Step 2: 构建根文件系统（需要 qemu-aarch64-static 或 ARM64 机器）
sudo bash scripts/02-system-build.sh

# Step 3: 生成磁盘镜像
sudo bash scripts/03-mkimage.sh
```

## 包管理器 — pkgmake

### 格式

```
pkgname-version-revision.utm.tar.gz
```

包内容：
```
pkgname/
  METADATA   # name|version|revision|description
  FILES      # 安装文件列表
  INSTALL    # 安装后脚本（可选）
  REMOVE     # 卸载前脚本（可选）
  data/      # 实际文件（安装时整个 data/ 树复制到 /）
```

### 命令

```bash
pkgmake install wget-1.24.0-1.utm.tar.gz   # 安装包
pkgmake remove wget                          # 卸载包
pkgmake list                                 # 列出已安装
pkgmake search python                        # 搜索
pkgmake info openssl                         # 包信息
pkgmake depends glibc                        # 依赖树
pkgmake verify                               # 验证完整性
pkgmake clean                                # 清理缓存
```

### 从源码构建包 (Pkgfile)

```bash
# 每个包目录下放 Pkgfile
mypkg/
  Pkgfile      # 构建配方
  INSTALL      # 安装脚本（可选）
  REMOVE       # 卸载脚本（可选）
  patches/     # 可选补丁
```

**Pkgfile 示例：**
```bash
name=wget
version=1.24.0
revision=1
description="Non-interactive network downloader"
depends="glibc openssl zlib"
source="https://ftp.gnu.org/gnu/wget/wget-$version.tar.gz"

build() {
    ./configure --prefix=/usr --with-ssl=openssl
    make -j"$(nproc)"
    make DESTDIR=$PKGDEST install
}
```

```bash
pkgmake build ./mypkg          # 构建包
pkgmake install wget-*.utm.tar.gz  # 安装
```

## 内核配置亮点 (UTM SE)

- **VirtIO** — 块设备、网络、控制台（UTM 虚拟硬件的核心）
- **ARM64 VHE** — 虚拟化扩展支持
- **EFI Stub** — 内核直接作为 EFI 可执行文件启动
- **EXT4 + F2FS + SquashFS** — 主流文件系统支持
- **OpenRC 兼容** — 与 init 系统对齐
- **Framebuffer Console** — 无需 X11 也能有图形控制台

## 在 UTM SE 中使用

1. 解压镜像：
   ```bash
   gunzip output/utm-linux-20260726-aarch64.img.gz
   ```

2. UTM SE 配置：
   - 新建虚拟机 → **Emulate** → **Linux**
   - Architecture: **ARM64**
   - Boot: **UEFI (QEMU_EFI)**
   - Memory: **2GB+**
   - Storage: 导入 `.img` 文件

3. 启动！

   ```
   UTM Linux — booting...
   ====================================
   [    0.000000] Booting Linux on physical CPU 0x0000000000...
   [    0.123456] virtio_blk virtio0: [vda] 4194304 512-byte sectors
   ...
   utmlinux login: root
   ```

## 已知限制

- **UTM SE 硬件限制**：无物理 GPU，依赖 virtio-gpu 或 framebuffer
- **构建需要 root**：分区、挂载操作需要特权
- **交叉编译**：完整构建必须在 x86_64 主机上进行，QEMU user-mode 用于 chroot
- **包生态初期**：基础包需要手动构建（脚本提供模板）

## Roadmap

- [ ] 完成首个可启动镜像
- [ ] 基础包仓库（10+ 包：python3, git, vim, openssh...）
- [ ] 自动化 CI 构建（GitHub Actions）
- [ ] 安装器（图形化/命令行）
- [ ] App Store / 包仓库同步
- [ ] Docker 集成
- [ ] 文档国际化（英文版）

## 许可证

MIT License — 所有构建脚本和配置。内核、工具链、包遵循上游许可证。

## 致谢

- [Linux From Scratch](https://www.linuxfromscratch.org/) — 构建方法论
- [Gentoo](https://www.gentoo.org/) — OpenRC 和 Ports 风格包管理启发
- [Alpine Linux](https://alpinelinux.org/) — 轻量发行版设计参考
- [CRUX](https://crux.nu/) — 简洁自举发行版参考
