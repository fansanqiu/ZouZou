#!/usr/bin/env bash
# 走走：在任意 worktree 内快速构建 Debug 版并安装到已配对的 iPhone。
# 个人参数（UDID、TEAM、BID）从仓库根目录的 .zouzou-install.env 读取，该文件不入库。
# 用法：scripts/install-device.sh [可选: 目标 worktree 路径]
set -euo pipefail

CONFIG_NAME=".zouzou-install.env"
BUILD_LOG="/tmp/zouzou-install-build.log"
INSTALL_LOG="/tmp/zouzou-install-deploy.log"

die() { echo "❌ $*" >&2; exit 1; }

# 解析脚本真实路径（支持通过 ~/.local/bin/zouzou-install 等软链调用）
SOURCE="${BASH_SOURCE[0]}"
while [[ -L "$SOURCE" ]]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ "$SOURCE" == /* ]] || SOURCE="$DIR/$SOURCE"
done
SCRIPT_DIR="$(cd -P "$(dirname "$SOURCE")" && pwd)"
SCRIPT_REPO="$(cd "$SCRIPT_DIR/.." && pwd)"

# 1. 定位目标 worktree
if [[ $# -ge 1 && -n "$1" ]]; then
  REPO="$1"
else
  REPO="$(git rev-parse --show-toplevel 2>/dev/null || echo "$SCRIPT_REPO")"
fi

if [[ ! -d "$REPO/ZouZou.xcodeproj" ]]; then
  echo "❌ 当前目录不是走走项目或有效 worktree：${REPO}" >&2
  echo "   请 cd 到对应 worktree 目录后运行 scripts/install-device.sh，或传入路径：scripts/install-device.sh <路径>" >&2
  exit 1
fi

BRANCH="$(git -C "$REPO" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")"

# 2. 查找本机参数文件：当前 worktree 根目录 → 主 worktree 根目录 → 脚本所在仓库根目录
MAIN_REPO="$(git -C "$REPO" worktree list --porcelain 2>/dev/null | awk '/^worktree / {print substr($0, 10); exit}')"
CONFIG=""
if [[ -n "${ZOUZOU_INSTALL_ENV:-}" ]]; then
  CONFIG="$ZOUZOU_INSTALL_ENV"
else
  for dir in "$REPO" "$MAIN_REPO" "$SCRIPT_REPO"; do
    if [[ -n "$dir" && -f "$dir/$CONFIG_NAME" ]]; then
      CONFIG="$dir/$CONFIG_NAME"
      break
    fi
  done
fi

if [[ -z "$CONFIG" || ! -f "$CONFIG" ]]; then
  echo "❌ 未找到本机安装参数文件 ${CONFIG_NAME}" >&2
  echo "   请在主仓库根目录执行：" >&2
  echo "     cp scripts/install-device.env.example ${CONFIG_NAME}" >&2
  echo "   然后填写 UDID、TEAM、BID（该文件已加入 .gitignore，不会提交）。" >&2
  exit 1
fi

# shellcheck disable=SC1090
source "$CONFIG"

[[ -n "${UDID:-}" ]] || die "参数文件 ${CONFIG} 缺少 UDID（可用 xcrun devicectl list devices 查看）"
[[ -n "${TEAM:-}" ]] || die "参数文件 ${CONFIG} 缺少 TEAM（Apple Developer Team ID）"
[[ -n "${BID:-}" ]] || die "参数文件 ${CONFIG} 缺少 BID（个人调试用 Bundle Identifier）"

# 查询目标设备状态：输出 "transport|tunnelState|pairingState|devMode|name"
query_device_state() {
  xcrun devicectl list devices --json-output - --timeout 8 2>/dev/null | python3 -c '
import json, sys
udid = sys.argv[1]
try:
    data = json.load(sys.stdin)
except Exception:
    print("none|unavailable|unknown|unknown|iPhone")
    sys.exit(0)
for d in data.get("result", {}).get("devices", []):
    hw = d.get("hardwareProperties") or {}
    if hw.get("udid") == udid:
        conn = d.get("connectionProperties") or {}
        dev = d.get("deviceProperties") or {}
        transport = conn.get("transportType") or "none"
        tunnel = conn.get("tunnelState") or "unavailable"
        pairing = conn.get("pairingState") or "unknown"
        dev_mode = dev.get("developerModeStatus") or "unknown"
        name = dev.get("name") or "iPhone"
        print(f"{transport}|{tunnel}|{pairing}|{dev_mode}|{name}")
        sys.exit(0)
print("none|unavailable|not_found|unknown|iPhone")
' "$UDID"
}

is_channel_ready() {
  local transport="$1"
  local tunnel="$2"
  [[ "$transport" == "localNetwork" || "$transport" == "wired" ]] || return 1
  [[ "$tunnel" == "connected" || "$tunnel" == "available" ]] || return 1
  return 0
}

check_device_preflight() {
  local state transport tunnel pairing dev_mode name
  state="$(query_device_state)"
  IFS='|' read -r transport tunnel pairing dev_mode name <<< "$state"

  if [[ "$pairing" == "not_found" ]]; then
    echo "❌ 未找到目标 iPhone（UDID: ${UDID}）" >&2
    echo "   请确认手机与 Mac 在同一 Wi-Fi，或插上数据线并解锁手机后重试。" >&2
    exit 1
  fi
  if [[ "$pairing" != "paired" ]]; then
    echo "❌ 设备「${name}」未配对（当前状态：${pairing}）" >&2
    echo "   请用数据线连接 Mac，在手机上点击「信任此电脑」后重试。" >&2
    exit 1
  fi
  if [[ "$dev_mode" != "enabled" && "$dev_mode" != "unknown" ]]; then
    echo "❌ 设备「${name}」未开启开发者模式（当前状态：${dev_mode}）" >&2
    echo "   请在 iPhone「设置 → 隐私与安全性 → 开发者模式」中开启。" >&2
    exit 1
  fi
  if ! is_channel_ready "$transport" "$tunnel"; then
    echo "❌ 无法连接到「${name}」：无线与数据线通道均不可用（transport=${transport}, tunnel=${tunnel}）" >&2
    echo "   请确认手机已解锁且与 Mac 在同一 Wi-Fi，或直接插上数据线后重试。" >&2
    exit 1
  fi

  DEVICE_TRANSPORT="$transport"
  DEVICE_NAME="$name"
}

echo "==> 目标 worktree：${REPO}（分支：${BRANCH}）"
echo "==> 参数文件：${CONFIG}"
echo "==> 检测真机连接状态..."
check_device_preflight
if [[ "$DEVICE_TRANSPORT" == "localNetwork" ]]; then
  echo "    已就绪：${DEVICE_NAME}（无线连接）"
else
  echo "    已就绪：${DEVICE_NAME}（数据线连接）"
fi

echo "==> 个人签名构建当前目录（Debug，真机）..."
cd "$REPO"
if ! xcodebuild -project ZouZou.xcodeproj -scheme ZouZou \
  -configuration Debug \
  -destination 'generic/platform=iOS' \
  -derivedDataPath .derived/quick-install \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$TEAM" \
  PRODUCT_BUNDLE_IDENTIFIER="$BID" \
  build >"$BUILD_LOG" 2>&1; then
  echo "❌ 构建失败（日志见 ${BUILD_LOG}），最后 30 行：" >&2
  tail -30 "$BUILD_LOG" >&2
  exit 1
fi

APP="$REPO/.derived/quick-install/Build/Products/Debug-iphoneos/走走.app"
if [[ ! -d "$APP" ]]; then
  echo "❌ 未找到构建产物：${APP}" >&2
  exit 1
fi

# 安装前再确认一次通道（构建期间可能插拔了数据线）
check_device_preflight
INSTALL_MODE=""

if [[ "$DEVICE_TRANSPORT" == "localNetwork" ]]; then
  echo "==> 尝试通过无线安装到「${DEVICE_NAME}」..."
  if xcrun devicectl device install app --device "$UDID" --timeout 90 "$APP" >"$INSTALL_LOG" 2>&1; then
    INSTALL_MODE="无线"
  else
    echo "⚠️  无线安装失败，正在检测数据线连接以尝试回退..." >&2
    retry_state="$(query_device_state)"
    IFS='|' read -r retry_transport retry_tunnel _ _ _ <<< "$retry_state"
    if [[ "$retry_transport" == "wired" ]] && is_channel_ready "$retry_transport" "$retry_tunnel"; then
      echo "==> 检测到数据线连接，改用数据线安装到「${DEVICE_NAME}」..."
      if xcrun devicectl device install app --device "$UDID" --timeout 90 "$APP" >"$INSTALL_LOG" 2>&1; then
        INSTALL_MODE="数据线（无线失败后回退）"
      else
        echo "❌ 数据线回退安装仍失败，错误详情：" >&2
        tail -20 "$INSTALL_LOG" >&2
        exit 1
      fi
    else
      echo "❌ 无线安装失败，且未检测到可用的数据线连接。" >&2
      echo "   请插上数据线或保持手机亮屏解锁在同一 Wi-Fi 后重试。错误详情：" >&2
      tail -20 "$INSTALL_LOG" >&2
      exit 1
    fi
  fi
else
  echo "==> 通过数据线安装到「${DEVICE_NAME}」..."
  if xcrun devicectl device install app --device "$UDID" --timeout 90 "$APP" >"$INSTALL_LOG" 2>&1; then
    INSTALL_MODE="数据线"
  else
    echo "❌ 数据线安装失败，请检查数据线连接并确认手机已解锁。错误详情：" >&2
    tail -20 "$INSTALL_LOG" >&2
    exit 1
  fi
fi

echo "==> 启动走走..."
xcrun devicectl device process launch --device "$UDID" "$BID" >/dev/null 2>&1 || true

echo "✅ 完成：已通过${INSTALL_MODE}将 [${BRANCH}] 安装到「${DEVICE_NAME}」"
