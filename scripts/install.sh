#!/usr/bin/env bash
#
# Franka Research 3 + ROS 2 Humble installer
# Franka Research 3 + ROS 2 Humble 安装脚本
#
# University of Manchester, Department of Computer Science
# Franka Panda Lab, Room 1.20
#
# Builds and installs libfranka and franka_ros2, applying the two required
# upstream patches.
# 编译安装 libfranka 与 franka_ros2,并应用两个必需的上游补丁。
#
# Prerequisite: ROS 2 Humble already installed (see README section 2.1)
# 前置条件: 已安装 ROS 2 Humble (见 README 第 2.1 节)
#
# ⚠️ The three version numbers below are dictated by your robot's System Image.
#    Read README section 1 before changing them.
# ⚠️ 下面三个版本号由机器人的 System Image 版本决定。改之前请先读 README 第 1 节。
#
set -euo pipefail

# ============ Version configuration / 版本配置 ============
# For FR3 System Image 5.6.0 (requires libfranka >=0.13.3, <0.14.1)
# 对应 FR3 System Image 5.6.0 (libfranka 需 >=0.13.3, <0.14.1)
LIBFRANKA_VERSION="0.13.3"
FRANKA_ROS2_VERSION="v0.1.15"
FRANKA_DESCRIPTION_VERSION="0.3.0"

# ============ Paths / 路径配置 ============
LIBFRANKA_DIR="$HOME/franka/libfranka"
WS="$HOME/franka_ros2_ws"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

ros_setup="/opt/ros/humble/setup.bash"

info() { echo -e "\n==================== $* ====================" ; }
ok()   { echo "  ✅ $*" ; }
warn() { echo "  ⚠️  $*" ; }

# ---------------------------------------------------------------------------
info "[0/7] Environment check / 环境检查"

if [[ ! -f "$ros_setup" ]]; then
  echo "ERROR: ROS 2 Humble not found at $ros_setup"
  echo "错误: 未找到 ROS 2 Humble"
  echo "Install it first — see README section 2.1 / 请先按 README 第 2.1 节安装"
  exit 1
fi
# shellcheck disable=SC1090
source "$ros_setup"
ok "ROS 2 $ROS_DISTRO"

echo ""
echo "  Versions to install / 将要安装的版本组合:"
echo "    libfranka           $LIBFRANKA_VERSION"
echo "    franka_ros2         $FRANKA_ROS2_VERSION"
echo "    franka_description  $FRANKA_DESCRIPTION_VERSION"
echo ""
echo "  ⚠️  This set targets FR3 System Image 5.6.0."
echo "      If your robot firmware differs, read README section 1 and edit"
echo "      the variables at the top of this script."
echo "  ⚠️  这套版本对应 FR3 System Image 5.6.0。如果你的机器人固件版本不同,"
echo "      请先读 README 第 1 节并修改本脚本开头的变量。"
echo ""
read -r -p "  Continue? / 继续? [y/N] " reply
[[ "$reply" =~ ^[Yy]$ ]] || { echo "Aborted. / 已取消。"; exit 0; }

# ---------------------------------------------------------------------------
info "[1/7] Fix apt sources, install system deps / 修复 apt 源并安装系统依赖"

# Leftover install media makes `apt update` return non-zero, aborting the script.
# 安装介质(cdrom)残留会让 apt update 返回非零退出码,中断脚本。
if grep -q "^deb cdrom:" /etc/apt/sources.list 2>/dev/null; then
  warn "Commenting out leftover cdrom source / 发现 cdrom 源残留,注释掉"
  sudo sed -i 's|^deb cdrom:|# deb cdrom:|' /etc/apt/sources.list
fi

# Non-fatal warnings from third-party repos must not abort the install.
# 第三方源的非致命警告不应中断安装。
sudo apt update || warn "apt update had non-fatal warnings, continuing / 有非致命警告,继续"
sudo apt install -y \
  build-essential cmake git \
  libpoco-dev libeigen3-dev libfmt-dev
ok "System dependencies installed / 系统依赖已安装"

# ---------------------------------------------------------------------------
info "[2/7] Fetch libfranka $LIBFRANKA_VERSION / 获取 libfranka"

mkdir -p "$(dirname "$LIBFRANKA_DIR")"
if [[ -d "$LIBFRANKA_DIR/.git" ]]; then
  git -C "$LIBFRANKA_DIR" fetch --tags --quiet
else
  git clone --quiet https://github.com/frankaemika/libfranka.git "$LIBFRANKA_DIR"
