# Xiaomi Watch S4 eSIM：3.202.79 适配记录

**原版 3.202.79 已验证首次启动、完成教程、显示表盘、触摸及两个物理键。**
音频 DSP、蜂窝调制解调器及实体传感器外设仍为实验性支持。

产品 `mijia.watch.o62lte`，Mirage profile / QEMU board 均为 `o62lte`。
它使用 BEST1600，AP、BTH 和传感器核使用各自的总线与中断配置。

## 固件证据

输入包：`mijia.watch.o62lte_v3.202.79_full_45a9a987.bin`。
AP SHA-256：`19c3b196413213acdb4d9fab7d902fcf5e3bae0f4dc17759d6368981c98c0703`。
原始固件及解包目录未修改，运行验证使用隔离的测试 Library。

| 项目 | 从该固件确认的配置 |
| --- | --- |
| AP | Cortex-M55，版本 4 镜像头，入口 `0x2C1C0010`，MSP `0x2001E000` |
| AP NOR | XIP `0x2C1C0000`、NC `0x281C0000`；boot info 在文件 `0xA7FB10` |
| AP 启动 RAM | ITCM `0x50000`，SRAM `0x20000000`，PSRAM 数据 `0x3C200000` |
| UART | AP UART0 `0x5000B000` / IRQ 23；UART1 `0x5000C000` / IRQ 32 |
| 定时器 | AP AON `0x40083000` / IRQ 30、31；SYS `0x50002000` / IRQ 72、25；FAST `0x50003000` / IRQ 26、27 |
| eMMC | SDHCI `0x50150000` / IRQ 19（`sdhci_platform_init`：`0x2C860262`） |
| 显示 | 466×466 圆屏，ICNA3311，LCDC `0x501C0000` / IRQ 0；DSI `0x501F0000` |
| GPU | VGLite `0x501E0000` / IRQ 13，ID `0x265`、revision `0x1001`、customer `0x40C` |
| 触摸 | AP I2C1，地址 `0x5A`，CST9217，GPIO 36 / NVIC 44，PMU reset 137 |
| 按键 | active-low PMU GPIO 117 / 118，Mirage 的表冠 / 下键 |
| SysTick | 三个核的低频参考时钟均为 16384 Hz |
| TE | HAL 返回 GPIO 47；BEST1600 bank 1 从引脚 24 开始，因此对应 bank 1 bit 23 |
| GPIO | `0x40081000`、`0x50011000`、`0x50020000`，共享 IRQ 22；仅 AON bank 经 PSC `+0xFC/+0x108` 路由 |
| CP | BTH Cortex-M33，入口跳板 `0x14000010`，启动目标 `0x140E52B5`，MSP `0x205D0BC0` |
| CP NOR | 4 MiB，控制器 `0x40140000`，四个别名 `0x10000000/0x14000000/0x30000000/0x34000000` |
| 工厂数据 | CP 的 `bth_misc`，NOR `0x3BF000`，64×4096，I/O 256，littlefs v2；`bth_factory` 从 `0x3FF000` 开始 |
| RPMsg | AP `/misc` 使用 `cpu=cp`；资源区地址包括 `0x20481400`、`0x20487C00`、`0x2048B000` |

