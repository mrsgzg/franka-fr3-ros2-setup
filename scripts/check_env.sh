#!/usr/bin/env bash
#
# Environment self-check — run this first when something breaks
# 环境自检 —— 出问题时先跑这个
#
# University of Manchester, Department of Computer Science
# Franka Panda Lab, Room 1.20
#
# Usage / 用法: bash scripts/check_env.sh [ROBOT_IP]
#
# Read-only. Changes nothing, and will not make the robot move.
# 只做只读检查,不会修改任何配置,也不会让机器人运动。
#
set -uo pipefail

ROBOT_IP="${1:-}"

pass()  { echo "  ✅ $*" ; }
fail()  { echo "  ❌ $*" ; }
warn()  { echo "  ⚠️  $*" ; }
head2() { echo -e "\n--- $* ---" ; }

echo "=========================================================="
echo " Franka FR3 + ROS 2 environment check / 环境自检"
echo "=========================================================="

# ---------------------------------------------------------------------------
head2 "1. ROS 2"

if [[ -f /opt/ros/humble/setup.bash ]]; then
  # shellcheck disable=SC1091
  source /opt/ros/humble/setup.bash
  pass "ROS 2 Humble installed / 已安装 (ROS_DISTRO=$ROS_DISTRO)"
else
  fail "ROS 2 Humble not found / 未找到"
fi

if [[ -f "$HOME/franka_ros2_ws/install/setup.bash" ]]; then
  # shellcheck disable=SC1091
  source "$HOME/franka_ros2_ws/install/setup.bash"
  pass "franka_ros2 workspace built / 工作空间已编译"
else
  fail "~/franka_ros2_ws/install/setup.bash missing — workspace not built? / 工作空间未编译?"
fi

# ---------------------------------------------------------------------------
head2 "2. Version match (most common failure) / 版本匹配 (最常见的故障来源)"

lf="$(dpkg -l 2>/dev/null | awk '/^ii.*libfranka/ {print $3}')"
if [[ -n "$lf" ]]; then
  pass "libfranka $lf"
else
  fail "libfranka not installed via dpkg / 未通过 dpkg 安装"
fi

if [[ -d "$HOME/franka_ros2_ws/src/.git" ]]; then
  pass "franka_ros2 $(git -C "$HOME/franka_ros2_ws/src" describe --tags 2>/dev/null || echo unknown)"
fi

echo "     ↑ These must match your robot's System Image — see README section 1"
echo "       这两个版本必须和机器人 System Image 匹配,见 README 第 1 节"

# ---------------------------------------------------------------------------
head2 "3. Real-time scheduling (decides whether you crash) / 实时调度权限 (决定会不会崩)"

rt="$(ulimit -r)"
if [[ "$rt" -gt 0 ]] 2>/dev/null; then
  pass "ulimit -r = $rt"
else
  fail "ulimit -r = $rt  ←—— the arm WILL crash after a few motions!"
  echo "       ←—— 机械臂运动几次后必定崩溃!"
  echo "       Fix / 修复: bash scripts/setup_realtime.sh, then LOG OUT and back in"
fi

if id -nG | tr ' ' '\n' | grep -qx realtime; then
  pass "Session is in realtime group / 当前会话在 realtime 组"
else
  fail "Session not in realtime group — did you forget to log out and back in?"
  echo "       当前会话不在 realtime 组 (配置后是否忘了重新登录?)"
fi

gov="$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo unknown)"
if [[ "$gov" == "performance" ]]; then
  pass "CPU governor / 调频: performance"
else
  warn "CPU governor / 调频: $gov (optional, but recommended under heavy load / 重负载下建议改)"
fi

if [[ -e /sys/kernel/realtime ]]; then
  pass "PREEMPT_RT kernel / 内核 (best case / 最佳)"
else
  warn "Generic kernel — usually fine with rtprio; franka_ros2 auto-degrades"
  echo "       非 RT 内核 —— 有 rtprio 权限的情况下通常够用,franka_ros2 会自动降级运行"
fi

# ---------------------------------------------------------------------------
head2 "4. Network and robot / 网络与机器人"

if [[ -z "$ROBOT_IP" ]]; then
  warn "No robot IP given, skipping network checks / 未提供机器人 IP,跳过网络检查"
  echo "       Usage / 用法: bash scripts/check_env.sh <ROBOT_IP>"
else
  if ping -c 2 -W 2 "$ROBOT_IP" > /dev/null 2>&1; then
    rtt="$(ping -c 5 -i 0.2 -W 1 "$ROBOT_IP" 2>/dev/null | awk -F'/' '/rtt|round-trip/ {print $5}')"
    pass "Robot reachable / 机器人可达 (avg RTT ${rtt:-?} ms)"
  else
    fail "Robot $ROBOT_IP unreachable / 不可达"
  fi

  for p in 443 1337; do
    if timeout 3 bash -c "cat < /dev/null > /dev/tcp/$ROBOT_IP/$p" 2>/dev/null; then
      case $p in
        443)  pass "Port 443 open (Desk web UI / Desk 网页界面)" ;;
        1337) pass "Port 1337 open (FCI)" ;;
      esac
    else
      case $p in
        443)  fail "Port 443 closed / 不通" ;;
        1337) fail "Port 1337 closed — did you activate FCI in Desk? / Desk 里激活 FCI 了吗?" ;;
      esac
    fi
  done

  # ufw blocking inbound UDP is the #1 cause of "UDP receive: Timeout"
  # ufw 拦截入站 UDP 是 "UDP receive: Timeout" 的头号原因
  if systemctl is-active ufw > /dev/null 2>&1; then
    if sudo -n ufw status 2>/dev/null | grep -q "$ROBOT_IP"; then
      pass "ufw allows $ROBOT_IP / 已放行"
    else
      warn "ufw is active. FCI needs to receive the robot's inbound UDP state stream."
      echo "       ufw 正在运行。FCI 需要接收机器人主动发来的 UDP 状态流。"
      echo "       If you see 'UDP receive: Timeout' / 若报此错误:"
      echo "         sudo ufw allow from $ROBOT_IP"
    fi
  else
    pass "ufw not running / 未运行"
  fi
fi

# ---------------------------------------------------------------------------
head2 "5. Leftover processes (break the next launch) / 残留进程 (会导致下次启动冲突)"

leftover="$(ps -eo pid,args --no-headers 2>/dev/null \
  | grep -E "ros2_control_node|move_group|rviz2|franka_gripper" \
  | grep -v grep || true)"

if [[ -z "$leftover" ]]; then
  pass "No leftover processes / 无残留进程"
else
  fail "Orphaned processes found (did you stop the launch with pkill?)"
  echo "       发现残留进程 (上次是不是用 pkill 停的?):"
  echo "$leftover" | awk '{print "       PID " $1}'
  echo "       Clean up / 清理: kill -TERM <PID>, then / 然后 ros2 daemon stop && ros2 daemon start"
fi

echo ""
echo "=========================================================="
echo " Done. See README section 6 for troubleshooting."
echo " 自检结束。故障排查详见 README 第 6 节。"
echo "=========================================================="
