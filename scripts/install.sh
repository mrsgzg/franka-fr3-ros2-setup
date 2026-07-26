#!/usr/bin/env bash
#
# Franka Research 3 + ROS 2 Humble 安装脚本
#
# 用途: 在 Ubuntu 22.04 / x86_64 上编译安装 libfranka 与 franka_ros2,
#       并应用两个必需的上游补丁。
#
# 前置条件: 已安装 ROS 2 Humble (见 README 第 2.1 节)
#
# ⚠️ 下面三个版本号由机器人的 System Image 版本决定。
#    改之前请先读 README 第 1 节。
#
set -euo pipefail

# ============ 版本配置 ============
# 对应 FR3 System Image 5.6.0 (libfranka 需 >=0.13.3, <0.14.1)
LIBFRANKA_VERSION="0.13.3"
FRANKA_ROS2_VERSION="v0.1.15"
FRANKA_DESCRIPTION_VERSION="0.3.0"

# ============ 路径配置 ============
LIBFRANKA_DIR="$HOME/franka/libfranka"
WS="$HOME/franka_ros2_ws"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

ros_setup="/opt/ros/humble/setup.bash"

info()  { echo -e "\n==================== $* ====================" ; }
ok()    { echo "  ✅ $*" ; }
warn()  { echo "  ⚠️  $*" ; }

# ---------------------------------------------------------------------------
info "[0/7] 环境检查"

if [[ ! -f "$ros_setup" ]]; then
  echo "错误: 未找到 ROS 2 Humble ($ros_setup)"
  echo "请先按 README 第 2.1 节安装 ROS 2 Humble。"
  exit 1
fi
# shellcheck disable=SC1090
source "$ros_setup"
ok "ROS 2 $ROS_DISTRO"

echo "  将要安装的版本组合:"
echo "    libfranka           $LIBFRANKA_VERSION"
echo "    franka_ros2         $FRANKA_ROS2_VERSION"
echo "    franka_description  $FRANKA_DESCRIPTION_VERSION"
echo ""
echo "  ⚠️ 这套版本对应 FR3 System Image 5.6.0。"
echo "     如果你的机器人固件版本不同,请先读 README 第 1 节并修改本脚本开头的变量。"
echo ""
read -r -p "  继续? [y/N] " reply
[[ "$reply" =~ ^[Yy]$ ]] || { echo "已取消。"; exit 0; }

# ---------------------------------------------------------------------------
info "[1/7] 修复 apt 源并安装系统依赖"

# 安装介质(cdrom)残留会让 apt update 返回非零退出码,中断脚本
if grep -q "^deb cdrom:" /etc/apt/sources.list 2>/dev/null; then
  warn "发现 cdrom 源残留,注释掉"
  sudo sed -i 's|^deb cdrom:|# deb cdrom:|' /etc/apt/sources.list
fi

# 第三方源的非致命警告不应中断安装
sudo apt update || warn "apt update 有非致命警告,继续"
sudo apt install -y \
  build-essential cmake git \
  libpoco-dev libeigen3-dev libfmt-dev
ok "系统依赖已安装"

# ---------------------------------------------------------------------------
info "[2/7] 获取 libfranka $LIBFRANKA_VERSION"

mkdir -p "$(dirname "$LIBFRANKA_DIR")"
if [[ -d "$LIBFRANKA_DIR/.git" ]]; then
  git -C "$LIBFRANKA_DIR" fetch --tags --quiet
else
  git clone --quiet https://github.com/frankaemika/libfranka.git "$LIBFRANKA_DIR"
fi
git -C "$LIBFRANKA_DIR" checkout --quiet "$LIBFRANKA_VERSION"
git -C "$LIBFRANKA_DIR" submodule update --init --recursive --quiet
ok "libfranka $(grep -m1 'set(libfranka_VERSION' "$LIBFRANKA_DIR/CMakeLists.txt")"

# ---------------------------------------------------------------------------
info "[3/7] 编译 libfranka 并安装为 .deb"

