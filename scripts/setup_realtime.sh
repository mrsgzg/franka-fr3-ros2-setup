#!/usr/bin/env bash
#
# 配置 Franka FCI 所需的实时调度权限
#
# 这个脚本【不】更换内核。它只配置 rtprio 权限,让控制线程能使用
# SCHED_FIFO 实时调度 —— 这在通用内核上就能生效,是性价比最高的一步。
#
# 详见 README 第 3 节。
#
set -euo pipefail

info() { echo -e "\n==================== $* ====================" ; }
ok()   { echo "  ✅ $*" ; }
warn() { echo "  ⚠️  $*" ; }

# ---------------------------------------------------------------------------
info "[1/3] realtime 用户组"

sudo groupadd -f realtime
sudo usermod -aG realtime "$USER"
ok "$USER 已加入 realtime 组"

# ---------------------------------------------------------------------------
info "[2/3] rtprio 权限限制"

if grep -q "@realtime" /etc/security/limits.conf 2>/dev/null; then
  ok "limits.conf 已配置过,跳过"
else
  sudo tee -a /etc/security/limits.conf > /dev/null <<'EOF'

# Franka FCI 实时调度权限
@realtime soft rtprio 99
@realtime soft priority 99
@realtime soft memlock 102400
@realtime hard rtprio 99
@realtime hard priority 99
@realtime hard memlock 102400
EOF
  ok "已写入 /etc/security/limits.conf"
fi

# ---------------------------------------------------------------------------
info "[3/3] CPU 调频策略 (可选)"

# powersave 模式下 CPU 空闲降频,来任务时升频有几十微秒到毫秒的延迟,
# 对 1 kHz 控制环不利。不做这一步通常也能跑,但重负载下容易触发反射。
current_gov="$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo unknown)"
echo "  当前策略: $current_gov"

if [[ "$current_gov" == "performance" ]]; then
  ok "已经是 performance"
else
  read -r -p "  改为 performance 并设为开机生效? [y/N] " reply
  if [[ "$reply" =~ ^[Yy]$ ]]; then
    sudo apt install -y cpufrequtils
    echo 'GOVERNOR="performance"' | sudo tee /etc/default/cpufrequtils > /dev/null
    sudo systemctl disable ondemand 2>/dev/null || true
    sudo systemctl restart cpufrequtils 2>/dev/null || true
    echo "  当前策略: $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null)"
  else
    warn "已跳过。如果后续频繁触发 communication_constraints_violation,回来做这一步"
  fi
fi

# ---------------------------------------------------------------------------
cat <<'EOF'

==========================================================
✅ 配置完成

⚠️  必须注销后重新登录（或重启）才会生效！
    用户组权限只对新建的登录会话生效,在当前终端里改不了。

重新登录后验证:
    ulimit -r        # 必须输出 99, 不能是 0

这是整件事最关键的单一指标。它是 0 就一定会崩。

启动 franka_ros2 后, 可以进一步确认实时调度真的生效:
    pid=$(pgrep -f ros2_control_node | head -1)
    ps -eLo pid,tid,cls,rtprio,comm --no-headers | awk -v p="$pid" '$1==p && $4!="-"'
    # 应看到 cls=FF (SCHED_FIFO) 和非零 rtprio
==========================================================
EOF