fi
git -C "$LIBFRANKA_DIR" checkout --quiet "$LIBFRANKA_VERSION"
git -C "$LIBFRANKA_DIR" submodule update --init --recursive --quiet
ok "$(grep -m1 'set(libfranka_VERSION' "$LIBFRANKA_DIR/CMakeLists.txt")"

# ---------------------------------------------------------------------------
info "[3/7] Build libfranka, install as .deb / 编译 libfranka 并安装为 .deb"

rm -rf "$LIBFRANKA_DIR/build"
mkdir -p "$LIBFRANKA_DIR/build"
pushd "$LIBFRANKA_DIR/build" > /dev/null

cmake -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTS=OFF -DBUILD_EXAMPLES=ON ..
cmake --build . -j"$(nproc)"

# Package as .deb rather than `make install` so apt can track it —
# uninstall and upgrade stay clean.
# 打包成 .deb 安装而不是 make install,这样能被 apt 追踪,卸载和升级都干净。
cpack -G DEB
sudo dpkg -i libfranka-"$LIBFRANKA_VERSION"-*.deb
popd > /dev/null

ok "Installed / 已安装: $(dpkg -l | grep libfranka | awk '{print $2, $3}')"

# ---------------------------------------------------------------------------
info "[4/7] Fetch franka_ros2 $FRANKA_ROS2_VERSION / 获取 franka_ros2"

mkdir -p "$WS/src"
if [[ -d "$WS/src/.git" ]]; then
  git -C "$WS/src" fetch --tags --quiet
else
  git clone --quiet https://github.com/frankarobotics/franka_ros2.git "$WS/src"
fi
git -C "$WS/src" checkout --quiet "$FRANKA_ROS2_VERSION"

# In this version franka_description is a separate repository.
# 这个版本里 franka_description 是独立仓库,需单独获取。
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
info "[5/7] Apply patches / 应用补丁"

# See README section 5. Re-evaluate these after upgrading franka_ros2.
# 补丁说明见 README 第 5 节。升级 franka_ros2 后需重新评估。
for patch in "$REPO_ROOT"/patches/*.patch; do
  [[ -e "$patch" ]] || { warn "patches/ is empty / 目录为空"; break; }
  name="$(basename "$patch")"
  if git -C "$WS/src" apply --check "$patch" 2>/dev/null; then
    git -C "$WS/src" apply "$patch"
    ok "Applied / 已应用 $name"
  elif git -C "$WS/src" apply --reverse --check "$patch" 2>/dev/null; then
    ok "Already applied, skipping / 已经打过,跳过: $name"
  else
    warn "Cannot apply $name — upstream may have changed, check manually"
    warn "无法应用 $name —— 上游代码可能已变更,请手动检查"
  fi
done

# ---------------------------------------------------------------------------
info "[6/7] Install ROS dependencies / 安装 ROS 依赖"

if [[ ! -d "$HOME/.ros/rosdep/sources.cache" ]]; then
  sudo rosdep init 2>/dev/null || true
  rosdep update
fi
rosdep install --from-paths "$WS/src" --ignore-src --rosdistro humble -y

# rosdep misses this one, but franka_fr3_moveit_config's launch requires it.
# rosdep 不会拉这个,但 franka_fr3_moveit_config 的 launch 必需。
sudo apt install -y ros-humble-moveit-simple-controller-manager
ok "ROS dependencies installed / ROS 依赖已安装"

# ---------------------------------------------------------------------------
info "[7/7] Build workspace / 编译工作空间"

pushd "$WS" > /dev/null
colcon build --symlink-install \
  --cmake-args -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF
popd > /dev/null

# ---------------------------------------------------------------------------
cat <<EOF

==========================================================
✅ Installation complete / 安装完成

Source the environment (add to ~/.bashrc) / 加载环境 (建议加进 ~/.bashrc):
    source /opt/ros/humble/setup.bash
    source $WS/install/setup.bash

⚠️  NEXT: configure real-time scheduling, or the arm will crash after a
    few motions. / 下一步必须配置实时调度权限,否则机械臂运动几次就会崩溃:

    bash $REPO_ROOT/scripts/setup_realtime.sh
    # then LOG OUT and back in, verify \`ulimit -r\` prints 99
    # 然后【注销重新登录】, 验证 \`ulimit -r\` 输出 99

Test the robot connection (read-only, robot will not move):
测试与真机的连接 (只读,不会让机器人运动):
    $LIBFRANKA_DIR/build/examples/echo_robot_state <ROBOT_IP>

Launch MoveIt (read README section 4 for safety notes first):
启动 MoveIt (先读 README 第 4 节的安全须知):
    ros2 launch franka_fr3_moveit_config moveit.launch.py robot_ip:=<ROBOT_IP>
==========================================================
EOF
