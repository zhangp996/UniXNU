# 06 组件目录与驱动

本章依据主仓 `components.toml`（30 个 `[[component]]`）与组件文档整理。**本快照未检出组件源码子模块**，所以这里记录的是 catalog 元数据、OS ABI/硬件范围、构建阶段、依赖、验证状态及设备选型，不描述未见的内部实现。

## 1. 目录字段与解析规则

`components.toml` 每个条目包含【代码/文档】：

| 字段 | 含义 |
| --- | --- |
| `id` | 规范组件 ID |
| `kind` | `driver` 或 `kit` |
| `function` | 能力摘要 |
| `scope` | 适用范围（`arm64`、`platform`、`firmware`、`gpu`、`graphics`、`board`、`debug`、`display` 等） |
| `repository` / `revision` / `repository_id` | 源码仓库、40 位提交和 GitHub repository id |
| `path` | 构建树中的检出/物化路径（如 `drivers/ArmCpu`、`kits/...`） |
| `hardware`、`os_abi`、`board_dependencies` | 硬件控制器/协议/GPU 代际、目标 XNU/userland ABI、板级固件/供电/时钟/ABI 输入 |
| `verified_devices` | 已有硬件结果记录的设备（目前仅 `sheng` 等少数） |
| `dependencies` | 先于本组件构建的组件 ID |
| `source_files`、`runtime_identifiers` | 源文件与运行时文件名/类/Bundle ID/插件名/符号/参数 |
| `build_stage` | `firmware`、`kernel`、`embedded`、`prelink`、`payload` |
| `build`、`outputs` | 构建命令参数与构建树内输出路径 |
| `legacy_name` | 官方兼容名（仅当仓库 identity 匹配时生效） |

解析规则：

- `[components] include` 只写规范 ID，依赖由解析器自动补齐并拓扑排序；
- 数组在配置分层中整体替换（设备 `include` 取代继承值）；
- `legacy_name` 只是官方兼容别名，不改变 ABI（例如 `Adreno740` 的 `legacy_name = "NativeAdreno"`，`AdrenoMetal` 的 `legacy_name = "NativeMetal"`，`KonaUfs` 的 `legacy_name = "NativeUfs"`，`SoftwareAES` 的 `legacy_name = "NativeAES"` 等）；
- `[kernel.archives]` 中的 `component:<ID>` 指定归档 recipe 位置；`[kernel.embedded_components]` 可声明由板级绑定 recipe 编译的组件；
- 组件 revision 必须在仓库中存在（设备 `porting-record.yml` 通过 GitHub API 校验）。

## 2. 30 个组件总表

状态列“已验设备”仅表示 catalog 的 `verified_devices`；空表示未记录硬件验证，不等于不能构建。

