#!/usr/bin/env bash
set -euo pipefail

# 为 daeuniverse-vantage 分支接入第三方源并检查宿主机 Rust/Zig/Go/eBPF 工具链
OPENWRT_DIR="${1:-.}"
cd "$OPENWRT_DIR"

echo ">>> [1/3] 添加 anothaDev/luci-theme-vantage 主题与仪表盘源..."
grep -q "luci-theme-vantage" feeds.conf.default || \
  echo "src-git vantage https://github.com/anothaDev/luci-theme-vantage.git" >> feeds.conf.default

echo ">>> [2/3] 拉取 QiuSimons/luci-app-daeuniverse（honk + dae 双核 + Doona 面板）..."
rm -rf package/luci-app-daeuniverse
git clone --depth=1 https://github.com/QiuSimons/luci-app-daeuniverse.git package/luci-app-daeuniverse

echo ">>> [3/3] 检查宿主机 honk/dae 源码编译所需工具链..."
missing=()
for bin in rustup cargo zig cargo-zigbuild bpf-linker clang llvm-strip pahole; do
  command -v "$bin" >/dev/null 2>&1 || missing+=("$bin")
done

if [ "${#missing[@]}" -gt 0 ]; then
  echo "ERROR: 缺少以下宿主机工具: ${missing[*]}" >&2
  echo "请先按 README.md 安装 Rust/Zig/bpf-linker/cargo-zigbuild/dwarves 等依赖后再运行。" >&2
  exit 1
fi

echo "宿主机工具链检查通过:"
zig version
cargo-zigbuild --version
bpf-linker --version
clang --version | head -n 1
