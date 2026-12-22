# 08 移植状态、可构建性与差异风险

本章汇总 instantnoodlep 的当前状态与跨仓问题。**本 Wiki 未执行构建或真机测试**；下文区分“仓库记录的历史结果/主张”与“当前快照可核实的事实”。

## 1. 状态总览（`porting.toml`）

设备仓 `porting.toml`（schema v1）有 14 个 area，当前 9 个 `implemented`、5 个 `planned`，没有任何 `host-verified` 或 `device-verified` 状态【代码】。按主仓 `docs/porting/records.md` 的完成级别定义，`implemented` 只要求源码引用与实现范围，不等于主机或真机验证。

| Area | 状态 | 关键限制（`limits`） | 下一步（`next_action`） |
| --- | --- | --- | --- |
| `configuration` | implemented | 只选 9 个基线/存储/调试组件；SoC 仍是同级 checkout，fresh clone 无法解析；AMFI/VerifiedRoot/Image4 是 record-only round，production build 未变 | 发布 SoC 40 位 commit 并替换 local feed；推进 AMFI Route A 四步；启用分支保护 |
| `firmware` | implemented | 固件在外部 Mu-Silicium 构建，本仓只固定路径与 boot 布局；8 GiB seed 重建后尚未再次启动 | 在干净 Mu-Silicium 重建 FV 并记录 FD hash |
| `cpu` | implemented | 未实现 CPU 调频与 idle，所有核按启动频率运行 | 选择 CpuFreq 组件并记录 OPP 表 |
| `memory` | implemented | apps_smmu 未归 XNU（无 SMMU 节点移植，payload 依赖固件 identity mapping）；UFS 用物理 DMA；可选 `native-ufs-smmu=1` 才写 bypass context；显示 SMMU 未实现 | 仅当显示/其他 translating master 需要时移植 kona SMMU 节点并记录 stream IDs |
| `storage` | implemented | `KonaUfs` 在本仓而非上游 catalog；UFS 读取未认证（`UfsVrStub.c`）、Image4 manifest 是占位；UFS SMMU takeover 默认关闭且不拥有/恢复固件 SMMU 状态 | 启动当前 8 GiB seed 并记录 Data 挂载与重启持久化；推送 KonaUfs 本地提交后 re-pin；启用 `XNU_VERIFIED_ROOT_PROBE` 并移走 stub |
| `display` | implemented | 未选板级显示驱动，仅固件 framebuffer 呈现 | 选择显示组件并移植 AMS678UW01 DSI 面板供电/时序 |
| `input` | planned | 无输入驱动；触摸与按键待做 | 选择触摸组件、移植 S6SY791 初始化并记录触摸日志 |
| `gpu` | planned | 本版本不构建 GPU 驱动或固件 addon | 选择 GPU 组件并先记录 GMU 固件版本（官方 NativeMetal 路线见第 07 章） |
| `network` | planned | 无网络驱动/固件；蓝牙保持 disabled | 选择网络组件并记录 QCA6390 固件与 board file 输入 |
| `audio` | planned | 无音频驱动、DSP 固件或编解码器路由 | 选择音频组件并盘点 codec/扬声器功放 |
| `power` | planned | 无 PMIC/电池/充电器驱动 | 移植触摸与 UFS 所需的 kona PMIC 节点并记录 regulator 名 |
| `packaging` | implemented | 完整打包需要 macOS 工具链（Xcode/ldid/aea/ipsw），Linux review 机无法运行；`boot.json`/`payload.json` 尚无 `security_bypass` 字段 | 设置 secret 跑一次 package workflow 并记录 manifest 与 artifact hash；补 `security_bypass` |
| `diagnostics` | implemented | Data seed workflow 仅 macOS（`hdiutil`），无法在 Linux 复现 | 发布后重新核对离站 digest 并把下载命令写入 release notes |
| `usb-debug` | implemented | 未刷机：枚举、CDC 吞吐、日志完整性、panic drain、双向控制通道均未验证；5 个 GCC CBCR 偏移和 QSCRATCH HS PHY CTRL 偏移来自上游 kona 驱动而非板级读取；不实现 SM8250 冷启动 | 用 `fastboot boot boot-usbdbg.img` 刷入并记录是否枚举为 `1209:316d` / `QcomXnuUsbDebug`；若 REFUSED 则在独立分支启用最小 vendor USB DXE 并记录 900E |

## 2. 当前可构建性（重要）