| # | ID | 类型 | 功能 | 阶段 | 依赖 | OS ABI / 备注 |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | `ArmCpu` | driver | ARM 通用中断控制器与 timer | kernel | — | iPadOS 17.7.11；`build-arm-driver.py` → `libArmCpu.a` |
| 2 | `ArmDTPlatform` | driver | 设备树平台专家（ADT 根/子 nub/NVRAM） | kernel | — | iPadOS 17.7.11 |
| 3 | `ArmVirtPlatform` | driver | QEMU virt 平台专家 | kernel | — | iPadOS 17.7.11 |
| 4 | `DarwinBoot` | driver | UEFI XNU loader | firmware | — | 无 OS ABI 限定；固件镜像集成 |
| 5 | `Adreno740` | driver | A740 内核 GPU 驱动 | kernel | `Sm8550Platform`、`AdrenoPM4`、`AdrenoFirmware`、`ArmSmmu4K` | 仅 `Adreno 740`/SM8550；已验设备 `sheng`；legacy `NativeAdreno` |
| 6 | `AdrenoMetal` | driver | 经 metal2vulkan + Turnip 的 Metal 前端（旧路线，见第 07 章） | payload | `Adreno740`、`AdrenoPM4` | iPadOS 17.7.11、macOS 27.3；已验 `sheng`；legacy `NativeMetal`；输出 `NativeAdrenoMetal.bundle` |
| 7 | `ShengUfs` | driver | SM8550 UFS 传输与 sheng 持久化存储 | kernel | `VirtioMmioBlock`、`VerifiedRoot` | iPadOS 17.7.11、macOS 27.3；已验 `sheng`；legacy `NativeUfs` |
| 8 | `ShengHidInput` | driver | sheng 通过 IOHIDDevice 的触摸输入 | kernel | `ShengNovatekTouch` | iPadOS 17.7.11；已验 `sheng` |
| 9 | `ShengNovatekTouch` | driver | NT36532 触摸协议与 sheng 传感器配置 | embedded | `QcomGeniSpi` | iPadOS 17.7.11；已验 `sheng`；legacy `NativeNovatekTouch` |
| 10 | `QcomGeniSpi` | driver | Qualcomm GENI SPI 控制器操作 | embedded | — | iPadOS 17.7.11；legacy `NativeGeniSpi` |
| 11 | `GopFramebuffer` | driver | UEFI GOP framebuffer 与 MobileFramebuffer 集成 | embedded | — | iPadOS 17.7.11、27.0.1；已验 `sheng`；legacy `NativeMobileDisplay` |
| 12 | `SoftwareAES` | driver | 经 IOAESAccelerator 的软件 AES-CBC | kernel | — | iPadOS 17.7.11；legacy `NativeAES`；inst2020 选择但 `CONFIG_XNU_NATIVE_AES` 未开 |
| 13 | `AppleKeyStoreState` | driver | AppleKeyStore 状态与选择器处理 | kernel | — | iPadOS 17.7.11、27.0.1、macOS 27.3；legacy `NativeKeyStoreEvents` |
| 14 | `RamBlock` | driver | RAM 后端块设备与稀疏 seed 存储 | kernel | — | iPadOS 17.7.11；legacy `NativeRamBlock` |
| 15 | `VirtioMmioBlock` | driver | VirtIO MMIO 只读块传输 | kernel | — | iPadOS 17.7.11；legacy `NativeVirtioBlock` |
| 16 | `VirtioMmioConsole` | driver | VirtIO MMIO 控制台传输 | kernel | — | iPadOS 17.7.11；legacy `NativeVirtioConsole` |
| 17 | `XnuPrelink` | kit | XNU kernelcache 预链接与 ABI 检查 | prelink | — | legacy `NativePrelink` |
| 18 | `AdrenoPM4` | kit | Adreno PM4 包编码与 A740 命令辅助 | embedded | — | 无 OS ABI 限定 |
| 19 | `AdrenoFirmware` | kit | Adreno 固件/HFI 协议支持 | embedded | — | 无 OS ABI 限定 |
| 20 | `ArmSmmu4K` | kit | ARM SMMU 4 KiB 页翻译 | embedded | — | 无 OS ABI 限定 |
| 21 | `AirNir` | kit | AIR shader 翻译支持 | embedded | — | 无 OS ABI 限定 |
| 22 | `VerifiedRoot` | kit | 认证块读取（Authenticated block reads） | embedded | — | inst2020 已选但真实 probe 未链接 |
| 23 | `Sm8550Platform` | kit | SM8550 GPU 平台操作 | embedded | `AdrenoFirmware`、`ArmSmmu4K` | SM8550 专属 |
| 24 | `Ath12kWifi` | driver | ath12k Wi-Fi 传输（MHI + QRTR） | embedded | — | `nw_abi platform interface`；legacy `NativeWifi` |
| 25 | `QcaBluetooth` | driver | GENI UART 上的 Qualcomm 蓝牙（Apple 原生栈） | embedded | — | iPadOS 27.0.1、macOS 27.3；已验 `sheng` |
| 26 | `QcomDwc3` | driver | Qualcomm DWC3 USB device/host（Apple 原生栈） | embedded | — | iPadOS 27.0.1；已验 `sheng` |
| 27 | `ShengPreflight` | driver | sheng 固件 preflight | firmware | — | UEFI；已验 `sheng` |
| 28 | `QcomBaseband` | driver | Qualcomm baseband IOKit 桥、QMUX/QRTR 与 IPA v4.2 | kernel | — | iPadOS 17.7.11；`AppleBaseband IOUserClient` |
| 29 | `QcomXnuUsbDebug` | driver | DWC3 CDC-ACM XNU 调试控制台（主机控制/截图） | kernel | — | 仅 `ios-16.5-20F66`；已验设备为空；来自 `FFT-infra/QcomXnuUsbDebug` @ `ab6e363` |
| 30 | `KonaUfs` | driver | OnePlus 8 Pro 的 SM8250 UFS 传输 | kernel | — | 仅 `ios-16.5-20F66`；已验设备为空；源码在本设备仓，pin `zhangp996/UniXNU-instantnoodlep@c68e66d` |

