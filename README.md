# Xiaomi BE7000 OpenWrt — `daeuniverse-vantage` 定制分支

> 本分支基于 `main`（纯净 OpenWrt 6.18 / 80MB 单分区 `uboot2.0` 适配版）扩展，集成 **DAE Universe 双核（`honk` + `dae` + Doona 面板）**、**Tailscale + 社区面板**、以及默认启用的 **Vantage 主题与实时控制面板**。
> 如需无第三方插件与主题的纯净 OpenWrt 底座，请切换到 **`main`** 分支。

## 本分支新增内容

- **透明代理双核**：[QiuSimons/luci-app-daeuniverse](https://github.com/QiuSimons/luci-app-daeuniverse)（同时内置 `honk-core` 与 `dae (kdae)` 双核心，支持在 LuCI 页面一键切换，共用内置 **Doona** 面板；直接利用 Linux 6.18 内核原生 `/sys/kernel/btf/vmlinux`，无需外部 `vmlinux-btf` 包）。
- **异地组网**：`tailscale` + `luci-app-tailscale-community`（适配 OpenWrt 25.12/SNAPSHOT `apk` 体系）。
- **默认主题与控制面板**：[anothaDev/luci-theme-vantage](https://github.com/anothaDev/luci-theme-vantage)（`luci-theme-vantage`、`luci-app-vantage` 及 `tailscale` / `traffic` / `aps` 扩展卡片），并通过 `files/etc/uci-defaults/99-default-theme-vantage` 锁定首次开机**默认主题为 Vantage、默认语言为简体中文**。
- **空间控制（实测）**：不混装 PassWall2 及多套冗余代理核心，实测产物 **`factory.ubi` ≈ 68 MiB**、**`sysupgrade.bin` ≈ 65 MiB**，占用 **`537 / 610 LEB`**（距离 80MB 物理上限 616 LEB 仍有近 **10 MiB** 富余，另附独立 **28 MiB** `/overlay` 数据分区）。

---

## ⚠️ 刷入前提：U-Boot 与分区表硬性要求（必看防砖！）

> [!CAUTION]
> **切勿在小米原厂双 40MB 分区表上直接刷入本仓库编译的固件！**
> 原厂双分区（同时存在 `rootfs` 和 `rootfs_1`，各 40MB）请直接使用上游 [Quarx2k/OpenWRT-BE7000](https://github.com/Quarx2k/OpenWRT-BE7000) 原版构建，不要套用本仓库的 80MB 补丁。

本固件**严格要求**小米 BE7000 已具备以下底层环境（例如曾刷过 **QWRT 80MB 大分区方案**）：

1. **U-Boot**：`0:APPSBL`（`mtd18`）已刷入 **`pepe2k/u-boot_mod`（`uboot2.0`，如 `24.04.09`）** 不死 Web U-Boot（支持 `http://192.168.1.1` 网页刷写 `factory.ubi`）。
2. **分区表（`0:MIBIB` / `cat /proc/mtd`）必须严格匹配**：
   ```text
   mtd17: 00080000 00020000 "0:APPSBLENV"   # 512 KiB, offset 0x00d00000
   mtd23: 05000000 00020000 "rootfs"        # 80 MiB,  offset 0x01140000 (单分区，不可存在 rootfs_1)
   mtd27: 01c00000 00020000 "overlay"       # 28 MiB,  offset 0x062c0000 (开机映射为 be7000-data)
   ```
3. **刷机前务必备份全部底层分区**（`0:MIBIB`、`0:APPSBL`、`0:ART`、`bdata` 等）：
   ```sh
   mkdir -p /tmp/be7000_backup
   awk -F'[: "]+' '/^mtd/ && $4 != "rootfs" && $4 != "overlay" {gsub(":","_",$4); print $1, $4}' /proc/mtd | while read dev name; do
     dd if=/dev/$dev of="/tmp/be7000_backup/${dev}_${name}.bin" 2>/dev/null
   done
   ```

---

## 本分支编译注意事项与额外避坑点

除 `main` 分支已说明的 6 处 80MB 分区与 **`MODULE_ALLOW_BTF_MISMATCH`** 补丁外，本分支还需注意以下几点：

1. **宿主机额外工具链依赖（用于从源码编译 `honk` 和 `dae` 双核）**：
   - 除 OpenWrt 常规依赖与 `dwarves`（`pahole`）外，还需安装 `libclang-dev llvm lld libbpf-dev`、`rustup`、`zig`、`cargo-zigbuild`、`bpf-linker`（以及 Go 1.26.10+，`scripts/build.sh` 若未检测到宿主机 `go` 会自动先编译 OpenWrt 自带新版 Go）。
2. **勿与 `luci-app-maofan` 同时默认安装（菜单冲突）**：
   - `luci-app-vantage` 与 `luci-app-maofan` 均注册了 `"admin/dashboard"` 菜单键，同时安装会导致 Vantage 控制面板被覆盖。如确需共存，需修改其中一个插件 `/usr/share/luci/menu.d/*.json` 的菜单路径。
3. **为何不建议与 PassWall2 全套核心同编**：
   - OpenWrt 主线 SNAPSHOT 默认不含 `rust/host`（会导致 PassWall2 默认勾选的 `shadowsocks-rust` 报错）；且同时内置 `honk` + `dae` + `sing-box` + `xray-core` 会使 `factory.ubi` 逼近 **75 MiB**（离 80MB 上限仅余 2~3MB）。本分支仅保留 DAE Universe 双核，空间宽裕稳定。

---

## 本地编译步骤（Ubuntu 24.04 / WSL2）

### 1. 安装基础编译依赖 + Rust / Zig / eBPF 工具链
```bash
# 基础与 BTF/LLVM 依赖
sudo apt update && sudo apt upgrade -y
sudo apt install -y \
  build-essential clang flex bison g++ gawk gcc-multilib g++-multilib \
  gettext git libncurses-dev libssl-dev python3-dev python3-setuptools \
  python3-pyelftools rsync swig unzip zlib1g-dev file wget curl \
  ccache cmake ninja-build meson pkg-config device-tree-compiler \
  libelf-dev libdw-dev liblzma-dev time xsltproc zstd patch cpio \
  autoconf automake libtool subversion u-boot-tools bc \
  dwarves libclang-dev llvm lld libbpf-dev

# 安装 rustup + cargo-zigbuild
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
source "$HOME/.cargo/env"
cargo install --locked cargo-zigbuild

# 安装官方最新稳定版 Zig 到 ~/.local/zig
ZIG_URL=$(python3 -c "import json,urllib.request; d=json.loads(urllib.request.urlopen('https://ziglang.org/download/index.json').read()); vers=[k for k in d if k!='master']; print(d[vers[0]]['x86_64-linux']['tarball'])")
curl -L "$ZIG_URL" -o /tmp/zig.tar.xz
rm -rf "$HOME/.local/zig" && mkdir -p "$HOME/.local/zig"
tar -xf /tmp/zig.tar.xz -C "$HOME/.local/zig" --strip-components=1 && rm -f /tmp/zig.tar.xz

# 安装预编译 bpf-linker 到 ~/.cargo/bin/
curl -L "https://github.com/aya-rs/bpf-linker/releases/download/v0.13.0/bpf-linker-x86_64-unknown-linux-musl.tar.zst" -o /tmp/bpf-linker.tar.zst
mkdir -p /tmp/bpf-linker-ext && tar --zstd -xf /tmp/bpf-linker.tar.zst -C /tmp/bpf-linker-ext
find /tmp/bpf-linker-ext -name bpf-linker -type f -exec mv {} "$HOME/.cargo/bin/bpf-linker" \;
chmod +x "$HOME/.cargo/bin/bpf-linker" && rm -rf /tmp/bpf-linker.tar.zst /tmp/bpf-linker-ext
```

### 2. 克隆本分支并一键编译
```bash
cd ~
git clone -b daeuniverse-vantage https://github.com/tamiaodemiaomiao/BE7000-OpenWrt.git
cd BE7000-OpenWrt
bash scripts/build.sh
```
编译产物将自动复制到 `output/`：
- **`*-xiaomi_be7000-nand-squashfs-factory.ubi`**：U-Boot（`uboot2.0`）首次全新刷机 / 救砖用。
- **`*-xiaomi_be7000-nand-squashfs-sysupgrade.bin`**：已运行本 80MB OpenWrt 系统后的后台在线升级用（跨插件切换时建议**取消勾选保留配置**，以便触发默认 Vantage 主题与简体中文初始化）。

---

## 致谢
- 上游 BE7000 6.18 适配：[Quarx2k/OpenWRT-BE7000](https://github.com/Quarx2k/OpenWRT-BE7000)
- DAE Universe 双核插件：[QiuSimons/luci-app-daeuniverse](https://github.com/QiuSimons/luci-app-daeuniverse)
- Vantage 主题与仪表盘：[anothaDev/luci-theme-vantage](https://github.com/anothaDev/luci-theme-vantage)