设备仓 `docs-audit/remediation.md` §11/§12（2026-12-11，clean main 线）明确记录：

> `origin/main` 目前不能完成 `build kernel` + `build payload`。这不是本次生产侧改动引入的，而是 main 上缺少 UFS/PMGR 主线的构建管线。

当前快照缺少的三项【文档】：

| 缺口 | 来源/位置 | 性质 |
| --- | --- | --- |
| `build-virtio-mmio-bindings.py` 的 `KonaUfs` 支持 | bring-up 核心提交 `69d9601`（映射 `KonaUfs` 到 `NativeUfsBlock`，输出 `original-bindings.S`） | 构建管线 |
| `scripts/audit-storage-interface-static.py` 与 `build/storage-abi/interface-audit.json` | `/opt/UniXNU` 工作树中未跟踪的 24 KB 脚本；artifact 从 pinned kernelcache 生成 | 构建输入/生成器 |
| `patches/xnu/sheng-platform-power.patch`、`CONFIG_XNU_SHENG_PMGR`、`_sheng_pmgr_run` | `feat/pmgr-nub`（PMGR 主线）；`NATIVE_UFS_ROOT` 的 payload 守卫 `check_native_root` 强制要求该符号 | PMGR 主线 |

实测失败链（文档记录）：

1. `build kernel` 在 `component-KonaUfs` 之后的归档步骤失败：`build-virtio-mmio-bindings.py --component KonaUfs` 非法 choice；随后链接缺 `__ZTV20IOBlockStorageDevice` 等（缺 KonaUfs 的 IOStorageFamily 绑定归档）。
2. 补上 bindings 支持后，绑定脚本需要 `build/storage-abi/interface-audit.json`，但 main 没有；其生成器不在版本控制中。
3. 两项在本地注入后 `build kernel` 可链接并预链接（文档记录 kernel sha `7d789dd8…`），但 `build payload` 被 `scripts/unixnu/payload.py` 的 `check_native_root` 拒绝：`the native UFS root kernel lacks the linked sheng PMGR integration`。

文档记录的解锁条件：UFS 主线（KonaUfs + union + dyld）与 PMGR 主线（`sheng-platform-power.patch` 等）按 PR 流程合入 main，之后 main 才能独立完成 `build kernel` + `build payload`；并应把 main 的全新 clone 构建加入 CI 门禁。

文档还记录：2026-12-11 在 `audit/item14-clean`（设备仓远端点 `5406c9d…`，核心仓 `d1b0128…` 即当前主仓 HEAD）上用临时注入的产物完成了正式/诊断两套 `build kernel` + `build payload` 验证（`porting.toml` 记录正式 args 10 项、诊断 args 16 项、`.config` 相同、AMFI 站点字节不同）；这属于**特定分支/本地注入与历史工具链下的结果**，不能推导为当前快照 `origin/main` 可以直接构建。

> 本快照设备仓 HEAD `a234b1c…` 在 `trae/agent-ef71e815c03982e9` 分支上，包含 `docs: record the item 14 clean-main merge and buildability status`；其 `porting.toml`/`remediation.md` 都记录了上述状态。本 Wiki 未重新运行构建。

## 3. 构建/启动历史证据与当前未验证项

| 项 | 记录状态 | 说明 |
| --- | --- | --- |
| boot-ref 系列 | 设备仓 `board.toml` 注释与 `os-profiles/ios-16.5-20F66/REFERENCE-ADOPTION.md` 记录 2026-12-10 boot-refpre14（AMFI init stubbed）等历史构建；曾到达内核入口阶段并出现 panic/未通过 | 属历史 bring-up 结果，非当前快照验证；正式规格已禁止在正式镜像中应用 AMFI skip |
| 预链接产物 | `PRELINK-RECORD.md` 给出实验性候选 `kernel.macho`（55,611,392 B，sha `aa04059e…`），并明确 `runtime_qualified`/`loadable`/`abi_qualified`/`instruction_relocation_complete` 均为 false，`early_security_init` 未测得 | 预链接产物本身不是位复现的；记录只证明研究与构建过程 |
| Data seed | 8 GiB APFS seed（`data.dbr` 1,032,320 B，sha256 `58456fb4…`，容器 UUID `EBCC2299-B76F-4E2A-ADE4-0A4D30D5180F`），离站 draft release 备份；8 GiB seed 重建后尚未再次启动 | `firmware.limits` 明确尚未重新 boot |
| QcomXnuUsbDebug | 6 个 XNU 单元编译、2 条补丁 apply、模块链接/prelink、主机 38 项检查通过；文档自述未刷机、未枚举、未测吞吐/控制 | `components.toml` `verified_devices = []` |
| KonaUfs | 源码/引脚/root 发布流程在 `porting.toml storage` 有描述；驱动 pin 为旧提交，本地还有 5 个未推送 bring-up 提交；VerifiedRoot 真实 probe 未链接 | `components.toml` `verified_devices = []` |
| 固件 | 由外部 Mu-Silicium checkout 构建；当前 8 GiB seed 路径自重建后未再 boot；需记录干净重建的 FD hash | `firmware.limits`/`next_action` |
| 显示 | 仅固件 framebuffer（1080×2376 扫描输出）；无板级显示驱动 | `display.limits` |
| 输入/网络/音频/功耗 | 未实现 | 均 `planned` |
| GPU | 未实现；无组件/addon/固件/证据；官方 NativeMetal 路线尚未落地 | 见第 07 章 |

