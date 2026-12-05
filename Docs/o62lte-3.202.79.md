# Xiaomi Watch S4 eSIM：3.202.79 适配记录

状态：**实验性 profile，可启动 AP/CP 和 AP 的 NSH；尚不能进入手表桌面。**

产品 `mijia.watch.o62lte`，Mirage profile / QEMU board 均为 `o62lte`。
它使用 BEST1600，不能作为 BEST1700 的 S5/S6 别名处理。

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
| 显示 | 466×466 圆屏，ICNA3311，LCDC `0x501C0000` / IRQ 12；DSI `0x501F0000` |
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
- MirageKit 37 项测试通过；QEMU 和 macOS App Debug 构建通过。

## 尚未完成的启动链

目前直接从非安全 AP 启动，**尚未执行包内的签名 v4 TEE**。
AP/CP 均有任务运行，但 RPMsg 资源表仍未完成初始化，`rptun dump` 显示
`Remote: cp headrx 0`，AP 的 RTC/property 等远程服务会等待 CP。
能够离线读取 CP 工厂数据不等于 AP 的远程 `/misc` 服务已经可用。

LCDC/DSI 和 GPIO TE 已接入，但显示线程仍记录 `no te signal happend`、
ESD 恢复和休眠，截图为黑屏。尚未验证 GPU、触摸、物理按键、蓝牙、
音频、传感器、蜂窝调制解调器或桌面操作。profile 暂不提供未经验证的按键映射。
CMU 目前复用部分 BEST1700 寄存器模型，仍需逐项核对 BEST1600 的区别。

后续应先执行并完善 TEE 的共享内存及 RPMsg 初始化，然后验证 AP/CP
握手、RTC/property 服务，再解决显示 TE 和 GPU；不能将目前状态描述为完整机型支持。

## 本机完整构建

在 Mirage 根目录执行：

```sh
make -C External/qemu-miwear/build -j"$(sysctl -n hw.ncpu)" qemu-system-arm
swift test --package-path Packages/MirageKit --scratch-path .scratch/kit-build
xcodebuild -project Mirage.xcodeproj -scheme Mirage -configuration Debug \
  -derivedDataPath .scratch/xcode-build \
  -clonedSourcePackagesDirPath .scratch/xcode-packages \
  CODE_SIGNING_ALLOWED=NO build
```

该命令使用当前已配置的 QEMU build 目录。构建通过不代表固件已进入桌面。
