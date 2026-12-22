# UniXNU Code Wiki（「1+3」范围）

本 Code Wiki 面向维护者、移植者和代码审阅者，说明 UniXNU 主仓、设备仓 `UniXNU-instantnoodlep` 与 SoC 仓 `UniXNU-sm8250-common` 的真实结构、配置、构建链、组件目录、移植状态和已知差异。文档只基于本工作区快照中可核查的源码、配置、文档与移植记录编写；未修改任何仓库代码或配置，只在本目录新增 Markdown。

## 快照基线

| 仓库 | 工作区路径 | 当前提交 | 提交日期 | 说明 |
| --- | --- | --- | --- | --- |
| UniXNU 主仓 | `/workspace/UniXNU-htrxoh6s` | `d1b0128f764122b2156455c347ec9455d6ebb402` | 2026-12-11 | 分支 `trae/agent-d6c7b3e857cd67b4`；`prelink: gate the AMFI diagnostic patch behind UNIXNU_DIAGNOSTIC_AMFI` |
| 设备仓 UniXNU-instantnoodlep | `/workspace/UniXNU-instantnoodlep-zezyylod` | `a234b1c237dcbd916a4bcecbeb9475473ea612ab` | 2026-12-11 | 分支 `trae/agent-ef71e815c03982e9`；`docs: record the item 14 clean-main merge and buildability status` |
| SoC 仓 UniXNU-sm8250-common | `/workspace/UniXNU-sm8250-common-wgpi7nuf` | `3481a8bfd60fb9f8cefe5cfdf402b64c8b303b1e` | 2026-10-28 | 分支 `trae/agent-cbcceded905cc2d6`；`sm8250: add the UFS inline-crypto window and host interrupt measured on a kona board` |

> **说明**：云端工作区中的组件子模块目录（`drivers/*`、`kits/*`）未检出，因此本 Wiki 不声称读过组件仓库内部源码。涉及组件实现时，只引用主仓 `components.toml`、组件文档、设备仓随仓源码（如 `KonaUfs`）与主仓 `package/`。本快照未执行内核、固件或真机验证。

## 阅读路径

- **第一次接触项目**：从 [01-architecture.md](./01-architecture.md) 了解分层和启动链，再按仓库阅读 02、03、04。
- **要改配置或做移植**：阅读 [03-device-repo.md](./03-device-repo.md)、[04-soc-repo.md](./04-soc-repo.md)、[05-build-boot-flow.md](./05-build-boot-flow.md) 与 [08-porting-status.md](./08-porting-status.md)。
- **要选组件或写驱动**：阅读 [06-component-catalog.md](./06-component-catalog.md) 与 [02-main-repo.md](./02-main-repo.md)。
- **处理 GPU / Metal**：必须先读 [07-gpu-nativemetal.md](./07-gpu-nativemetal.md)。该章坚持官方 **NativeMetal** 路线，明确区分当前快照中残留的旧 `m2v/AdrenoMetal` 组件，不把社区参考仓当作实现依据。
- **提交变更前**：阅读 [09-contribution-verification.md](./09-contribution-verification.md)。

## 文档索引

| 文件 | 内容 |
| --- | --- |
| [README.md](./README.md) | 范围、快照基线、标注约定与索引 |
| [01-architecture.md](./01-architecture.md) | 总体架构、职责边界、启动链与构建数据流 |
| [02-main-repo.md](./02-main-repo.md) | UniXNU 主仓：CLI、Python 驱动、catalog、profiles、patches、UEFI package、docs 与 tests |
| [03-device-repo.md](./03-device-repo.md) | 设备仓：`board.toml`、DTS、defconfig、`os-profiles`、`KonaUfs`、USB debug、工作流与 `porting.toml` |
| [04-soc-repo.md](./04-soc-repo.md) | SoC 仓：`soc.toml`、`sm8250.dtsi`、共享配置与边界 |
| [05-build-boot-flow.md](./05-build-boot-flow.md) | 从配置解析到 kernel/prelink、UEFI package、payload、boot.img 的完整流程与输出 |
| [06-component-catalog.md](./06-component-catalog.md) | 30 个 catalog 组件的阶段/依赖/验证状态，重点设备选型与关键组件说明 |
| [07-gpu-nativemetal.md](./07-gpu-nativemetal.md) | GPU 专章：官方 NativeMetal 路线、仓库当前旧组件现状、差距清单、社区参考说明 |
| [08-porting-status.md](./08-porting-status.md) | instantnoodlep 移植状态、安全路径、构建状态与跨仓差异/风险清单 |
| [09-contribution-verification.md](./09-contribution-verification.md) | 仓库职责与提交规则、porting record/文档同步要求、验证命令与检查清单 |