## 4. 安全状态（当前代码线）

依据设备仓 `docs-audit/remediation.md`、`board.toml`、`configs/diagnostic.toml`、`porting.toml configuration`：

| 项 | 当前 clean line 状态 | 是否仍为绕过/占位 |
| --- | --- | --- |
| AMFI ConfigurationSettings skip | 从正式预链接移除；OS profile 放在 `[kernel.prelink] diagnostic_patches`，仅 `UNIXNU_DIAGNOSTIC_AMFI=1` 时应用。正式构建保留原 AMFI 初始化；记录的目标是依靠预链接的 PMGR nub，但真实 SM8250 PMGR provider 尚未实现（Route A 进行中，且 main 的 payload 守卫强制要求 `_sheng_pmgr_run`） | 正式构建不再应用该字节补丁；但真实 provider 仍是未实现输入，`security_bypass=true` 仍应保留 |
| UFS root 读取认证 | `drivers/KonaUfs/UfsVrStub.c` 的 `vr_open`/`vr_open_header`/`vr_verify_block` 直接返回 0；`build-ufs-vr-stub.py` 编译并由 `build-xnu-4k-baseline.sh` 在 `XNU_NATIVE_UFS=1` 时 force-load；`VerifiedRoot` 被选但 `CONFIG_XNU_VERIFIED_ROOT_PROBE` 未设置，真实 probe 未链接 | **是**（未认证 UFS 读） |
| Image4 manifest | ADT 携带占位 `boot-manifest-hash` / `BNCH`；无签名 manifest/owner AP ticket；`porting.toml storage.limits` 明确“不要将此镜像发布到 owner-root 设备” | **是**（占位） |
| rootauth / CS-attach 绕过 | `zzz-rootauth-bypass` 与 `zzz-map-track`（attach-nocheck）只存在于 UFS bring-up 分支（`feat/pmgr-nub`/UFS 主线），按 clean main 文档不在本线；`configs/diagnostic.toml` 仍列出 `kona-allow-unverified=1`、`kona-cs-attach-nocheck=1` 参数，但当前 clean line 没有对应解析点 | 本线无代码路径；诊断参数残留需注意 |
| `cs_debug=1` / `amfi_get_out_of_my_way=1` | 仅在 `configs/diagnostic.toml`，需显式 `--config` 或 `UNIXNU_DIAGNOSTIC_AMFI=1` 才进入诊断镜像 | 正式镜像不包含 |
| `boot-progress=1` | 正式 args 保留，但当前 line 无解析器（`zzz-boot-progress.patch` 在 UFS bring-up 分支），在正式镜像中 inert | 记录与镜像不一致（无害但需知） |
| `security_bypass` 元数据 | `boot.json` / `payload.json` 尚无该字段，暂时仅 `porting.toml`/`docs/security-bringup.md` 声明 | 待补 |
| 分支保护/流程 | `docs/process.md` 声明分支 + PR + green checks 的临时流程，但 main 尚未启用 branch protection/required checks（owner 需在 GitHub Settings 开启） | 流程风险 |

`docs/security-bringup.md` 第 1 节仍把 AMFI skip patch 列为当前 `patches`，与新门控状态不符；阅读时应以 `remediation.md` 的 clean-main 说明、当前 `profile.toml`、`configs/diagnostic.toml` 与 `board.toml` 为准。

## 5. 跨仓差异、滞后与风险清单

