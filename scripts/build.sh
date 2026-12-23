#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OPENWRT_DIR="${OPENWRT_DIR:-$REPO_ROOT/openwrt-be7000}"
UPSTREAM_REPO="https://github.com/Quarx2k/OpenWRT-BE7000.git"
UPSTREAM_BRANCH="be7000-snapshot"

# 净化 WSL2 下可能混入的含空格 Windows PATH，保留标准 Linux 路径
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

if [ ! -d "$OPENWRT_DIR/.git" ]; then
  echo ">>> 克隆上游 Quarx2k/OpenWRT-BE7000 ($UPSTREAM_BRANCH)..."
  git clone --branch "$UPSTREAM_BRANCH" --single-branch --depth=1 "$UPSTREAM_REPO" "$OPENWRT_DIR"
fi

echo ">>> 应用 80MB 单分区 + uboot2.0 补丁..."
bash "$REPO_ROOT/scripts/apply-80m-patch.sh" "$OPENWRT_DIR"

cd "$OPENWRT_DIR"
./scripts/feeds update -a
./scripts/feeds install -a

# 应用自定义文件（如有）
if [ -d "$REPO_ROOT/files" ]; then
  rm -rf "$OPENWRT_DIR/files"
  cp -a "$REPO_ROOT/files" "$OPENWRT_DIR/files"
fi

# 合并基础 config.be7000-nand 与本分支 seed.config
cp config.be7000-nand .config
sed -i '/CONFIG_ALL_KMODS/d; /CONFIG_KERNEL_DEBUG_INFO_REDUCED/d' .config
cat "$REPO_ROOT/configs/seed.config" >> .config
make defconfig

echo ">>> 预下载源码包..."
make download -j8

echo ">>> 开始编译..."
make -j"$(nproc)"

# 检查镜像与 LEB 占用
ARTIFACTS="$OPENWRT_DIR/build_dir/target-aarch64_cortex-a53_musl/linux-qualcommbe_ipq95xx/be7000-nand-artifacts"
if [ -f "$ARTIFACTS/kernel.itb" ] && [ -f "$ARTIFACTS/root.squashfs" ]; then
  K=$(stat -c %s "$ARTIFACTS/kernel.itb")
  R=$(stat -c %s "$ARTIFACTS/root.squashfs")
  LEBS=$(( (K+126975)/126976 + (R+126975)/126976 ))
  echo ">>> 镜像校验: kernel=$((K/1048576))MiB, rootfs=$((R/1048576))MiB, total_LEBs=${LEBS} / 610 (80MB 硬件上限约 616)"
fi

mkdir -p "$REPO_ROOT/output"
cp -f bin/targets/qualcommbe/ipq95xx/*be7000*factory.ubi \
      bin/targets/qualcommbe/ipq95xx/*be7000*sysupgrade.bin \
      "$REPO_ROOT/output/"
echo ">>> 编译完成！固件已输出至: $REPO_ROOT/output/"
ls -lh "$REPO_ROOT/output/"