## 标注约定

全文使用以下标签，便于区分来源与可信度：

- **【代码】**：可直接在快照的源码/配置中核对，通常给出仓库内路径。
- **【文档】**：来自仓库内的文档或移植记录（`docs/`、`porting.toml`、`README.md`），可能描述外部仓库或未包含在快照中的输入。
- **【差异】**：快照中观察到的互相矛盾、缺失或文档滞后；只记录现状，不在本 Wiki 中修复。
- **【参考】**：外部社区仓库信息，仅用于对照，不作为本项目当前实现或硬件结论。

## 关键事实速览

- **UniXNU 的定位【文档】**：类似 OpenCore 的通用 ARM64 UEFI 环境与驱动加载系统；UEFI 层加载设备选定的驱动，再由 `DarwinBoot` 启动经过 patches + prelink 的 XNU（`docs/concepts/boot-chain.md`）。
- **主仓规模【代码】**：`components.toml` 收录 30 个组件；`profiles/os/` 有 6 个 OS profile（iOS 16.5 20F66、iOS 16.5 20F66-8796、iPadOS 17.7.11、iPadOS 26.5.2、iPadOS 27.0.1、macOS 27.3）；`scripts/` 顶层 299 个脚本（含 130 个 `check-*`、34 个 `build-*`）；`tests/` 25 个文件。
- **设备身份【代码】**：`board.toml` 为 OnePlus 8 Pro（IN2020，Qualcomm SM8250 / 8 GiB / 1440×3168）配置 iOS 16.5 `20F66`，选择 9 个组件（`ArmDTPlatform`、`ArmCpu`、`SoftwareAES`、`XnuPrelink`、`DarwinBoot`、`QcomXnuUsbDebug`、`KonaUfs`、`VerifiedRoot`、`VirtioMmioBlock`）。
- **存储主线【代码/文档】**：设备仓自带 SM8250 UFS 驱动 `KonaUfs`（`drivers/KonaUfs`，Bundle ID `org.blu-sharky.NativeUfs`），支持 GPT 解析、`userdata` 校验、`OS`/`SystemOS` 根卷匹配与持久化 Data；`VerifiedRoot`/`UfsVrStub` 作为受认证读块路径存在。
- **SoC 共享资源【代码】**：`sm8250.dtsi` 给出 8 核 CPU（A55×4 + A77×4）、GICv3、ARM generic timer、UFS（`0x1d84000`）、GPU/GMU/SMMU（`0x3d00000`/`0x3d6a000`/`0x3da0000`，`status = "disabled"`）、QUPv3、`gpu_smmu` 节点。SoC 仓 `patches/xnu/series` 与 `kits/` 为空。
- **GPU【代码/文档/差异】**：官方路线是 `UniXNU/NativeMetal`（主仓 `docs/xnu/boot-arguments.md` 记录其进程环境变量、`rust/backend-xnu-adreno/src/lib.rs`、`objc/NativeAdrenoMetalV2/NativeAdrenoMetalV2.mm`）。但当前快照 `components.toml` 只收录旧前端 `AdrenoMetal`（`legacy_name = "NativeMetal"`，经 `metal2vulkan → Turnip → Adreno740 → A740`），且设备 GPU 状态为 `planned`、`CONFIG_XNU_NATIVE_ADRENO` 未启用、`sm8250.dtsi` 明确写“A650 无 catalog 组件”。详见第 07 章。

## 范围说明

用户给出的参考仓地址为 `https://github.com/ye39i2/unixnu-oneplus-8-pro` 的 `codex/metal-r1-baseline-20261113` 分支。核验发现该账号/路径 404；主仓 `devices.toml` 中登记的社区参考设备是 `ye3912/unixnu-oneplus-8-pro`，其 `codex/metal-r1-baseline-20261113` 分支实际指向 `main` 的 `c986bfc` 提交。本 Wiki 仅在 [07-gpu-nativemetal.md](./07-gpu-nativemetal.md) 中把它作为参考快照概述，并明确标注不可照搬、不可作为当前仓库证据。