按发现位置汇总（均不修改代码）：

| # | 差异/风险 | 位置 | 影响/建议 |
| --- | --- | --- | --- |
| 1 | 设备仓 `README.md` 仍是模板（Device template、SM8550、iPadOS 17.7.11），末尾附加 IN2020 USB 节 | 设备仓 README | 实际身份看 `board.toml`；应更新 README（维护者后续处理） |
| 2 | DTS 标签与 SoC dtsi 不同步：板级引用 `&intc`/`&ufshc`/`&kgsl`/`&i2c_touch`/`&usb0`/`&pcie0`/`&pcie2`/`&cnss`/`&mdss`/`&dsi_ctrl0`/`&dsi_phy0`/`&tlmm`，`sm8250.dtsi` 未定义；现有标签是 `gic`/`ufs`/`gpu`/`gmu`/`gpu_smmu`/`qupv3_id_0` | 设备 `dts/instantnoodlep.dts` vs SoC `dts/sm8250.dtsi` | 直接 `dtc` 会失败；需同步 SoC/设备 DTS 或补齐节点 |
| 3 | 板级 DTS `memory@80000000` 只有一个 8 GiB `reg`，但 DTS 注释与 `porting.toml memory` 称“三个窗口（0x80000000+0x3bb00000、0x180000000+0x100000000、0xc0000000+0xc0000000）” | 设备 DTS / porting | 记录与 DTS 源码不一致，影响内存映射审阅 |
| 4 | `root_match_volume_uuid`：`board.toml`、主仓 `profiles/os/ios-16.5-20F66/profile.toml`、`os-profiles/.../profile.toml` 为 `95b5ac16-…`；`porting.toml storage` 与 `docs-audit/remediation.md` B3 称 `97a3eb1a-5218-4936-bc85-9574ec2c8cc9` 才是 20F66 OS 卷、`95b5…` 是同一容器内 checksum 无效的 APSB 片段，但审计修正未同步到 `board.toml`/profile | 设备 board/profile/porting/os-profiles | 真正进入 ADT/payload 的是 `board.toml [payload.adt]` 的 `95b5…`；需核实正确根卷 UUID 并统一，否则 root 匹配可能失败 |
| 5 | trust cache 数量：`board.toml` 与 `os-profiles` 快照列 3 个哈希；主仓 iOS 16.5 `profile.toml` 只列 2 个（缺 raw trst `a05cfb08…`） | 设备 vs 主仓 profile | 设备层数组覆盖使最终 payload 用 3 个；profile 本身应补齐或说明 |
| 6 | kernel args 数量文字：`board.toml` 实际 10 项；`porting.toml packaging/storage` 某些句子仍称 11 项 | 设备 board / porting | 记录滞后；以 `board.toml`/`payload.json` 实测为准 |
| 7 | 安全文档新旧不一致：`docs/security-bringup.md`（AMFI patch 仍在当前 patches、4 项 bypass）vs clean-main 整改（AMFI 仅诊断门控、rootauth/CS-attach 在 bring-up 分支） | 设备 docs | 以最新 remediation/profile/board 为准 |
| 8 | `porting-record` 必需 area 表包含 `Cellular`，而设备 `porting.toml` 是 14 个 area（含 `usb-debug`、无 `cellular`） | 主仓 records 文档 vs 设备 record | 文档可能领先/规则对 modem 设备适用；需以当前 checker 版本校验 |
| 9 | 主仓 `components.toml` 没有 `Adreno650`，但 `devices.toml` 某些 SM8250 设备的 `components` 列了 `Adreno650` | 主仓 catalog vs devices.toml | catalog/设备目录不同步；GPU 路线见第 07 章 |
| 10 | `AdrenoMetal.legacy_name = "NativeMetal"` 与官方 `UniXNU/NativeMetal` 同名；旧 `check-native-metal-frontend-host.py` 也带 native-metal 名称 | 主仓 components/scripts/docs | 命名冲突风险；见第 07 章 |
| 11 | 主仓 GPU 文档新旧并存：`docs/xnu/boot-arguments.md` 已写 `UniXNU/NativeMetal` + `NM_V2_*`，而 `docs/porting/gpu.md`、`docs/drivers/adreno-metal.md`、`docs/porting/packaging.md` 仍是 AdrenoMetal/m2v/Turnip | 主仓 docs | 新工作按官方 NativeMetal；不要把旧文档当迁移依据 |
| 12 | `origin/main` 不可独立构建 kernel+payload（缺 KonaUfs bindings、storage ABI audit、PMGR patch） | 设备 `docs-audit/remediation.md` §12 | 合并 UFS/PMGR 主线并加 CI 门禁前，main 构建不可用；见第 2 节 |
| 13 | KonaUfs catalog pin `c68e66d…` 不是当前设备仓 HEAD；`docs/process.md` 记录 5 个未推送 bring-up 提交 | 主仓 catalog / 设备 docs/process | 本地需 `--local-module KonaUfs=../UniXNU-instantnoodlep`；推送后 re-pin |
| 14 | 设备仓 `docs/process.md` 的 catalog 检查使用分叉 `zhangp996/UniXNU`（上游目录无 KonaUfs/QcomXnuUsbDebug） | 设备 workflows/process | 自指风险由 revision 存在性检查缓解；上游收录后切回 |
| 15 | 设备仓 `package/`、`proprietary-files.txt` 为空；`package.sh` 仍是模板（实际通过 `board.toml` 驱动），设备包服务未落地 | 设备仓 | 发布前补专有输入清单和板级包服务 |
| 16 | 设备 `porting.toml` `paths` 中若干 glob（如 `package/*`）指向的目录为空 | 设备 porting | 属 planned 预留路径；勿当作已有实现 |
| 17 | `docs/porting/gpu.md`/`zh` 要求 GPU/显示 PR 更新 `UniXNU/LLM-Docs`，但该仓不在本工作区 | 主仓 docs | 本 Wiki 无法核验 LLM-Docs 中的 native-metal 文档；后续开发者需先拉取 |
| 18 | 主仓 `docs/porting/migration.md` 将 `NativeMetal` 名称映射到 AdrenoMetal；`docs/drivers/repositories.md` 社区表还有社区 `NativeMetal` 仓 | 主仓 docs | 迁移/兼容映射不是官方新 NativeMetal 路线；需按仓库 identity 区分 |
| 19 | 主仓为 shallow/单提交快照并缺少组件子模块；`drivers/QcomXnuUsbDebug` 是 vendored 目录而非子模块 | 本工作区 | 组件内部实现未在快照中；需要 `./unixnu fetch`/本地 WSL 复核 |
| 20 | 三仓当前 checkout 分支均为 `trae/agent-...`，但 HEAD 与各自本地 `main` 指向同一提交；远端 main 是否同步未在本环境核验 | git 状态 | Wiki 结论绑定各仓快照提交；拉取/更新后需复核 |

