# Franka Research 3 + ROS 2 Humble Setup Guide

> **University of Manchester — Department of Computer Science**
> Franka Panda Lab, Room 1.20

**English** | [简体中文](README.zh-CN.md)

A complete, working setup for controlling a **Franka Research 3 (FR3)** with **ROS 2 Humble + MoveIt** on **Ubuntu 22.04 / x86_64**.

This documents a configuration that has been **verified on the robot in Room 1.20** — including how the version compatibility chain was derived, two upstream patches you must apply, and the real-time scheduling setup.

Written so that anyone joining the lab can get from a bare Ubuntu install to a moving arm without rediscovering the same pitfalls. The material is general enough to be useful to any FR3 user, but the specific version numbers here are those of the Room 1.20 robot — check [Section 1](#1-determine-your-version-chain) against your own hardware before copying them.

> ⚠️ **Version matching is where this goes wrong most often.** The libfranka version is uniquely determined by your robot's firmware (System Image). Install the wrong one and the robot will simply refuse to connect. Start with [Section 1](#1-determine-your-version-chain).

---

## Contents

- [0. Scope](#0-scope)
- [1. Determine your version chain](#1-determine-your-version-chain)
- [2. Installation](#2-installation)
- [3. Real-time scheduling](#3-real-time-scheduling)
- [4. Running MoveIt on the real robot](#4-running-moveit-on-the-real-robot)
- [5. The two upstream patches](#5-the-two-upstream-patches)
- [6. Troubleshooting](#6-troubleshooting)
- [7. Architecture: separating inference from control](#7-architecture-separating-inference-from-control)

---

## 0. Scope

**Verified environment:**

| Component | Version |
|---|---|
| OS | Ubuntu 22.04.5 LTS (Jammy), x86_64 |
| ROS 2 | Humble Hawksbill |
| Robot | Franka Research 3 (FR3) |
| **Robot System Image** | **5.6.0** |
| libfranka | 0.13.3 |
| franka_ros2 | v0.1.15 |
| franka_description | 0.3.0 |
| Kernel | Generic kernel (**not** PREEMPT_RT) + rtprio permissions |

**If your System Image is not 5.6.0, do not copy these version numbers.** Re-derive them using [Section 1](#1-determine-your-version-chain).

**Not applicable to:** Franka Emika Panda (FER). That is a different, discontinued robot requiring libfranka < 0.10, unsupported by modern franka_ros2. "Panda" and "Research 3" are distinct products — don't let the interchangeable naming mislead you.

---

## 1. Determine your version chain

### 1.1 Find your System Image version

Open the robot's Desk interface at `https://<ROBOT_IP>` and go to `Settings → System`. Note the System Image version.

### 1.2 Find the matching libfranka version

From the [FR3 Compatibility Matrix](https://franka.de/fr3-compatibility-matrix):

| System Image | libfranka | Robot/Gripper Server |
|---|---|---|
| ≥ 5.9.0 | ≥ 0.18.0 | 10/3 |
| ≥ 5.7.2, < 5.9.0 | ≥ 0.15.0, < 0.18.0 | 9/3 |
| ≥ 5.7.0, < 5.7.2 | ≥ 0.14.1, < 0.15.0 | 8/3 |
| **≥ 5.5.0, < 5.7.0** | **≥ 0.13.3, < 0.14.1** | **7/3** ← this guide |
| ≥ 5.2.0, < 5.5.0 | ≥ 0.10.0, < 0.13.3 | 6/3 |

### 1.3 Find the matching franka_ros2 version

**The official matrix is unreliable here. Check the CHANGELOG yourself.**

The matrix claims System Image 5.5.0–5.7.0 supports franka_ros2 up to v2.0.0. But reading `CHANGELOG.rst` in the `franka_ros2` repository:

```
v2.0.0  → requires libfranka >= 0.15.0   ← but 0.15.0 needs System Image >= 5.7.2. Contradiction.
v1.0.0  → requires libfranka >= 0.15.0   ← same contradiction
v0.1.15 → requires libfranka >= 0.13.2   ← ✅ this is the one that actually matches 5.6.0
```

How to check for yourself:

```bash
git clone https://github.com/frankarobotics/franka_ros2.git
cd franka_ros2
# Print the libfranka requirement declared by each tag
for t in $(git tag | sort -V); do
  echo "--- $t"
  git show $t:CHANGELOG.rst 2>/dev/null | grep -m1 -i "requires libfranka"
done
```

Pick the newest tag whose declared requirement falls inside your libfranka range.

> 💡 **Why cross-validation matters:** this guide's version chain was first reverse-engineered from a machine already controlling the robot successfully (`dpkg -l | grep libfranka`), then confirmed against both the compatibility matrix and the CHANGELOG. **If your lab already has a working machine, copying its versions beats any documentation.**

---

## 2. Installation

### 2.1 Install ROS 2 Humble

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

Verify with `printenv ROS_DISTRO` — it should print `humble`. (Note that `ros2 --version` is **not** a valid command.)

### 2.2 Install libfranka + franka_ros2

```bash
git clone https://github.com/mrsgzg/franka-fr3-ros2-setup.git
cd franka-fr3-ros2-setup
bash scripts/install.sh
```

The script will:

1. Install system dependencies (`libpoco-dev`, etc.)
2. Clone libfranka and check out `0.13.3` (with submodules)
3. Build libfranka → package as `.deb` → install via `dpkg -i` into `/usr/lib/`
4. Clone franka_ros2 at `v0.1.15` and franka_description at `0.3.0`
5. **Apply the two patches in `patches/`** (see [Section 5](#5-the-two-upstream-patches))
6. Run `rosdep install`
7. Run `colcon build`

If your version range differs, edit the three variables at the top of the script:

```bash
LIBFRANKA_VERSION=0.13.3
FRANKA_ROS2_VERSION=v0.1.15
FRANKA_DESCRIPTION_VERSION=0.3.0
```

### 2.3 Source the environment

```bash
echo "source ~/franka_ros2_ws/install/setup.bash" >> ~/.bashrc
source ~/franka_ros2_ws/install/setup.bash
```

---

## 3. Real-time scheduling

**Do not skip this.** Without it the arm will execute a few motions and then reliably crash with `communication_constraints_violation`.

### 3.1 Two distinct concepts

The most common source of confusion:

| | What it is | Kernel swap needed? | Effect |
|---|---|---|---|
| **rtprio permission** | Allows a process to use `SCHED_FIFO` real-time scheduling | ❌ **No** | Control thread can't be preempted by ordinary processes |
| **PREEMPT_RT kernel** | Makes the kernel itself almost fully preemptible | ✅ Yes | Cuts worst-case latency from milliseconds to microseconds |

**Do the cheap half (rtprio) first — it is usually enough.** The configuration verified in this guide runs on a generic kernel with no PREEMPT_RT.

### 3.2 Configure

```bash
bash scripts/setup_realtime.sh
```

Or manually:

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

### 3.3 You must log out and back in

Group membership **only applies to newly created login sessions** — it cannot take effect in your current terminal. After logging back in (or rebooting):

```bash
ulimit -r     # must print 99, not 0
```

**`ulimit -r` is the single most important indicator here.** If it is 0, you will crash.

### 3.4 Verify real-time scheduling is actually active

After launching franka_ros2:

```bash
pid=$(pgrep -f ros2_control_node | head -1)
ps -eLo pid,tid,cls,rtprio,comm --no-headers | awk -v p="$pid" '$1==p && $4!="-"'
```

You should see `cls=FF` (`SCHED_FIFO`) with a non-zero rtprio.

### 3.5 Optional: CPU governor

Under `powersave` the CPU downclocks when idle and takes tens of microseconds to milliseconds to ramp up — bad for a 1 kHz loop:

```bash
sudo apt install -y cpufrequtils
echo 'GOVERNOR="performance"' | sudo tee /etc/default/cpufrequtils
sudo systemctl disable ondemand
sudo systemctl restart cpufrequtils
```

The configuration verified here runs stably **without** this step. But do it if the machine also runs GPU inference, large builds, or other heavy loads.

---

## 4. Running MoveIt on the real robot

### 4.1 Desk preparation

Open `https://<ROBOT_IP>` and confirm:

| Item | Requirement |
|---|---|
| Emergency stop | Red mushroom button **not pressed** |
| Joints unlocked | Brakes released (lock icon in the sidebar) |
| **FCI activated** | Menu → `Activate FCI`; the status light turns **blue** |
| No other client | No Task running in Desk |

If the light is not blue, you will not connect. **Only one FCI client may be connected at a time.**

### 4.2 Validate the stack with fake hardware first

Strongly recommended for a first run — zero risk, and it surfaces configuration problems early:

```bash
ros2 launch franka_fr3_moveit_config moveit.launch.py \
  robot_ip:=dont-care use_fake_hardware:=true
```

If you can drag the interactive marker and `Plan` produces a trajectory animation in RViz, the MoveIt stack is working.

### 4.3 Connect to the real robot

```bash
ros2 launch franka_fr3_moveit_config moveit.launch.py robot_ip:=<ROBOT_IP>
```

**How to tell it worked: the arm pose in RViz matches the real robot's current pose.** If the model shows a straight default pose while the real arm is bent, you are not connected to the robot.

You will see this warning. It is **expected** — ignore it:

```
[WARN] You are not using a real-time kernel. Using a real-time kernel is strongly recommended!
```

franka_ros2 detects the absence of an RT kernel and automatically falls back to `RealtimeConfig::kIgnore`, then runs normally.

### 4.4 Operating in RViz

1. Left panel → **MotionPlanning** → `Planning` tab
2. **Set `Velocity Scaling` and `Acceleration Scaling` to 0.1** (essential on a first run)
3. Drag the orange interactive marker to a target pose (the real robot does not move yet)
4. Click **Plan** — an animation of the planned trajectory plays; the robot still does not move
5. Once the path looks safe, click **Execute** — the real robot moves

> Keeping `Plan` and `Execute` separate is your safety buffer. Always Plan and watch the animation before executing.
>
> Safest first test: pick the `ready` preset from the dropdown in the `Planning` tab, then Plan & Execute.

**To stop: press `Ctrl+C` in the terminal running the launch. Do not use `pkill`** — see [Section 6](#6-troubleshooting).

---

## 5. The two upstream patches

`franka_ros2 v0.1.15` has two problems against current ROS 2 Humble packages. `scripts/install.sh` applies the fixes in `patches/` automatically. **Re-evaluate them if you upgrade franka_ros2.**

### Patch 1 — `franka_semantic_components` missing `controller_interface` dependency

**Symptom:** build failure

```
fatal error: controller_interface/helpers.hpp: No such file or directory
fatal error: semantic_components/semantic_component_interface.hpp: No such file or directory
```

**Cause:** the package's `CMakeLists.txt` lists `hardware_interface` in `THIS_PACKAGE_INCLUDE_DEPENDS` but not `controller_interface`, despite including headers from the latter. v0.1.15 was released in June 2024, when `hardware_interface` transitively exported `controller_interface`'s include path. Newer `ros2_control` (2.54.0 in the verified environment) dropped that transitive export, exposing the bug.

**Fix:** declare `controller_interface` explicitly in both `CMakeLists.txt` and `package.xml`.

### Patch 2 — `franka_hardware` doesn't catch libfranka exceptions, crashing everything

**Symptom:** after a few successful motions, the entire launch dies

```
terminate called after throwing an instance of 'franka::ControlException'
  what():  libfranka: Move command aborted: motion aborted by reflex!
           ["communication_constraints_violation"]
Aborted (Signal sent by tkill())
[ERROR] [ros2_control_node-4]: process has died, exit code -6
[INFO] [launch]: process[ros2_control_node-4] was required: shutting down launched system
```

**Cause:** `FrankaHardwareInterface::read()` and `write()` call libfranka without try/catch. When the robot triggers a reflex — a **recoverable** safety stop — libfranka throws `franka::ControlException`. The exception propagates all the way to the `ros2_control_node` main loop where nothing catches it → `std::terminate()` → `abort()`. The launch system sees a required process exit and tears down RViz and MoveIt with it.

**Fix:** wrap both libfranka call sites in `try/catch (const franka::Exception&)`, log the error, and return `hardware_interface::return_type::ERROR`.

**Behaviour after the patch:** a reflex now prints

```
[ERROR] [FrankaHardwareInterface]: Robot read failed: libfranka: ... communication_constraints_violation
```

The hardware component moves to `unconfigured` and controllers deactivate, but **RViz, MoveIt and the launch all survive**.

> ⚠️ **Known limitation:** v0.1.15 exposes no error-recovery service (its `/service_server` node has none), so the patch prevents the crash but cannot auto-recover. Once the hardware is `unconfigured` the controllers remain `active` and spam error logs. Current recovery is `Ctrl+C` and relaunch. Newer franka_ros2 versions provide `/service_server/error_recovery`.

---

## 6. Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `libfranka: UDP receive: Timeout` | **Local firewall is dropping the robot's UDP stream.** FCI connects over TCP 1337, then the robot pushes state over UDP; ufw denies inbound by default.<br/>`sudo ufw allow from <ROBOT_IP>` |
| `Incompatible library version` | libfranka doesn't match the System Image — return to [Section 1](#1-determine-your-version-chain) |
| `connection refused` / `Invalid operation` | Desk holds control, or another FCI client is connected. Only one at a time |
| Everything exits after a few motions | [Patch 2](#patch-2--franka_hardware-doesnt-catch-libfranka-exceptions-crashing-everything) not applied |
| Frequent `communication_constraints_violation` | Check `ulimit -r` — must be 99, not 0. See [Section 3](#3-real-time-scheduling) |
| Build error: `controller_interface/helpers.hpp` not found | [Patch 1](#patch-1--franka_semantic_components-missing-controller_interface-dependency) not applied |
| RViz pose doesn't match the real arm | You're actually in fake-hardware mode — check for a stray `use_fake_hardware:=true` |
| `apt update` reports `cdrom://... does not have a Release file` | Install media left in the source list. `sudo sed -i 's\|^deb cdrom:\|# deb cdrom:\|' /etc/apt/sources.list` |
| `ros2 node list` shows nodes you already killed | Stale ROS 2 daemon discovery cache. `ros2 daemon stop && ros2 daemon start` |

### Never stop a launch with `pkill`

`pkill -f moveit.launch.py` kills only the parent launch process. **All child nodes become orphans and keep running**, holding DDS topics and node names, which breaks the next launch.

Worse, the `franka_gripper` fake-hardware node is a Python script — its process name shows as `python3`, so matching on node names won't find it at all.

**Correct approach: press `Ctrl+C` in the terminal running the launch.** The launch system forwards signals to all children properly.

If you already have orphans:

```bash
# Locate by PID first — do not use pattern matching, it can kill your own shell
ps -eo pid,etime,args --no-headers | grep -E "ros2_control_node|move_group|rviz2|franka_gripper" | grep -v grep
kill -TERM <PID>...
ros2 daemon stop && ros2 daemon start    # clear the discovery cache
```

---

## 7. Architecture: separating inference from control

For learning-based control (RL policies, VLA models), run **policy inference** and **real-time control** on separate machines:

```
┌──────────────────────┐            ┌─────────────────────┐         ┌────────┐
│  GPU workstation     │    LAN     │  Real-time host     │  wired  │  FR3   │
│  inference/planning  │  30-100Hz  │  RT kernel+libfranka│  1 kHz  │        │
└──────────────────────┘  ────────> └─────────────────────┘ ──────> └────────┘
```

**Why split:**

- **FCI requires wired Ethernet.** WiFi jitter and packet loss cannot sustain a 1 kHz loop — there is no workaround
- GPU inference causes CPU scheduling latency spikes that interfere with a 1 kHz control loop on the same machine
- PREEMPT_RT kernels frequently conflict with NVIDIA's proprietary driver (DKMS build failures); separating the roles avoids the conflict entirely
- Jetson boards (AGX Orin and similar) ship with an `-rt` kernel, making them natural control hosts

**Cross-machine transport options:**

| Option | Notes |
|---|---|
| **Plain socket / ZeroMQ** | No ROS on the link — simplest. Run [panda-py](https://github.com/JeanElsner/panda-py) on the control host (Python bindings that run the 1 kHz loop internally); the inference host sends target poses at a low rate. Well suited to RL policy deployment |
| **ROS 2 on both ends** | DDS auto-discovery, cleanest integration. Requires matching ROS versions — if the control host runs Ubuntu 20.04 (ROS 1 only), run ROS 2 Humble in a container |
| **ros1_bridge** | ROS 1 Noetic ↔ ROS 2 Humble across different Ubuntu releases needs a machine with both ROS versions installed. **Not recommended** |

**Subnet collision warning:** when configuring the robot network on the control host, do not reuse your lab WiFi subnet (e.g. both on `192.168.1.0/24`) — the routing conflict can knock the control host off the network. Use Franka's default `172.16.0.0/24` for the robot side.

---

## References

- [Franka FCI documentation](https://frankarobotics.github.io/docs/)
- [FR3 Compatibility Matrix](https://franka.de/fr3-compatibility-matrix)
- [franka_ros2 (GitHub)](https://github.com/frankarobotics/franka_ros2)
- [libfranka (GitHub)](https://github.com/frankarobotics/libfranka)
- [ROS 2 Humble documentation](https://docs.ros.org/en/humble/)
- [Real-time kernel setup (if you need PREEMPT_RT)](https://frankarobotics.github.io/docs/libfranka/docs/real_time_kernel.html)

## About

Maintained for the Franka Research 3 in **Room 1.20, Department of Computer Science, University of Manchester**.

Corrections and additions from lab members are welcome — if you hit a problem not covered in [Section 6](#6-troubleshooting), please add it once you've solved it. The troubleshooting table is the most valuable part of this document precisely because every row cost someone an afternoon.

## License

This repository contains only documentation, installation scripts, and patch files — no upstream source. libfranka and franka_ros2 are licensed Apache-2.0 by Franka Robotics; the install script fetches them from the official repositories.