## 3. 设备 instantnoodlep 的 9 个选择

| 组件 | 阶段 | 在本设备中的实际作用/状态 |
| --- | --- | --- |
| `ArmDTPlatform` | kernel | 平台专家，匹配 ADT 根，发布 CPU nub 与 `arm-io` 子节点；`CONFIG_XNU_ARM_DT_PLATFORM=y` |
| `ArmCpu` | kernel | 8 核 CPU 注册、GICv3/timer、secondary entry 与 IPI；`CONFIG_XNU_ARMCPU=y`；`porting.toml cpu` 记录已实现 |
| `SoftwareAES` | kernel | 软件 AES-CBC 驱动；已选但 `CONFIG_XNU_NATIVE_AES` 未启用（原因：实验 prelink 未重定位 `IOAESAccelerator` 构造函数调用），所以当前镜像不实例化 NativeAES personality |
| `XnuPrelink` | prelink | 由 `profiles/os/ios-16.5-20F66` 的 `[kernel.prelink] tool = scripts/emit-prelink-8796.py` 包装使用 |
| `DarwinBoot` | firmware | 固件 loader，负责 Mach-O/ADT/trustcache 校验与 EL1 跳转；系统采用 10-27 源码重建 |
| `QcomXnuUsbDebug` | kernel | 内建 force-load 调试控制台，由 `CONFIG_XNU_QCOM_USB_DEBUG=y` 编译 6 个 XNU 单元并为 5 个模块文件归档；`qcom-usb-debug=1` 开启；未实机验证 |
| `KonaUfs` | kernel | 板级 UFS 驱动与 root 发布；`CONFIG_XNU_NATIVE_UFS=y`；依赖 `build-ufs-vr-stub.py` 提供弱符号 |
| `VerifiedRoot` | embedded | 已选，但 `CONFIG_XNU_VERIFIED_ROOT_PROBE` 未设置，真实 `libVerifiedRootProbe.a` 不参与链接；当前由 `UfsVrStub.c` 占位 |
| `VirtioMmioBlock` | kernel | 已选；本设备主存储路径是 `KonaUfs`，VirtIO 块作为组件保留/可移植路径 |

设备仓 `porting.toml` 的其他 area 还引用了未选择的组件路径模式（如 display/input/GPU/network/audio/power 的 `package/*` 与 `scripts/*` 文件），表示未来扩展位置，不代表当前已选组件。

## 4. 按能力分类解读

### 4.1 平台与 OS 核心

- `ArmCpu` + `ArmDTPlatform` 是 ARM64 kona 设备的基线组合（SoC 仓 `soc.toml` 默认 include 二者，arm64 架构 profile 也包含它们）。
- `ArmVirtPlatform` 用于 QEMU virt 验证路径；`XnuPrelink` 是预链接执行器/ABI 检查工具；`DarwinBoot` 是 UEFI 到 XNU 的桥。
- `SoftwareAES`、`AppleKeyStoreState`、`VerifiedRoot`、`RamBlock`、`VirtioMmio*` 是存储/加密/完整性/测试传输相关能力。

### 4.2 显示与输入

- `GopFramebuffer` 是 GOP framebuffer 与 MobileFramebuffer 集成（`embedded`，由显示消费者编译）；设备 `porting.toml display` 当前已实现基于固件 framebuffer（1080×2376 扫描输出），未选板级显示驱动。
- `QcomGeniSpi` → `ShengNovatekTouch` → `ShengHidInput` 是 sheng 的 SPI 触摸链；instantnoodlep 的触摸是 Samsung S6SY791（I2C），目前 `input` area 为 planned，且受 PMIC 供电节点缺失 blocker 影响。

### 4.3 存储与调试