资源包包含 `vendor/system/app/misc/i18n/font/watchface/quickapp/cp/audio`。
Mirage 将这些文件写入 GPT 分区；`cp/audio` 是核镜像，并非 romfs 文件系统。
`nv`、`data` 和 `userlog` 为可写分区。该版本 `rc.sysinit` 对 `nv/data`
没有 `autoformat`，所以 Mirage 创建存储时预格式化为 exFAT。
格式实现依据 [Microsoft exFAT 规范](https://learn.microsoft.com/windows/win32/fileio/exfat-specification)，
包含主/备引导区、校验和、FAT、位图及压缩的大写映射表。

## 已验证

- 原始 OTA 包可导入，正确识别机型、版本和 BEST1600，并自动选择 `o62lte`。
- 创建虚拟机、构建 GPT、工厂 littlefs 数据往返成功。
- AP 能执行 `rc.sysinit`；固件自带 fsckexfat 对预格式化的 `nv/data` 报 clean。
- 24 字节 NuttX builtin 条目已支持；NSH 注入成功，`ps`、`ls /dev`、`ls /nv`、`ls /data` 可执行。
- CP 能进入 NuttX、启动任务，读取 `/misc` 中的工厂及持久属性。
- QEMU MMIO 检查覆盖 GPIO RAW 状态的 INTEN 门控、DCS `0A/0F` 响应及 SDHCI 能力寄存器。
- MirageKit 50 项测试通过；QEMU 和 macOS App Debug 构建通过。

## 启动与交互

签名 v4 TEE、AP、BTH 和传感器核均已执行。AP/CP、AP/SENS、
CP/SENS 的双向邮箱按各自固件布局连接，远程 property 和 /misc 服务可用。
BTH 的 AON timer 两个通道共用 IRQ 46。LCDC frame-done IRQ 0、
GPIO TE、DSI 状态读回和 CST9217 metadata 已按该版本固件配置。

隔离 Library 中的全新设备已完成中文教程、显示原厂表盘。完成教程后重启，
可唤醒表盘并继续操作。表冠可以唤醒和打开应用列表，下键可以打开控制中心。
界面存在正常的超时熄屏行为。

## TEE 存储与启动提示

这个版本的 AP 镜像头给出的 `FLASH_SIZE=0xDCE000` 仅覆盖 AP 区域。
板上 AP NOR 为 16 MiB，TEE 将 `/sst` 挂载在偏移 `0xF8E000` 的 littlefs 上。
Mirage 在正常关机时保存 `nor.img`。旧设备首次启动时只补齐缺失的 AP NOR，
保留已有的 eMMC、CP NOR 和用户数据，无需重建存储。

实测重启后能看到 `/data/sst_bak`，但 TEE 查询尚未写入的对象仍会返回
`0xffff0008`（ITEM_NOT_FOUND）。例如，出厂属性 `ro.factory.did` 能正确读出
虚拟机的 DID，TEE 单独存放的 `triad_did` 仍可能缺失。仿真器不会生成 PIN、
支付凭据或强制返回成功。终端将启动时已知的完整缺项提示合并为一条，
可还原的交错读取也会合并。无法确认的截断消息和独立的文件打开错误仍会显示。
在一次使用 App 内置 QEMU 的冷启动中，原始串口共出现 12 次 `0xffff0008`，
终端显示 1 条摘要。完整记录可查看设备的 `Logs/console.log`。
NSH 和文件管理继续使用原始串口数据。

## SysPatch 跨核调用

SysPatch 的 cp_glass 模块会从 CP 线程触发桌面模糊刷新。原版 LVGL 在
LV_EVENT_COVER_CHECK 期间重复调用 lv_obj_invalidate_area，而固件的
_lv_inv_area 会直接断言 rendering_in_progress。实机的显示任务时序不会
触发这个重入窗口，QEMU 的确定性调度会稳定复现。

QEMU 只对 SHA-256 为
19c3b196413213acdb4d9fab7d902fcf5e3bae0f4dc17759d6368981c98c0703 的
原始 AP 固件安装一个私有 XIP 兼容跳板。它只合并全屏、正在渲染、由
notify_event 进入的重复刷新请求，其他局部区域、其他事件和原始断言路径
保持不变。原始 NOR 映像和可加载的 SysPatch 文件不会被修改。

隔离设备加载 cp_glass 后，连续 4 轮表冠、侧键、通知页和返回操作共 28 次
按键，CP uptime 从 98 秒增长到 125 秒，没有出现 _assert、Hard Fault 或
Secure Fault。独立回归脚本为 Scripts/test-o62lte-redraw.py，覆盖正常刷新、
重复覆盖请求以及 6 类不应被忽略的断言条件。

## 卡顿修复与测量

- 三个核的 SysTick 使用 16384 Hz 参考时钟，避免将约 1 ms 的重载值接到 208 MHz。
- MCU、BTH、SENS 的 LPU 控制位 12/13 对应状态位 14/15。
  补齐时钟切换就绪状态后，各核可以执行 WFI，消除了休眠前反复轮询至超时的问题。
  BTH 睡眠函数位于 `00502B94`，SENS 的 LPU 初始化位于 `0068017C`。
- eMMC CMD18/CMD25 在单个块内批量复制数据，保留块计数、STOP、
  分区选择与每块地址检查。此前每个字节都重新进入磁盘及协程层。
- `o62lte` 默认使用多线程 TCG 和实际时间。移除了启动排障期间使用的
  `-icount ips=130000000`，界面动画与系统计时按实际时间运行。

本机隔离设备连续滑动测试中，指令计时模式约 32.3 帧/秒，
默认实际时间模式约 52.8 帧/秒。后者 6.82 秒内记录了 360 次 LCDC 帧提交，
虚拟时间经过 6.82 秒。GPU 提交的宿主耗时 P95 为 183 微秒，最大约 1.00 毫秒。
这些数值来自 QEMU 的 `bes_lcdc_frame` 和 `vsi_vglite_stats`，
实际帧率会随宿主负载和页面变化。

S4 eSIM 的应用列表持续重绘 32 位纯色背景。VGLite 对完全覆盖的替换填充和
不透明源覆盖填充每行只打包一次颜色，部分覆盖和半透明叠加保持逐像素处理。
BES LCDC 在面板完成更新后通知显示端，避免 VNC 等到下一次轮询才处理画面。
没有修改固件时钟、TE 频率或面板传输时间。

在同一台已完成引导的隔离设备上，通过 QMP 在应用列表连续上下滑动 12 次，
同时用 Raw BGRA VNC 客户端接收增量帧。两轮测试各约 6.8 秒，结果如下。

| 指标 | 优化前 | 优化后 |
| --- | ---: | ---: |
| LCDC 提交帧/秒 | 48.8–51.3 | 50.8–51.9 |
| VNC 收到帧/秒 | 27.6–29.6 | 36.0–37.1 |
| VNC 帧间隔中位数 | 44.7–45.6 ms | 20.4–20.7 ms |
| VGLite 提交耗时 P95 | 237–254 µs | 193–194 µs |

VNC 收帧数据不代表 macOS 窗口合成后的实际帧率。另用 MirageKit 的
`VNCClient` 直接发送触摸事件并接收画面，实测约 42–46 帧/秒。

GPIO/PMU/NOR/PSRAM/VGLite/LCDC/三组邮箱的回归脚本为
`Scripts/test-o62lte-pmu.py`。eMMC 回归脚本为
`Scripts/test-emmc-multiblock.py`，覆盖 CMD23 / STOP、跨块 ADMA 描述符、
64 KiB 描述符以及磁盘内容读写比对。

## 后续外设适配

音频 DSP、蜂窝调制解调器和部分传感器仍缺少完整硬件模型。
传感器核启动和跨核通信已验证，实际 I2C 传感器、燃料计及充电芯片的
数值和功能还需要逐项实现。蓝牙控制器使用仿真的 HCI 接口，
真实无线通信仍需按具体功能验证。

## 本机完整构建

在 Mirage 根目录执行：

```sh
make qemu
swift test --package-path Packages/MirageKit --scratch-path .scratch/kit-build
xcodebuild -project Mirage.xcodeproj -scheme Mirage -configuration Debug \
  -derivedDataPath .scratch/xcode-build \
  -clonedSourcePackagesDirPath .scratch/xcode-packages \
  CODE_SIGNING_ALLOWED=NO build
```

QEMU 构建脚本会在缺少 build 配置时执行 configure。App 产物位于
`.scratch/xcode-build/Build/Products/Debug/Mirage.app`，包含编译后的 QEMU。
