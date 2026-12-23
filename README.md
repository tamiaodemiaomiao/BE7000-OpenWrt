# Xiaomi BE7000 OpenWrt (Linux 6.18 / 80MB 单分区 uboot2.0 适配版)

本仓库提供 **小米 BE7000（Qualcomm IPQ9554 / `qualcommbe/ipq95xx`）** 基于上游 [Quarx2k/OpenWRT-BE7000](https://github.com/Quarx2k/OpenWRT-BE7000)（Linux **6.18** 主线内核、PPE 硬件转发加速、`ath11k` + `ath12k` Wi-Fi 7 驱动）的 **80MB 单 `rootfs` 分区 + `uboot2.0` 编译配置与补丁脚本**。

## 分支说明

| 分支 | 定位 | 包含内容 |
| :--- | :--- | :--- |
| **`main`**（当前分支） | **纯净版 OpenWrt** | 仅含 80MB 单分区补丁 + Linux 6.18 原生 BTF 内核 + 官方 LuCI + 简体中文 + `ttyd`，**不含任何第三方插件与第三方主题**，适合作为基础底座克隆二改 |
| **`daeuniverse-vantage`** | **个人自用定制版** | 在 `main` 基础上集成 `QiuSimons/luci-app-daeuniverse`（`honk` + `dae` 双核 + Doona 面板）、`tailscale` + 社区面板、并将 `anothaDev/luci-theme-vantage` 设为默认主题与控制面板 |

---

## ⚠️ 刷入前提：U-Boot 与分区表硬性要求（必看防砖！）

> [!CAUTION]
> **切勿在小米原厂双 40MB 分区表上直接刷入本仓库编译的固件！**
> 原厂双分区（同时存在 `rootfs` 和 `rootfs_1`，各 40MB）请直接使用上游 [Quarx2k/OpenWRT-BE7000](https://github.com/Quarx2k/OpenWRT-BE7000) 原版构建，不要套用本仓库的 80MB 补丁。

本仓库编译的固件**严格要求**你的小米 BE7000 已经满足以下底层环境（常见于曾刷过 **QWRT 80MB 大分区方案** 的机器）：

### 1. U-Boot 要求
- 已在 `0:APPSBL`（`mtd18`）刷入 **`pepe2k/u-boot_mod`（`uboot2.0`，如 `24.04.09`）** 不死 Web U-Boot（支持 `http://192.168.1.1` 网页上传 `factory.ubi` / `factory.bin` 刷入，引导命令从 `rootfs` UBI 的 `kernel` 卷加载 `config@al02-c6`）。
- 验证方式（在现有路由器 SSH 中执行）：
  ```sh
  strings /dev/mtd18 | grep -E "uboot2\.0|config@al02-c6|httpd 192\.168\.1\.1"
  ```

### 2. 分区表（`0:MIBIB` / `/proc/mtd`）硬性要求
在现有系统 SSH 中执行 `cat /proc/mtd`，必须与下方关键分区**名称、大小与偏移完全一致**（尤其是 **80MB 单 `rootfs`、不存在 `rootfs_1`、`overlay` 位于 `mtd27`**）：

```text
mtd17: 00080000 00020000 "0:APPSBLENV"   # 512 KiB,  offset 0x00d00000 (13631488)
mtd18: 00100000 00020000 "0:APPSBL"      # 1 MiB,    uboot2.0
mtd20: 00100000 00020000 "0:ART"         # 1 MiB,    无线校准参数
mtd23: 05000000 00020000 "rootfs"        # 80 MiB,   offset 0x01140000 (18087936)  <-- 必须为 05000000 且无 rootfs_1
mtd24: 00080000 00020000 "bdata"
mtd25: 00080000 00020000 "crash"
mtd26: 00080000 00020000 "crash_syslog"
mtd27: 01c00000 00020000 "overlay"       # 28 MiB,   offset 0x062c0000 (103546880) <-- 开机后映射为 be7000-data (/overlay)
mtd28: 00040000 00020000 "KF"
```

- **实际可用空间**：
  - `mtd23` (`rootfs`) 物理 80 MiB（640 PEB），扣除 UBI 20 块坏块保留及元数据后，安全上限约 **610 LEB**（硬件上限 616 LEB ≈ **74.6 MiB**，对应 `factory.ubi` 约 **77.2 MiB**）。
  - `mtd27` (`be7000-data`) 独立提供 **28 MiB** 物理分区（约 **20.4 MiB** 可用 UBIFS `/overlay`），首次启动由 `79_be7000_nand_data` 自动格式化挂载，**日常使用不占用 `mtd23` 空间**。

### 3. 刷机前必做：备份全部底层分区
动手前务必在原系统（如 QWRT）SSH 中备份除 `rootfs`/`overlay` 之外的所有底层分区并下载到电脑保存：
```sh
mkdir -p /tmp/be7000_backup
awk -F'[: "]+' '/^mtd/ && $4 != "rootfs" && $4 != "overlay" {gsub(":","_",$4); print $1, $4}' /proc/mtd | while read dev name; do
  dd if=/dev/$dev of="/tmp/be7000_backup/${dev}_${name}.bin" 2>/dev/null
done
ls -lh /tmp/be7000_backup/
```

---

## 本仓库补丁核心改动与避坑说明

`scripts/apply-80m-patch.sh` 对上游 `Quarx2k/OpenWRT-BE7000` 做了 6 处精准适配：

1. **DTS 合并为 80MB 单 `rootfs`**（`target/linux/qualcommbe/dts/ipq9574-be7000-nand.dtsi`）：将 `rootfs` 从 `0x2800000`（40MB）改为 `0x5000000`（80MB），移除 `rootfs_1` 节点。
2. **开启 `MODULE_ALLOW_BTF_MISMATCH`（极关键避坑！）**（`package/boot/be7000-nand/build.sh`）：
   - `be7000-nand/build.sh` 会在打包阶段单独二次编译一版 NAND 专用内核 `Image`。
   - 如果 `.config` 开启了原生 BTF（`CONFIG_KERNEL_DEBUG_INFO_BTF=y`），而 NAND 二次内核未开启 `CONFIG_MODULE_ALLOW_BTF_MISMATCH=y`，**开机后内核会因 split-BTF 不匹配拒载 `qcom-ppe.ko`，导致系统亮白灯但 4 个 2.5G 网口全部无法获取 IP / 无法 ping 通！**
   - 本脚本自动向 `build.sh` 注入 `--enable MODULE_ALLOW_BTF_MISMATCH`，在完整保留 `/sys/kernel/btf/vmlinux` 的同时确保所有 `.ko` 驱动正常加载。
3. **移除原厂双分区 `flag_boot_rootfs` 校验**（`package/boot/be7000-nand/files/lib/be7000-nand.sh`）：`uboot2.0` 为单分区引导，没有小米原厂 `flag_boot_rootfs` 环境变量；同时将分区几何校验更新为 `mtd23`（`83886080`）和 `mtd27`（`29360128`）。
4. **修正 `/overlay` 数据分区编号**（`package/boot/be7000-nand/files/lib/preinit/79_be7000_nand_data`）：移除 `rootfs_1` 后，28MB 数据区编号由 `mtd28` 顺移为 `mtd27`。
5. **放开 40MB 容量硬限制**（`build.sh`、`lib/upgrade/be7000-nand.sh`、`imagebuilder-image.sh`）：将原厂 40MB 槽位上限（`296`/`300` LEB ≈ 37.5MB）调整为 `610` LEB（适配 80MB 单分区）。
6. **关闭 `CONFIG_ALL_KMODS`**（`configs/seed.config`）：上游 `config.be7000-nand` 默认开启了 `CONFIG_ALL_KMODS=y`，会多编上千个用不到的驱动且容易拖慢 BTF 编译速度，关闭后仍会自动编译 BE7000 所需全部驱动。

---

## 本地编译步骤（Ubuntu 24.04 / WSL2）

### 1. 环境准备
- 推荐 **Ubuntu 24.04 LTS**（Windows 用户推荐 **WSL2**，若 C 盘空间不足 **60~80GB**，可用 `wsl --manage Ubuntu-24.04 --move "D:\WSL\Ubuntu-24.04"` 迁移至其他盘，并务必在 Linux 主目录 `~` 内编译，**切勿在 `/mnt/c/` 等 NTFS 目录编译**）。
- 安装编译依赖（注意 `dwarves` 提供 `pahole`，是编译内核 BTF 必需）：
  ```bash
  sudo apt update && sudo apt upgrade -y
  sudo apt install -y \
    build-essential clang flex bison g++ gawk gcc-multilib g++-multilib \
    gettext git libncurses-dev libssl-dev python3-dev python3-setuptools \
    python3-pyelftools rsync swig unzip zlib1g-dev file wget curl \
    ccache cmake ninja-build meson pkg-config device-tree-compiler \
    libelf-dev libdw-dev liblzma-dev time xsltproc zstd patch cpio \
    autoconf automake libtool subversion u-boot-tools bc dwarves
  ```

### 2. 克隆本仓库并一键编译
```bash
cd ~
git clone https://github.com/tamiaodemiaomiao/BE7000-OpenWrt.git
cd BE7000-OpenWrt
bash scripts/build.sh
```
> 💡 若需自行增删软件，可在 `scripts/build.sh` 执行到 `make defconfig` 后自行进入 `openwrt-be7000/` 运行 `make menuconfig` 定制，再执行 `make -j$(nproc)`（WSL2 下编译前务必净化 `PATH`，去掉含空格的 Windows 路径）。

编译完成后，`output/` 目录会生成两个刷机文件：
- **`*-xiaomi_be7000-nand-squashfs-factory.ubi`**：用于 **U-Boot（`uboot2.0`）首次全新刷入** 或救砖。
- **`*-xiaomi_be7000-nand-squashfs-sysupgrade.bin`**：用于 **已刷入本固件后的网页后台在线升级**。

---

## 刷机与开机验收

### 首次从 QWRT 刷入
1. 电脑有线连接 BE7000，设静态 IP **`192.168.1.12`**（掩码 `255.255.255.0`），暂时关闭电脑 Wi-Fi 和代理软件。
2. BE7000 断电 → 按住 **Reset** 孔不放 → 插电等待指示灯闪烁后松手。
3. 浏览器打开 **`http://192.168.1.1`** 进入 `uboot2.0` 页面 → 上传 **`*-squashfs-factory.ubi`** 开始刷写。
4. 观察指示灯：黄灯闪烁（写入）→ 黄灯常亮（加载内核）→ **白灯从下到上再从上到下跑马灯**（Linux 6.18 启动）→ 黄灯闪/亮 → **底部白灯常亮**（开机完毕）。
5. 电脑改回自动获取 IP，访问 **`http://192.168.1.1`**（账号 `root`，默认无密码）。

### 开机 SSH 验收
```sh
uname -a                                          # 确认 Linux 6.18.x
ls -lh /sys/kernel/btf/vmlinux                    # 确认原生内核 BTF 存在 (~4MB)
cat /proc/mtd | grep -E "rootfs|be7000-data"      # 确认 mtd23=05000000, mtd27=01c00000
df -h / /overlay                                  # 确认 /overlay 挂载在 /dev/ubi1_1 (~20MB)
lsmod | grep -E "ppe|ath11k|ath12k"               # 确认 PPE 与双射频无线驱动已加载
```

### 网口与无线说明
- 默认配置将 **4 个 2.5G 网口（`eth0`~`eth3`）全部划入 `br-lan`**：
  - **用作 AP / 旁路由**：直接在 `网络 → 接口 → lan` 改为同网段静态 IP（注意新版 LuCI 需带 `/24`，如 `192.168.31.5/24`）、填网关与 DNS、关闭 IPv4 DHCP 与 IPv6 RA/DHCPv6/NDP 即可。
  - **用作主路由**：在 `网络 → 接口 → 设备 → br-lan` 中移出一个网口（如 `eth0`），再新建 `wan` 接口。
- 首次刷完默认关闭无线，需在 `网络 → 无线` 中设置国家代码 `CN` 并手动启用。

---

## 致谢
- 上游 BE7000 6.18 适配：[Quarx2k/OpenWRT-BE7000](https://github.com/Quarx2k/OpenWRT-BE7000)
- OpenWrt 官方项目：[openwrt/openwrt](https://github.com/openwrt/openwrt)