- `KonaUfs` 与 `QcomXnuUsbDebug` 是 instantnoodlep 专用的两个组件，均列在主仓 `components.toml` 中，但设备 `docs/process.md` 指出上游 `UniXNU/UniXNU` 目录尚未收录；当前工作流用分叉 catalog 校验。
- `ShengUfs` 面向 SM8550/sheng，与 `KonaUfs` 不同；两者都依赖/关联 `VerifiedRoot`/`VirtioMmioBlock`（`KonaUfs` 在 catalog 中 `dependencies = []`，但设备 defconfig 同时启用 UFS 与 VR stub）。
- `QcomXnuUsbDebug` 的 6 个补丁单元（`pe_kprintf`、`debug`、`printf`、`serial_console`、`serial_general`、`bsd_init`）由设备 `patches/xnu/series` 放在最后应用；内建 force-load 不改变 prelink 组件数。

### 4.4 网络、USB、基带

- `Ath12kWifi`（MHI+QRTR）、`QcaBluetooth`（GENI UART）、`QcomBaseband`（QMUX/QRTR/IPA v4.2）处于不同成熟度；instantnoodlep 的 `network` 为 planned，蓝牙节点在 DTS 中保持 disabled。
- `QcomDwc3` 是 Apple 原生 USB 栈的 DWC3 控制器驱动（`embedded`），与调试控制台 `QcomXnuUsbDebug` 是不同组件（后者是 CDC-ACM 调试通道）。

### 4.5 GPU 相关组件（详见第 07 章）

| 组件 | 类型 | 当前 catalog 能力 | 路线说明 |
| --- | --- | --- | --- |
| `Adreno740` | driver | A740 内核接口（SM8550），依赖 `Sm8550Platform` 等 | 旧 GPU 栈的内核驱动；**不覆盖 A650** |
| `AdrenoMetal` | driver | Metal 前端，经 `metal2vulkan → Turnip` | 旧 m2v/AdrenoMetal 路线，`legacy_name = "NativeMetal"` 但**不是**官方 NativeMetal 新实现 |
| `AdrenoPM4` / `AdrenoFirmware` / `ArmSmmu4K` / `AirNir` | kit | PM4 编码、HFI 固件、SMMU、AIR 翻译 | 旧 GPU 栈的 kit；其中部分（SMMU、PM4）是通用底层能力 |
| `Sm8550Platform` | kit | SM8550 GPU 平台操作（GMU/电压/时钟） | 仅 SM8550；SM8250 无对应 SoC GPU 平台 kit |

当前 `components.toml` **没有** `NativeMetal` 规范 ID，也没有 `Adreno650`/A650 组件条目；但主仓 `docs/xnu/boot-arguments.md` 已出现 `UniXNU/NativeMetal` 环境变量文档，且 `devices.toml` 中部分 SM8250 设备列出了不在当前 catalog 的 `Adreno650`。这些缺口在 [07-gpu-nativemetal.md](./07-gpu-nativemetal.md) 和 [08-porting-status.md](./08-porting-status.md) 中集中说明。

## 5. 组件文档与源码位置

主仓 `docs/drivers/` 的页面（本快照可读）：

- 平台/核心：`arm-cpu.md`、`arm-dt-platform.md`、`arm-virt-platform.md`、`darwin-boot.md`、`xnu-prelink.md`、`gop-framebuffer.md`、`software-aes.md`、`apple-key-store-state.md`、`ram-block.md`、`virtio-mmio-block.md`、`virtio-mmio-console.md`、`verified-root.md`、`qcom-geni-spi.md`、`qcom-baseband.md`、`ath12k-wifi.md`、`sheng-ufs.md`、`sheng-hid-input.md`、`sheng-novatek-touch.md`、`sheng-preflight.md`、`sheng-backlight.md`、`uefi-drivers.md`、`xnu-drivers.md`、`kexts.md`、`device-tree-matching.md` 等（`QcomXnuUsbDebug`、`KonaUfs` 在本快照没有独立 docs/drivers 页面，相关说明在设备仓 `docs/usb-debug.md` 与 `KonaUfs` 源码）；
- GPU（旧路线文档）：`adreno740.md`、`adreno-metal.md`、`adreno-pm4.md`、`adreno-firmware.md`、`arm-smmu4k.md`、`air-nir.md`、`sm8550-platform.md`；
- `docs/drivers/repositories.md` 给出组件仓库总表与阅读指引。

注意：组件文档链接的 GitHub 源码 revision（例如某些页面写 `AdrenoMetal` commit `8160223…`）可能比 `components.toml` 中的 revision 旧；实现核对时要以 `components.toml`/`unixnu.lock` 解析出的实际检出版本为准，并遵守各组件 `AGENTS.md` 的测试/证据要求。
