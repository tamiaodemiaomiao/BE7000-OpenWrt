#!/usr/bin/env bash
set -euo pipefail

# 将 Quarx2k/OpenWRT-BE7000 的原生 40MB 双分区 NAND 方案
# 适配为 uboot2.0 (pepe2k) + 80MB 单 rootfs (0x5000000) + 28MB overlay (mtd27)

OPENWRT_DIR="${1:-.}"
cd "$OPENWRT_DIR"

echo "[1/6] 修改 DTS 分区表: rootfs 扩容至 80MB (0x5000000) 并移除 rootfs_1..."
sed -i 's/reg = <0x1140000 0x2800000>;/reg = <0x1140000 0x5000000>;/' \
  target/linux/qualcommbe/dts/ipq9574-be7000-nand.dtsi
sed -i '/partition@3940000 {/,/};/d' \
  target/linux/qualcommbe/dts/ipq9574-be7000-nand.dtsi

echo "[2/6] 修改 package/boot/be7000-nand/build.sh: 移除 rootfs_1、放开 80MB 上限并启用 MODULE_ALLOW_BTF_MISMATCH..."
sed -i '/partition@3940000/d' package/boot/be7000-nand/build.sh
sed -i 's/\$((300\*131072))/$((610*131072))/' package/boot/be7000-nand/build.sh
if ! grep -q 'MODULE_ALLOW_BTF_MISMATCH' package/boot/be7000-nand/build.sh; then
  sed -i 's/--enable PHY_QCOM_QMP_COMBO/--enable PHY_QCOM_QMP_COMBO --enable MODULE_ALLOW_BTF_MISMATCH/' \
    package/boot/be7000-nand/build.sh
fi

echo "[3/6] 修改 lib/be7000-nand.sh: 适配 80MB mtd23 + 28MB mtd27，移除原厂双分区 flag_boot_rootfs 校验..."
cat > package/boot/be7000-nand/files/lib/be7000-nand.sh << 'EOF'
be7000_nand_slot() {
	case "$(cat /sys/class/ubi/ubi0/mtd_num)" in
		23) echo 0;;
		*) return 1;;
	esac
}

be7000_nand_geometry() {
	local n="$1" name="$2" size="$3" offset="$4" dir="/sys/class/mtd/mtd$1"
	[ "$(cat "$dir/name")" = "$name" ] &&
	[ "$(cat "$dir/size")" = "$size" ] &&
	[ "$(cat "$dir/offset")" = "$offset" ] &&
	[ "$(cat "$dir/erasesize")" = 131072 ] &&
	[ "$(cat "$dir/writesize")" = 2048 ]
}

be7000_nand_guard() {
	[ "$(cat /tmp/sysinfo/board_name)" = xiaomi,be7000-nand ] || return 1
	[ "$(be7000_nand_slot)" = 0 ] || return 1
	be7000_nand_geometry 23 rootfs 83886080 18087936 || return 1
	be7000_nand_geometry 27 be7000-data 29360128 103546880 || return 1
	be7000_nand_geometry 17 0:APPSBLENV 524288 13631488 || return 1
}
EOF

echo "[4/6] 修改 preinit/79_be7000_nand_data: 数据分区由 mtd28 调整为 mtd27..."
sed -i 's/-m 28/-m 27/g; s/mtd28/mtd27/g' \
  package/boot/be7000-nand/files/lib/preinit/79_be7000_nand_data

echo "[5/6] 修改 lib/upgrade/be7000-nand.sh: 在线升级容量限制 296 -> 610 LEB..."
sed -i 's/-le 296/-le 610/' \
  package/boot/be7000-nand/files/lib/upgrade/be7000-nand.sh

echo "[6/6] 修改 imagebuilder-image.sh: 打包容量限制 296/300 -> 610 LEB..."
sed -i 's/\b296\b/610/g; s/\b300\b/610/g' \
  package/boot/be7000-nand/imagebuilder-image.sh

echo "80MB 单分区补丁应用完成！当前改动摘要："
git status -s