rm -rf "$LIBFRANKA_DIR/build"
mkdir -p "$LIBFRANKA_DIR/build"
pushd "$LIBFRANKA_DIR/build" > /dev/null

cmake -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTS=OFF -DBUILD_EXAMPLES=ON ..
cmake --build . -j"$(nproc)"

# 打包成 .deb 安装,而不是 make install ——
# 这样能被 apt 追踪,卸载和升级都干净
cpack -G DEB
sudo dpkg -i libfranka-"$LIBFRANKA_VERSION"-*.deb
popd > /dev/null

ok "已安装: $(dpkg -l | grep libfranka | awk '{print $2, $3}')"

# ---------------------------------------------------------------------------
info "[4/7] 获取 franka_ros2 $FRANKA_ROS2_VERSION"

mkdir -p "$WS/src"
if [[ -d "$WS/src/.git" ]]; then
  git -C "$WS/src" fetch --tags --quiet
else
  git clone --quiet https://github.com/frankarobotics/franka_ros2.git "$WS/src"
fi
git -C "$WS/src" checkout --quiet "$FRANKA_ROS2_VERSION"

# franka_description 在这个版本是独立仓库,需单独获取
if [[ -d "$WS/src/franka_description/.git" ]]; then
  git -C "$WS/src/franka_description" fetch --tags --quiet
else
  git clone --quiet https://github.com/frankaemika/franka_description.git \
    "$WS/src/franka_description"
fi
git -C "$WS/src/franka_description" checkout --quiet "$FRANKA_DESCRIPTION_VERSION"

ok "franka_ros2 $(git -C "$WS/src" describe --tags)"
ok "franka_description $(git -C "$WS/src/franka_description" describe --tags)"

# ---------------------------------------------------------------------------
info "[5/7] 应用补丁"

# 补丁说明见 README 第 5 节。升级 franka_ros2 后需重新评估这些补丁是否仍然必要。
for patch in "$REPO_ROOT"/patches/*.patch; do
  [[ -e "$patch" ]] || { warn "patches/ 目录为空"; break; }
  name="$(basename "$patch")"
  if git -C "$WS/src" apply --check "$patch" 2>/dev/null; then
    git -C "$WS/src" apply "$patch"
    ok "已应用 $name"
  elif git -C "$WS/src" apply --reverse --check "$patch" 2>/dev/null; then
    ok "$name 已经打过,跳过"
  else
    warn "$name 无法应用 —— 上游代码可能已变更,请手动检查"
  fi
done

# ---------------------------------------------------------------------------
info "[6/7] 安装 ROS 依赖"

if [[ ! -d "$HOME/.ros/rosdep/sources.cache" ]]; then
  sudo rosdep init 2>/dev/null || true
  rosdep update
fi
rosdep install --from-paths "$WS/src" --ignore-src --rosdistro humble -y

# rosdep 不会拉这个,但 franka_fr3_moveit_config 的 launch 必需
sudo apt install -y ros-humble-moveit-simple-controller-manager
ok "ROS 依赖已安装"

# ---------------------------------------------------------------------------
info "[7/7] 编译工作空间"

pushd "$WS" > /dev/null
colcon build --symlink-install \
  --cmake-args -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF
popd > /dev/null

# ---------------------------------------------------------------------------
cat <<EOF

==========================================================
✅ 安装完成

加载环境 (建议加进 ~/.bashrc):
    source /opt/ros/humble/setup.bash
    source $WS/install/setup.bash

⚠️  下一步必须配置实时调度权限,否则机械臂运动几次就会崩溃:
    bash $REPO_ROOT/scripts/setup_realtime.sh
    # 然后注销重新登录, 验证 \`ulimit -r\` 输出 99

验证与真机的连接 (只读,不会让机器人运动):
    $LIBFRANKA_DIR/build/examples/echo_robot_state <ROBOT_IP>

启动 MoveIt (先读 README 第 4 节的安全须知):
    ros2 launch franka_fr3_moveit_config moveit.launch.py robot_ip:=<ROBOT_IP>
==========================================================
EOF
