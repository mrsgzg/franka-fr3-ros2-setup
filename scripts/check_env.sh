#!/usr/bin/env bash
#
# 环境自检 —— 出问题时先跑这个
#
# 用法: bash scripts/check_env.sh [ROBOT_IP]
#
# 只做只读检查,不会修改任何配置,也不会让机器人运动。
#
set -uo pipefail

ROBOT_IP="${1:-}"

pass() { echo "  ✅ $*" ; }
fail() { echo "  ❌ $*" ; }
warn() { echo "  ⚠️  $*" ; }
head2() { echo -e "\n--- $* ---" ; }

echo "=========================================================="
echo " Franka FR3 + ROS 2 环境自检"
echo "=========================================================="

# ---------------------------------------------------------------------------
head2 "1. ROS 2"

if [[ -f /opt/ros/humble/setup.bash ]]; then
  # shellcheck disable=SC1091
  source /opt/ros/humble/setup.bash
  pass "ROS 2 Humble 已安装 (ROS_DISTRO=$ROS_DISTRO)"
else
  fail "未找到 ROS 2 Humble"
fi

if [[ -f "$HOME/franka_ros2_ws/install/setup.bash" ]]; then
  # shellcheck disable=SC1091
  source "$HOME/franka_ros2_ws/install/setup.bash"
  pass "franka_ros2 工作空间已编译"
else
  fail "未找到 ~/franka_ros2_ws/install/setup.bash —— 工作空间未编译?"
fi

# ---------------------------------------------------------------------------
head2 "2. 版本匹配 (最常见的故障来源)"

lf="$(dpkg -l 2>/dev/null | awk '/^ii.*libfranka/ {print $3}')"
if [[ -n "$lf" ]]; then
  pass "libfranka $lf"
else
  fail "libfranka 未通过 dpkg 安装"
fi

if [[ -d "$HOME/franka_ros2_ws/src/.git" ]]; then
  pass "franka_ros2 $(git -C "$HOME/franka_ros2_ws/src" describe --tags 2>/dev/null || echo '未知')"
fi

echo "     ↑ 这两个版本必须和机器人 System Image 匹配,见 README 第 1 节"

# ---------------------------------------------------------------------------
head2 "3. 实时调度权限 (决定会不会崩)"

rt="$(ulimit -r)"
if [[ "$rt" -gt 0 ]] 2>/dev/null; then
  pass "ulimit -r = $rt"
else
  fail "ulimit -r = $rt  ←—— 机械臂运动几次后必定崩溃!"
  echo "       修复: bash scripts/setup_realtime.sh, 然后【注销重新登录】"
fi

if id -nG | tr ' ' '\n' | grep -qx realtime; then
  pass "当前会话在 realtime 组"
else
  fail "当前会话不在 realtime 组 (配置后是否忘了重新登录?)"
fi

gov="$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo unknown)"
if [[ "$gov" == "performance" ]]; then
  pass "CPU 调频: performance"
else
  warn "CPU 调频: $gov (非必需,但重负载下建议改成 performance)"
fi

if [[ -e /sys/kernel/realtime ]]; then
  pass "PREEMPT_RT 内核 (最佳)"
else
  warn "非 RT 内核 —— 有 rtprio 权限的情况下通常够用,franka_ros2 会自动降级运行"
fi

# ---------------------------------------------------------------------------
head2 "4. 网络与机器人"

if [[ -z "$ROBOT_IP" ]]; then
  warn "未提供机器人 IP,跳过网络检查"
  echo "       用法: bash scripts/check_env.sh <ROBOT_IP>"
else
  if ping -c 2 -W 2 "$ROBOT_IP" > /dev/null 2>&1; then
    rtt="$(ping -c 5 -i 0.2 -W 1 "$ROBOT_IP" 2>/dev/null | awk -F'/' '/rtt|round-trip/ {print $5}')"
    pass "机器人可达 (平均 RTT ${rtt:-?} ms)"
  else
    fail "机器人 $ROBOT_IP 不可达"
  fi

  for p in 443 1337; do
    if timeout 3 bash -c "cat < /dev/null > /dev/tcp/$ROBOT_IP/$p" 2>/dev/null; then
      case $p in
        443)  pass "端口 443 开放 (Desk 网页界面)" ;;
        1337) pass "端口 1337 开放 (FCI)" ;;
      esac
    else
      case $p in
        443)  fail "端口 443 不通" ;;
        1337) fail "端口 1337 不通 —— Desk 里激活 FCI 了吗?" ;;
      esac
    fi
  done

  # ufw 拦截入站 UDP 是 "UDP receive: Timeout" 的头号原因
  if systemctl is-active ufw > /dev/null 2>&1; then
    if sudo -n ufw status 2>/dev/null | grep -q "$ROBOT_IP"; then
      pass "ufw 已放行 $ROBOT_IP"
    else
      warn "ufw 正在运行。FCI 需要接收机器人主动发来的 UDP 状态流。"
      echo "       若报 'UDP receive: Timeout': sudo ufw allow from $ROBOT_IP"
    fi
  else
    pass "ufw 未运行"
  fi
fi

# ---------------------------------------------------------------------------
head2 "5. 残留进程 (会导致下次启动冲突)"

leftover="$(ps -eo pid,args --no-headers 2>/dev/null \
  | grep -E "ros2_control_node|move_group|rviz2|franka_gripper" \
  | grep -v grep || true)"

if [[ -z "$leftover" ]]; then
  pass "无残留进程"
else
  fail "发现残留进程 (上次是不是用 pkill 停的?):"
  echo "$leftover" | awk '{print "       PID " $1}'
  echo "       清理: kill -TERM <PID>, 然后 ros2 daemon stop && ros2 daemon start"
fi

echo ""
echo "=========================================================="
echo " 自检结束。故障排查详见 README 第 6 节。"
echo "=========================================================="