## 6. 建议的下一步（按依赖顺序）

1. **恢复 main 可构建性**：按既有文档把 KonaUfs 的 `build-virtio-mmio-bindings.py` 支持、`audit-storage-interface-static.py`/`interface-audit.json` 生成和 `sheng-platform-power.patch`/PMGR 守卫合入主线，并在 CI 增加从 clean main clone 的 `build kernel` + `build payload` 检查。
2. **统一 SoC/设备 DTS**：补齐/对齐 `sm8250.dtsi` 的标签、外设节点与板级内存窗口；用 `dtc` 验证后更新 `porting.toml` 的 memory 记录。
3. **统一文档与配置口径**：修 README 模板残留、trust cache 列表、kernel args 数量、UUID 说明、AMFI/security-bringup 文档版本；把设备仓 `package/`/`proprietary-files.txt` 补齐。
4. **固定组件 pin**：推送 KonaUfs 本地 bring-up 提交并更新 catalog；将 SoC 仓发布到 reviewed commit 后替换 `feeds.toml` local 项，去掉临时分叉工作流。
5. **推进安全 Route A**：按 `porting.toml` 的 AMFI Route A 四步实现真实 SM8250 PMGR provider，完成后删除 `patch-amfi-skip-init.py` 并记录 device 证据；随后启用 `XNU_VERIFIED_ROOT_PROBE`、移除 `UfsVrStub.c` 与弱 `boot_progress_poll`，再处理 Image4 占位。
6. **按顺序推进外设**：先解决 power（kona PMIC 节点供触摸/UFS regulator），再 input（S6SY791）、display（AMS678UW01 DSI），然后 GPU（必须走官方 NativeMetal 路线，待 A650 组件/NativeMetal 源码落地并按 `UniXNU/LLM-Docs` 边界设计）、network/audio。
7. **仓库流程**：启用 main 分支保护与必需检查，按 `docs/process.md` 的分支/PR 流程推进。
