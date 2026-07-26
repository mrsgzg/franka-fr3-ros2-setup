# Franka Research 3 + ROS 2 Humble 配置指南

> **曼彻斯特大学 计算机科学系**（University of Manchester, Department of Computer Science）
> Franka Panda 实验室，1.20 房间

[English](README.md) | **简体中文**

在 **Ubuntu 22.04 / x86_64** 上，用 **ROS 2 Humble + MoveIt** 控制 **Franka Research 3 (FR3)** 真机的完整配置流程。

这份文档记录的是一套**实际跑通过的配置** —— 包含版本匹配关系的推导过程、两个必须打的上游代码补丁，以及实时调度配置。全部内容都在 **1.20 房间的这台机器人上**验证过。

写这份文档的目的是让新加入实验室的人能从一台裸装的 Ubuntu 一路走到机械臂动起来，不用把同样的坑再踩一遍。内容对任何 FR3 用户都通用，但**文中的具体版本号是 1.20 房间那台机器人的** —— 照抄前请先按[第 1 节](#1-先确认版本匹配)核对你自己的硬件。

> ⚠️ **版本匹配是这件事里最容易翻车的地方。** libfranka 的版本由机器人固件（System Image）唯一决定，装错版本会直接被机器人拒绝连接。请务必先读[第 1 节](#1-先确认版本匹配)。

---

## 目录

- [0. 适用范围](#0-适用范围)
- [1. 先确认版本匹配](#1-先确认版本匹配)
- [2. 安装](#2-安装)
- [3. 实时调度配置](#3-实时调度配置)
- [4. 运行 MoveIt 控制真机](#4-运行-moveit-控制真机)
- [5. 两个上游补丁的说明](#5-两个上游补丁的说明)
- [6. 故障排查](#6-故障排查)
- [7. 架构建议：推理机与控制机分离](#7-架构建议推理机与控制机分离)

---

## 0. 适用范围

**本文档验证过的环境：**

| 项目 | 版本 |
|---|---|
| 操作系统 | Ubuntu 22.04.5 LTS (Jammy), x86_64 |
| ROS 2 | Humble Hawksbill |
| 机器人 | Franka Research 3 (FR3) |
| **机器人 System Image** | **5.6.0** |
| libfranka | 0.13.3 |
| franka_ros2 | v0.1.15 |
| franka_description | 0.3.0 |
| 内核 | 通用内核（**非** PREEMPT_RT）+ rtprio 实时调度权限 |

**如果你的 System Image 不是 5.6.0，不要直接照抄版本号** —— 按[第 1 节](#1-先确认版本匹配)重新推导。

**不适用于：** Franka Emika Panda (FER)。那是另一款已停产的机器人，只能用 libfranka < 0.10，新版 franka_ros2 完全不支持。"Panda" 和 "Research 3" 是两款不同的机器人，别被混用的叫法误导。

---

## 1. 先确认版本匹配

### 1.1 查你的 System Image 版本

浏览器打开机器人的 Desk 界面 `https://<ROBOT_IP>`，进 `Settings → System`，记下 System Image 版本号。

### 1.2 查对应的 libfranka 版本

对照 [FR3 Compatibility Matrix](https://franka.de/fr3-compatibility-matrix)：

| System Image | libfranka | Robot/Gripper Server |
|---|---|---|
| ≥ 5.9.0 | ≥ 0.18.0 | 10/3 |
| ≥ 5.7.2, < 5.9.0 | ≥ 0.15.0, < 0.18.0 | 9/3 |
| ≥ 5.7.0, < 5.7.2 | ≥ 0.14.1, < 0.15.0 | 8/3 |
| **≥ 5.5.0, < 5.7.0** | **≥ 0.13.3, < 0.14.1** | **7/3** ← 本文档所在区间 |
| ≥ 5.2.0, < 5.5.0 | ≥ 0.10.0, < 0.13.3 | 6/3 |

### 1.3 查对应的 franka_ros2 版本

**这一步官方矩阵不可靠，必须自己查 CHANGELOG。**

矩阵声称 System Image 5.5.0–5.7.0 支持 franka_ros2 ≤ 2.0.0，但实际查 `franka_ros2` 仓库的 `CHANGELOG.rst`：

```
v2.0.0  → 要求 libfranka ≥ 0.15.0   ← 而 0.15.0 需要 System Image ≥ 5.7.2，矛盾
v1.0.0  → 要求 libfranka ≥ 0.15.0   ← 同样矛盾
v0.1.15 → 要求 libfranka ≥ 0.13.2   ← ✅ 这个才真正匹配 5.6.0
```

自己查的方法：

```bash
git clone https://github.com/frankarobotics/franka_ros2.git
cd franka_ros2
# 逐个 tag 查它声明的 libfranka 要求
for t in $(git tag | sort -V); do
  echo "--- $t"
  git show $t:CHANGELOG.rst 2>/dev/null | grep -m1 -i "requires libfranka"
done
```

选出**声明要求落在你 libfranka 区间内**的最新 tag。

> 💡 **交叉验证的价值**：本文档的版本组合是先从一台已经能跑真机的机器上逆推出来的（`dpkg -l | grep libfranka`），再用官方矩阵和 CHANGELOG 双重确认。如果实验室里已经有能用的机器，**直接抄它的版本比查任何文档都可靠**。

---

## 2. 安装

### 2.1 安装 ROS 2 Humble

```bash
sudo apt install -y software-properties-common curl
sudo add-apt-repository -y universe
sudo curl -sSL https://raw.githubusercontent.com/ros/rosdistro/master/ros.key \
  -o /usr/share/keyrings/ros-archive-keyring.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/ros-archive-keyring.gpg] http://packages.ros.org/ros2/ubuntu jammy main" \
  | sudo tee /etc/apt/sources.list.d/ros2.list

sudo apt update
sudo apt install -y ros-humble-desktop ros-dev-tools
echo "source /opt/ros/humble/setup.bash" >> ~/.bashrc
source /opt/ros/humble/setup.bash

sudo rosdep init 2>/dev/null || true
rosdep update
```

验证：`printenv ROS_DISTRO` 应输出 `humble`。（注意 `ros2 --version` **不是**有效命令。）

### 2.2 安装 libfranka + franka_ros2

```bash
git clone https://github.com/mrsgzg/franka-fr3-ros2-setup.git
cd franka-fr3-ros2-setup
bash scripts/install.sh
```

脚本会依次完成：

1. 安装系统依赖（`libpoco-dev` 等）
2. Clone libfranka 并 checkout 到 `0.13.3`（含子模块）
3. 编译 libfranka → 打包成 `.deb` → `dpkg -i` 安装到 `/usr/lib/`
4. Clone franka_ros2 并 checkout 到 `v0.1.15`、franka_description 到 `0.3.0`
5. **应用 `patches/` 下的两个补丁**（见[第 5 节](#5-两个上游补丁的说明)）
6. `rosdep install` 装 ROS 依赖
7. `colcon build`

如果你的版本区间和本文档不同，改脚本开头的三个变量：

```bash
LIBFRANKA_VERSION=0.13.3
FRANKA_ROS2_VERSION=v0.1.15
FRANKA_DESCRIPTION_VERSION=0.3.0
```

### 2.3 加载环境

```bash
echo "source ~/franka_ros2_ws/install/setup.bash" >> ~/.bashrc
source ~/franka_ros2_ws/install/setup.bash
```

---

## 3. 实时调度配置

**这一步不能跳过。** 跳过的后果是：机械臂能动几次，然后必定崩溃，报 `communication_constraints_violation`。

### 3.1 两个概念要分清

最容易混淆的地方：

| | 是什么 | 需要换内核吗 | 作用 |
|---|---|---|---|
| **rtprio 权限** | 允许进程使用 `SCHED_FIFO` 实时调度 | ❌ **不需要** | 控制线程不被普通进程抢占 |
| **PREEMPT_RT 内核** | 内核本身几乎全可抢占 | ✅ 需要 | 把最坏延迟从毫秒级压到微秒级 |

**先做便宜的那一半（rtprio），大多数情况下就够用了。** 本文档验证的配置就没有装 PREEMPT_RT 内核。

### 3.2 配置

```bash
bash scripts/setup_realtime.sh
```

或手动：

```bash
sudo groupadd -f realtime
sudo usermod -aG realtime $USER
sudo tee -a /etc/security/limits.conf > /dev/null <<'EOF'
@realtime soft rtprio 99
@realtime soft priority 99
@realtime soft memlock 102400
@realtime hard rtprio 99
@realtime hard priority 99
@realtime hard memlock 102400
EOF
```

### 3.3 必须重新登录

组权限**只对新建的登录会话生效**，在当前终端里改不了。注销重新登录（或重启）后验证：

```bash
ulimit -r     # 必须输出 99，不能是 0
```

**`ulimit -r` 是这整件事最关键的单一指标。** 它是 0 就一定会崩。

### 3.4 验证实时调度真的生效

启动 franka_ros2 后：

```bash
pid=$(pgrep -f ros2_control_node | head -1)
ps -eLo pid,tid,cls,rtprio,comm --no-headers | awk -v p="$pid" '$1==p && $4!="-"'
```

应该看到 `cls=FF`（`SCHED_FIFO`）和非零的 rtprio。

### 3.5 可选：CPU 调频

`powersave` 模式下 CPU 空闲时降频，来任务时升频需要几十微秒到毫秒，对 1 kHz 控制环不利：

```bash
sudo apt install -y cpufrequtils
echo 'GOVERNOR="performance"' | sudo tee /etc/default/cpufrequtils
sudo systemctl disable ondemand
sudo systemctl restart cpufrequtils
```

本文档验证的配置**没有做这一步也能稳定运行**。但如果这台机器还要跑 GPU 推理、大规模编译等重负载，建议做掉。

---

## 4. 运行 MoveIt 控制真机

### 4.1 Desk 界面准备

打开 `https://<ROBOT_IP>`，确认：

| 项目 | 要求 |
|---|---|
| 急停 | 红色蘑菇头**未按下** |
| 关节解锁 | 抱闸已释放（侧边栏锁图标） |
| **FCI 已激活** | 菜单 → `Activate FCI`，激活后指示灯变**蓝色** |
| 无其他程序占用 | Desk 里没有正在运行的 Task |

指示灯不是蓝色就一定连不上。**同一时刻只能有一个 FCI 客户端。**

### 4.2 先跑假硬件验证链路

强烈建议第一次先这样跑，零风险，能提前暴露配置问题：

```bash
ros2 launch franka_fr3_moveit_config moveit.launch.py \
  robot_ip:=dont-care use_fake_hardware:=true
```

RViz 里能拖动交互标记、`Plan` 出轨迹动画，就说明 MoveIt 栈正常。

### 4.3 连真机

```bash
ros2 launch franka_fr3_moveit_config moveit.launch.py robot_ip:=<ROBOT_IP>
```

**启动成功的判断标准：RViz 里的机械臂姿态和真机当前姿态一致。** 如果模型是伸直的默认姿态而真机是弯的，说明没连上真机。

会看到这条警告，是**预期的**，不用管：

```
[WARN] You are not using a real-time kernel. Using a real-time kernel is strongly recommended!
```

franka_ros2 检测到没有 RT 内核会自动降级到 `RealtimeConfig::kIgnore`，照常运行。

### 4.4 在 RViz 里操作

1. 左侧 **MotionPlanning** → `Planning` 标签页
2. **`Velocity Scaling` 和 `Acceleration Scaling` 调到 0.1**（第一次务必）
3. 拖动末端的橙色交互标记到目标位置（此时真机不动）
4. 点 **Plan** —— 播放规划轨迹动画，真机仍不动
5. 确认路径安全后点 **Execute** —— 真机开始运动

> `Plan` 和 `Execute` 分开是你的安全缓冲。永远先 Plan 看动画确认不撞东西，再 Execute。
>
> 最安全的第一次测试：`Planning` 页的预设姿态下拉框选 `ready`，然后 Plan & Execute。

**停止：在启动 launch 的终端按 `Ctrl+C`。不要用 `pkill`** —— 见[第 6 节](#6-故障排查)。

---

## 5. 两个上游补丁的说明

`franka_ros2 v0.1.15` 在当前的 ROS 2 Humble 软件包版本下有两个问题，`scripts/install.sh` 会自动应用 `patches/` 下的补丁修复。**升级 franka_ros2 后补丁会失效，需要重新评估。**

### 补丁 1：`franka_semantic_components` 缺少 `controller_interface` 依赖

**现象**：编译失败

```
fatal error: controller_interface/helpers.hpp: No such file or directory
fatal error: semantic_components/semantic_component_interface.hpp: No such file or directory
```

**原因**：该包的 `CMakeLists.txt` 里 `THIS_PACKAGE_INCLUDE_DEPENDS` 只列了 `hardware_interface`，没有 `controller_interface`，但源码用了后者的头文件。v0.1.15 发布于 2024-06，当时 `hardware_interface` 会把 `controller_interface` 的 include 路径传递导出，所以能编过。较新的 `ros2_control`（本文档环境为 2.54.0）取消了这个传递性导出，问题就暴露了。

**修复**：在 `CMakeLists.txt` 的 `THIS_PACKAGE_INCLUDE_DEPENDS` 和 `package.xml` 中显式声明 `controller_interface`。

### 补丁 2：`franka_hardware` 未捕获 libfranka 异常，导致全系统崩溃

**现象**：机械臂运动几次后，整个 launch 突然全部退出

```
terminate called after throwing an instance of 'franka::ControlException'
  what():  libfranka: Move command aborted: motion aborted by reflex!
           ["communication_constraints_violation"]
Aborted (Signal sent by tkill())
[ERROR] [ros2_control_node-4]: process has died, exit code -6
[INFO] [launch]: process[ros2_control_node-4] was required: shutting down launched system
```

**原因**：`FrankaHardwareInterface::read()` 和 `write()` 直接调用 libfranka，没有 try/catch。机器人触发反射（一种**可恢复**的安全停机）时抛出 `franka::ControlException`，异常一路穿透到 `ros2_control_node` 主循环，无人捕获 → `std::terminate()` → `abort()`。launch 判定必需进程退出，把 RViz、MoveIt 全部关闭。

**修复**：把两处 libfranka 调用包进 `try/catch (const franka::Exception&)`，记录日志并返回 `hardware_interface::return_type::ERROR`。

**修复后的行为**：反射发生时打印

```
[ERROR] [FrankaHardwareInterface]: Robot read failed: libfranka: ... communication_constraints_violation
```

硬件组件转入 `unconfigured`，控制器停用，但 **RViz / MoveIt / launch 全部存活**。

> ⚠️ **已知不足**：v0.1.15 没有暴露 error recovery 服务（`/service_server` 节点为空），所以补丁只能防止崩溃，无法自动恢复。硬件变成 `unconfigured` 后控制器仍是 `active`，会持续刷错误日志。目前的恢复方式是 `Ctrl+C` 重启整个 launch。较新版本的 franka_ros2 有 `/service_server/error_recovery` 服务。

---

## 6. 故障排查

| 现象 | 原因与解决 |
|---|---|
| `libfranka: UDP receive: Timeout` | **本机防火墙拦截了机器人回传的 UDP**。FCI 是 TCP 1337 建连后由机器人主动发 UDP 状态流，ufw 默认拒绝入站。<br/>`sudo ufw allow from <ROBOT_IP>` |
| `Incompatible library version` | libfranka 版本和 System Image 不匹配，回到[第 1 节](#1-先确认版本匹配) |
| `connection refused` / `Invalid operation` | Desk 占着控制权，或已有另一个 FCI 客户端连着。同一时刻只能有一个 |
| 运动几次后整个系统退出 | 没打[补丁 2](#补丁-2franka_hardware-未捕获-libfranka-异常导致全系统崩溃) |
| 频繁 `communication_constraints_violation` | 检查 `ulimit -r`，必须是 99 不是 0。见[第 3 节](#3-实时调度配置) |
| 编译报 `controller_interface/helpers.hpp` 找不到 | 没打[补丁 1](#补丁-1franka_semantic_components-缺少-controller_interface-依赖) |
| RViz 里模型姿态和真机不一致 | 实际跑在假硬件模式，检查是否误加了 `use_fake_hardware:=true` |
| `apt update` 报 `cdrom://... does not have a Release file` | 安装介质残留在源列表。`sudo sed -i 's\|^deb cdrom:\|# deb cdrom:\|' /etc/apt/sources.list` |
| `ros2 node list` 显示已经杀掉的节点 | ROS 2 daemon 发现缓存残留。`ros2 daemon stop && ros2 daemon start` |

### 关于停止 launch：不要用 `pkill`

`pkill -f moveit.launch.py` 只杀 launch 父进程，**所有子节点会变成孤儿进程继续运行**，占着 DDS 话题和节点名，导致下次启动冲突。

而且 `franka_gripper` 的假硬件节点是 Python 脚本，进程名显示为 `python3`，按节点名匹配根本抓不到。

**正确做法：在运行 launch 的终端按 `Ctrl+C`**，launch 系统会正确地向所有子进程转发信号。

如果已经产生了孤儿进程：

```bash
# 先按 PID 精确定位，不要用模式匹配（会误杀自己的 shell）
ps -eo pid,etime,args --no-headers | grep -E "ros2_control_node|move_group|rviz2|franka_gripper" | grep -v grep
kill -TERM <PID>...
ros2 daemon stop && ros2 daemon start    # 清理发现缓存
```

---

## 7. 架构建议：推理机与控制机分离

如果你要做基于学习的控制（RL 策略、VLA 模型等），推荐把**策略推理**和**实时控制**放在两台机器上：

```
┌──────────────────────┐          ┌─────────────────────┐        ┌────────┐
│  GPU 工作站           │  局域网   │  实时控制机          │  有线   │  FR3   │
│  策略推理 / 规划 / 仿真 │ 30-100Hz │  RT 内核 + libfranka │ 1 kHz  │        │
└──────────────────────┘  ──────>  └─────────────────────┘ ─────> └────────┘
```

**为什么这样分：**

- **FCI 必须走有线以太网。** WiFi 的抖动和丢包做不了 1 kHz 闭环，没有变通余地
- GPU 推理会造成 CPU 调度延迟尖峰，和 1 kHz 控制环放同一台机器互相干扰
- PREEMPT_RT 内核和 NVIDIA 闭源驱动经常冲突（DKMS 模块编译失败），分开就没这个矛盾
- Jetson 系列（AGX Orin 等）出厂就带 `-rt` 实时内核，天然适合做控制机

**跨机通信方案：**

| 方案 | 说明 |
|---|---|
| **纯 socket / ZeroMQ** | 链路上不涉及 ROS，最简单。控制机跑 [panda-py](https://github.com/JeanElsner/panda-py)（Python 直接绑定 libfranka，内部跑 1 kHz 环），推理机低频发目标位姿。适合 RL 策略部署 |
| **两边都用 ROS 2** | DDS 自动发现，最干净。但要求两台机器 ROS 版本一致 —— 如果控制机是 Ubuntu 20.04 只能跑 ROS 1，需要在容器里跑 ROS 2 Humble |
| **ros1_bridge** | ROS 1 Noetic ↔ ROS 2 Humble 跨 Ubuntu 版本，需要一台同时装两套 ROS 的机器，**不推荐** |

**网段冲突提醒**：给控制机配机器人网络时，不要用和实验室 WiFi 相同的网段（比如两边都是 `192.168.1.0/24`），否则路由表冲突会导致控制机失联。建议机器人侧用 Franka 默认的 `172.16.0.0/24`。

---

## 参考资料

- [Franka FCI 官方文档](https://frankarobotics.github.io/docs/)
- [FR3 Compatibility Matrix](https://franka.de/fr3-compatibility-matrix)
- [franka_ros2 (GitHub)](https://github.com/frankarobotics/franka_ros2)
- [libfranka (GitHub)](https://github.com/frankarobotics/libfranka)
- [ROS 2 Humble 文档](https://docs.ros.org/en/humble/)
- [实时内核设置（如需 PREEMPT_RT）](https://frankarobotics.github.io/docs/libfranka/docs/real_time_kernel.html)

## 关于

本文档为**曼彻斯特大学计算机科学系 1.20 房间**的 Franka Research 3 维护。

欢迎实验室成员补充修正 —— 如果你遇到了[第 6 节](#6-故障排查)没有涵盖的问题，解决之后请加进去。故障排查那张表是这份文档里最有价值的部分，因为每一行都是有人花了半天时间换来的。

## 许可

本仓库仅包含文档、安装脚本和补丁文件，不含上游源码。libfranka 与 franka_ros2 由 Franka Robotics 以 Apache-2.0 授权，安装脚本会从官方仓库获取。
