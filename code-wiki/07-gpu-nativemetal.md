# 07 GPU 与官方 NativeMetal 路线

本章是 GPU 专题，**以官方 NativeMetal 路线为准**。本章不把旧的 `metal2vulkan` / `AdrenoMetal`（m2v）路线当作目标方案，也不把社区参考仓的内容当作本仓库现状或实现依据。

> **核心结论（快照事实）**
>
> 1. 主仓文档已出现官方 `UniXNU/NativeMetal` 的接口说明（`docs/xnu/boot-arguments.md` 第 139–149 行，`docs/zh/xnu/boot-arguments.md` 对称章节）：按进程读取的 `NM_V2_*` 环境变量，解析点在 `rust/backend-xnu-adreno/src/lib.rs` 与 `objc/NativeAdrenoMetalV2/NativeAdrenoMetalV2.mm`。
> 2. **当前快照只包含旧的 `AdrenoMetal` / metal2vulkan / Turnip 组件体系**：`components.toml` 中只有 `AdrenoMetal`（`legacy_name = "NativeMetal"`，功能为经 metal2vulkan 和 Turnip 的 Metal 前端），没有 `NativeMetal` 规范组件、没有 `NativeAdrenoMetalV2`/`backend-xnu-adreno` 源码或 revision，也没有 A650 组件。
> 3. SoC 仓 `sm8250.dtsi` 的 A650 GPU/GMU/SMMU 节点全部 `disabled`，注释明确 “No catalog component has A650 scope yet”；`sm8250.config` 与设备 defconfig 都未启用 `CONFIG_XNU_NATIVE_ADRENO`；instantnoodlep 的 GPU area 是 `planned`、无组件、无固件 addon、无硬件证据。
> 4. 本 Wiki **没有修改任何代码/配置**；本章只如实标注官方路线与快照现状的差异。

## 1. 官方 NativeMetal 路线（主仓文档可核实部分）

### 1.1 官方仓库与源码路径

主仓 `docs/xnu/boot-arguments.md`【文档】写明：

> These environment variables are read per process by `UniXNU/NativeMetal` and cached on first initialization.

表格列出的解析点有两个源文件：

- `rust/backend-xnu-adreno/src/lib.rs`
- `objc/NativeAdrenoMetalV2/NativeAdrenoMetalV2.mm`

主仓其他文档（`docs/porting/gpu.md`、`docs/drivers/adreno-metal.md`、`docs/drivers/gop-framebuffer.md`、`docs/contributing/documentation.md`、`docs/drivers/repositories.md`）反复要求：GPU/显示开发前先阅读外部仓库 `UniXNU/LLM-Docs` 的当前进度、架构说明（包括 native-metal architecture docs）、已知边界和已证伪方案；提交 GPU/显示 PR 时必须同步更新 `UniXNU/LLM-Docs` 并互链。**本工作区不包含 `UniXNU/LLM-Docs` 与 `UniXNU/NativeMetal` 的源码**，因此本章只能引用主仓内可见的文档接口，不推断 NativeMetal 内部实现细节。

### 1.2 NativeMetal 进程环境变量（官方接口）

以下逐项取自 `docs/xnu/boot-arguments.md` 第 139–149 行（中文版 `docs/zh/xnu/boot-arguments.md` 对称）【文档】：

| 环境变量 | 默认值 | 覆盖/回退方式 | 解析位置 | 用途 |
| --- | --- | --- | --- | --- |
| `NM_V2_COHERENT_CLIENT_IOSURFACE` | 启用（非 compositor 进程） | 设为 `0`、`false`、`FALSE`、`off` 或 `OFF` 关闭 | `rust/backend-xnu-adreno/src/lib.rs` | 当内核报告 `IMPORT_RW_COHERENT` 时，为外部客户端 IOSurface 请求 WB-IS coherent RW import（`WindowServer` 与 `backboardd` 始终禁用） |
| `NM_V2_SKIP_WC_IMPORT_MAINT` | 启用 | 设为 `0`、`false`、`FALSE`、`off` 或 `OFF` 关闭 | `rust/backend-xnu-adreno/src/lib.rs` | 探测内核验证过的 `NativeAdrenoMapFlagRequireUncached` WC/NC import，以跳过提交时冗余的用户态 `dc cvac` |
| `NM_V2_GL_ASYNC_COMMIT` | 关闭（合格 GL 命令缓冲内联提交） | 首字符为 `'1'` 时恢复异步卸载 | `objc/NativeAdrenoMetalV2/NativeAdrenoMetalV2.mm` | 控制合格 OpenGL 命令缓冲是否内联提交（带等待、分段或 shadow 工作的缓冲仍回退 `_submitQueue`） |
| `NM_V2_GCD_COMPLETION` | 关闭（使用专用非 RT executor） | 首字符为 `'1'` 时回退 GCD `_completionQueue` | `objc/NativeAdrenoMetalV2/NativeAdrenoMetalV2.mm` | 控制非实时命令队列的完成回调派发路径 |
| `NM_V2_ZERO_FULL_DESC_SLICE` | 关闭（选择性清零） | 非空且首字符不为 `'0'`（如 `'1'`）时启用整段清零 | `objc/NativeAdrenoMetalV2/NativeAdrenoMetalV2.mm` | 恢复每个 render pass 对整个描述符切片清零，而不是只清活跃槽位 |

接口要点：

- 变量是**按进程读取并在首次初始化时缓存**，不是 boot argument；每个进程首次 GPU 初始化后再次修改环境变量不会生效。
- Rust 侧（`backend-xnu-adreno`）负责与内核 ABI/缓存一致性相关的开关：`IMPORT_RW_COHERENT` 与 `NativeAdrenoMapFlagRequireUncached` 都是内核侧标志，说明官方 NativeMetal 直接使用内核 GPU ABI 报告的一致性能力；文档没有提到它经过 metal2vulkan/Turnip。
- ObjC 侧（`NativeAdrenoMetalV2`）负责 Metal 前端/命令提交与完成回调策略。
- 环境变量名带 `V2`，与旧 `AdrenoMetal` 的 `NATIVE_METAL_SHARED_CACHE_DIR`、`NATIVE_METAL_SINGLE_SAMPLE`、`tu-debug`/`TU_DEBUG`、`metal-flow` 等旧变量/参数属于不同代际，不要混用。

### 1.3 内核侧 GPU 启动参数（现状文档归属 Adreno740）

主仓 `docs/xnu/boot-arguments.md` 第 93–108 行的“GPU driver arguments (Adreno740)”列出了内核侧参数（解析点在 `NativeAdrenoSubmit.cpp`、`NativeAdrenoVm.cpp`、`NativeAdrenoUserClient.cpp`、`NativeAdrenoMemory.cpp`）【文档】：

| 参数 | 默认 | 作用摘要 |
| --- | --- | --- |
| `gpu-preempt=0..2` | `0`（板可传 `2`） | ring 抢占模式：0 单 ring；1 低/后台进 ring 1；2 normal 及更低优先级进 ring 1 |
| `gpu-preempt-min-slice-us=<n>` | `1200`（0..4000） | ring 0 无排队时 ring 1 最小执行片（微秒）；`0` 立即切回 |
| `gpu-impw-seed-skip=0..2` | `2` | 导入表面的提交期 CPU cache clean 跳过策略（`WorkComplete` 的 `dc civac` 始终保留） |
| `gpu-import-rw-coherent=0\|1` | `1` | 允许非 compositor 客户端按条件 opt-in WB-IS coherent RW import |
| `gpu-maint-scoped=0\|1` | `1` | 将导入表面的 cache 维护限定在提交 manifest 内 |
| `gpu-maint-all=0\|1` | `0` | 强制全表 cache 维护并关闭 scoped 与 seed-skip |
| `gpu-status-page=0\|1` | `1` | 暴露只读共享 fence 状态页；`0` 回退 `GetStatus` trap |
| `gpu-fence-wake=0\|1` | `1` | 在 GPU 完成中断中唤醒 fence 等待者；`0` 用定时轮询 |
| `gpu-pool=0\|1` | `1` | 启用内核 GPU 内存池复用 |

这些参数当前在文档与 `Adreno740`（A740/SM8550）页面绑定。主仓 `docs/drivers/adreno740.md` 还描述了 ring 调度、WB-IS/RW coherent import、`NativeAdrenoMapFlagRequireUncached` 探测、两阶段完成回收等行为；这些是内核驱动接口文档。**注意**：当前快照既没有 A650 内核 GPU 驱动，也没有 NativeMetal 组件条目，因此不能把这些参数或 Adreno740 的行为当作“instantnoodlep 可用的实现”。

## 2. 当前快照中的旧组件体系（m2v/AdrenoMetal）

### 2.1 Catalog 现状

`components.toml` 中与 GPU 相关的 7 个条目【代码】：

| ID | 类型 | 功能 | 阶段 | 依赖 | 验证/ABI | 备注 |
| --- | --- | --- | --- | --- | --- | --- |
| `Adreno740` | driver | A740 内核 GPU 驱动 | kernel | `Sm8550Platform`、`AdrenoPM4`、`AdrenoFirmware`、`ArmSmmu4K` | `verified_devices = ["sheng"]`；OS ABI `ipados-17.7.11-21H461` | `hardware = ["Adreno 740", "SM8550"]`；`legacy_name = "NativeAdreno"`；源文件 `NativeAdrenoService.cpp` |
| `AdrenoMetal` | driver | **Metal frontend through metal2vulkan and Turnip** | payload | `Adreno740`、`AdrenoPM4` | `verified_devices = ["sheng"]`；iPadOS 17.7.11、macOS 27.3 | `legacy_name = "NativeMetal"`；源文件 `NativeAdrenoMetalPlugin.mm`、`NativeBridgeMetalFrontend.mm`、`bridge/NativeMetalBridge.rs`；输出 `build/adreno-metal-plugin/NativeAdrenoMetal.bundle`；运行时标识含 `NativeAdrenoMetal`、`libvulkan_freedreno.dylib` |
| `AdrenoPM4` | kit | Adreno PM4 包编码与 A740 命令辅助 | embedded | — | — | 旧栈命令编码 kit |
| `AdrenoFirmware` | kit | Adreno 固件与 HFI 协议支持 | embedded | — | — | 旧栈固件/HFI kit |
| `ArmSmmu4K` | kit | ARM SMMU 4 KiB 页翻译 | embedded | — | — | 底层 SMMU kit（在旧栈中也被 GPU 使用） |
| `AirNir` | kit | AIR shader 翻译支持 | embedded | — | — | 旧栈 shader 翻译 kit |
| `Sm8550Platform` | kit | SM8550 GPU 平台操作 | embedded | `AdrenoFirmware`、`ArmSmmu4K` | — | 仅 SM8550；SM8250 无对应 SoC GPU 平台 kit |

事实核查：

- Catalog 中**没有** `id = "NativeMetal"`；唯一与 NativeMetal 有关的字段是 `AdrenoMetal` 的 `legacy_name = "NativeMetal"`（迁移表 `docs/porting/migration.md` 第 139 行也把官方兼容输入 `NativeMetal` 映射到 `AdrenoMetal`）。
- Catalog 中**没有** `NativeAdrenoMetalV2`、`backend-xnu-adreno`、`UniXNU/NativeMetal` 仓库 URL 或 revision；`feeds.toml`/`unixnu.lock` 也没有它们。
- Catalog 中**没有** `Adreno650`/A650 组件；但主仓 `devices.toml` 部分 SM8250 设备（如 `alioth*`）的 `components` 字段列出了 `Adreno650`【差异】，与当前 `components.toml` 不一致。
- 快照中 `drivers/Adreno740/`、`drivers/AdrenoMetal/`、`kits/AdrenoPM4/` 等目录为空（未检出子模块），因此无法从源码核对旧组件的当前实现，只能依据 catalog 与文档。

### 2.2 旧文档与脚本链路

当前快照中以下位置仍把旧 `Metal → AdrenoMetal → metal2vulkan → Turnip → Darwin KMD → Adreno740 → A740` 作为运行时路径【差异】：

| 位置 | 描述 |
| --- | --- |
| `docs/porting/gpu.md`（及 `docs/zh/porting/gpu.md`） | 明确写出上述运行路径；第 2 节要求 A740 代际匹配；第 156 行提到 `--gpu-addon`、`--owner-trust-cache` 与运行时插件名 `NativeAdrenoMetal`；`tu-debug`、`TU_DEBUG=gmem,nocb`、`metal-flow=1` |
| `docs/drivers/adreno-metal.md` | AdrenoMetal 通过 `MTLAddDevice` 发布设备，AIR 经 metal2vulkan 翻译、SPIR-V 由 Turnip 编译、提交到 Adreno740；针对 `UniXNU/metal2vulkan` fork（`development` 分支），pin 在 `scripts/data/gpu-metal-vulkan-inputs.json`；`NATIVE_METAL_SHARED_CACHE_DIR`、`TU_DEBUG`、`metal-flow`、`NATIVE_METAL_SINGLE_SAMPLE` 等 |
| `docs/drivers/adreno740.md` | A740 内核接口、ring 调度、cache 维护与构建/验证命令；依赖 `Sm8550Platform`/`AdrenoPM4`/`AdrenoFirmware`/`ArmSmmu4K` |
| `docs/porting/packaging.md`（iOS 27 runtime 段） | 仍写“Turnip、AdrenoMetal 从源码构建，CDHash 追加到 owner trust module”，以及 `--gpu-addon` / `--owner-trust-cache` |
| `scripts/build-adreno-metal-bridge.py`、`build-adreno-metal-plugin.py`、`build-turnip-darwin.py`、`build-adreno740-accelerator.py`、`build-metal-vulkan-probe.py`、`package-metal-bridge.py`、`check-metal2vulkan-pin.py`、`check-turnip-*.py`、`make-m2vpack.py`、`make-gpu-addon.py`、`add-gpu-plugin-data.py` | 旧 AdrenoMetal/Turnip/m2v 的构建、检查、addon 打包脚本 |
| `scripts/check-native-metal-frontend-host.py` | 名称含 native-metal，但脚本头部说明其构建的是 **AdrenoMetal 的 bridge**（`drivers/AdrenoMetal/NativeBridgeMetalFrontend.mm`、`bridge/NativeMetalObjects.rs`、`bridge/frontend_host.mm`），通过 MoltenVK 在 host 上验证旧前端；不是 `UniXNU/NativeMetal` 的 V2 前端【差异】 |
| `scripts/build-boot-runtime.py` | 引用 `.cache/gpu-reference/metal2vulkan`、`NativeAdrenoMetal.bundle/.../gpu-build.json`、调用 `make-gpu-addon.py` |
| `scripts/unixnu/runtime.py`、`payload.py` | runtime 支持 `--gpu-addon` + `--owner-trust-cache`，或从源码构建 addon（成对出现/省略）；payload 校验 addon 由 `make-gpu-addon.py` 生成 |
| `docs/drivers/repositories.md` | 官方驱动表只列 `Adreno740`、`AdrenoMetal` 等；community 表/device forks 中可见 `johnpanos/NativeMetal`、`xVanTuring/NativeMetal`、`mouseos/NativeMetal` 等社区仓（与本项目官方路线不是同一实现） |

`docs/xnu/boot-arguments.md` 的 `NM_V2_*` 表格是快照中**唯一**明确写 `UniXNU/NativeMetal` 与 V2 源文件路径的位置；`grep` 未在脚本、profiles、components.toml 中找到 `NativeAdrenoMetalV2` 或 `backend-xnu-adreno` 的代码引用。这证明文档已开始记录新路线，但构建系统/组件目录尚未迁移。

### 2.3 SM8250 / instantnoodlep 的 GPU 现状

| 层 | 实际状态 | 来源 |
| --- | --- | --- |
| SoC DTSI | `gpu@3d00000`（A650.2）、`gmu@3d6a000`（GMU 650.2）、`gpu_smmu@3da0000`（SMMU-500）均 `status = "disabled"`；注释写明没有 catalog 组件具备 A650 范围 | SoC `dts/sm8250.dtsi:74-99` |
| SoC 配置 | 只有注释 “The A650 GPU path is not provided by any catalog component yet” 与 `# CONFIG_XNU_NATIVE_ADRENO is not set` | SoC `configs/sm8250.config` |
| 设备 DTS | 板级 DTS 写了 `&kgsl { status = "okay"; }; &gmu { status = "okay"; };`（但 `sm8250.dtsi` 当前标签是 `gpu`/`gmu`，`kgsl` 未定义，见第 08 章差异） | 设备 `dts/instantnoodlep.dts` |
| 设备 defconfig | `# CONFIG_XNU_NATIVE_ADRENO is not set`；`CONFIG_XNU_NATIVE_AES` 也未启用 | `configs/instantnoodlep_defconfig` |
| Catalog 选择 | 9 个组件中无任何 GPU 相关组件（无 `Adreno*`/`AirNir`/`ArmSmmu4K`/`Sm8550Platform`） | `board.toml [components].include` |
| porting.toml `gpu` area | `status = "planned"`、`components = []`、`inputs = ["Adreno 650 GPU and GMU on SM8250; firmware blobs come from the OS and device image."]`、`limits = ["No GPU driver or firmware addon is built in this revision."]`、`evidence = []`、`next_action = ["Select the GPU component and record the GMU firmware version before enabling the addon."]` | 设备 `porting.toml` |
| 产物 | 无 GPU 驱动归档、无 GPU addon、无 GPU 硬件验证；设备 `package/` 为空（只有 `.gitkeep`） | 设备仓现状 |
| 组件源码 | `drivers/Adreno*`、`kits/Adreno*` 等子模块未检出 | 快照 |

## 3. 官方 NativeMetal 路线与仓库现状的差异清单

| 维度 | 官方 NativeMetal 路线（主仓文档） | 当前快照实际内容 | 差异结论 |
| --- | --- | --- | --- |
| 组件/仓库 | `UniXNU/NativeMetal`（`docs/xnu/boot-arguments.md`）；`docs/contributing/repository.md` 将 `UniXNU/LLM-Docs` 列为 NativeMetal 架构文档所在 | `components.toml` 无 `NativeMetal` 条目；无 repo URL/revision/path；`feeds.toml`/`unixnu.lock` 无记录；`drivers/` 无 `NativeMetal` 目录 | **未落地**：快照未包含官方 NativeMetal 源码/pin/构建配方 |
| 前端源文件 | `objc/NativeAdrenoMetalV2/NativeAdrenoMetalV2.mm`、`rust/backend-xnu-adreno/src/lib.rs` | 只有旧 `AdrenoMetal` 的 `NativeAdrenoMetalPlugin.mm`、`NativeBridgeMetalFrontend.mm`、`bridge/NativeMetalBridge.rs` | **代际不同**：V2 NativeMetal 不存在于快照代码 |
| 进程调优接口 | `NM_V2_COHERENT_CLIENT_IOSURFACE`、`NM_V2_SKIP_WC_IMPORT_MAINT`、`NM_V2_GL_ASYNC_COMMIT`、`NM_V2_GCD_COMPLETION`、`NM_V2_ZERO_FULL_DESC_SLICE` | 旧 `AdrenoMetal` 文档/脚本使用 `NATIVE_METAL_SHARED_CACHE_DIR`、`NATIVE_METAL_SINGLE_SAMPLE`、`TU_DEBUG`/`tu-debug`、`metal-flow` 等 | **仅文档存在**：快照代码/脚本无 `NM_V2_*` 读取点 |
| 前端运行路径 | 文档显示 NativeMetal 的 Rust 后端直接使用内核报告的 `IMPORT_RW_COHERENT` 与 `NativeAdrenoMapFlagRequireUncached` | `docs/porting/gpu.md` 与 `adreno-metal.md` 仍写 `Metal → AdrenoMetal → metal2vulkan → Turnip → Darwin KMD → Adreno740 → A740` | **文档新旧并存**：旧 m2v 路径不是官方目标；不应据此新增 m2v 依赖 |
| 组件命名 | 官方兼容输入 `NativeMetal` 当前被迁移表映射为旧 `AdrenoMetal`（`legacy_name`） | `AdrenoMetal.legacy_name = "NativeMetal"`；`repositories.md` 社区表出现社区 `NativeMetal` 仓 | **命名冲突风险**：`legacy_name`/迁移映射不代表官方 NativeMetal 新实现；引用时需区分仓库 identity |
| 内核 GPU 驱动 | 文档有 NativeMetal 使用的内核标志；内核参数文档归在 `Adreno740`（A740/SM8550） | Catalog 仅有 `Adreno740`（`hardware = Adreno 740, SM8550`）；无 A650 内核驱动；SoC `sm8250.dtsi` A650 节点 disabled | **硬件代际缺口**：SM8250/A650 需要独立的 A650 内核后端，当前未提供 |
| 设备配置 | 官方路线要求选择相应 GPU 组件/内核后端并完成验证 | instantnoodlep 未选 GPU 组件；`CONFIG_XNU_NATIVE_ADRENO` 未开；GPU area `planned`；无 GMU 固件/证据 | **未开始实现**：快照没有任何 instantnoodlep GPU 产物或运行结果 |
| 文档指针 | `docs/porting/gpu.md` 声明 GPU 前必读 `UniXNU/LLM-Docs` 的 native-metal architecture docs | 本工作区未提供 `UniXNU/LLM-Docs`；无法读取其当前进度/架构细节 | **信息缺口**：本章只能依据主仓文档接口，不编造 LLM-Docs 内容 |

**维护结论（不修改代码）**：

1. 在 GPU 相关工作中，将 `UniXNU/NativeMetal` 及其 V2 接口视为官方路线；**不要**把旧 `AdrenoMetal`/m2v/Turnip 当作新工作的基础或验收依据。
2. 当前快照若要推进 instantnoodlep GPU，需要等官方 NativeMetal/A650 相关组件进入 catalog/feeds（或按仓库流程引入并 pin），再在设备仓选择对应组件、更新 650 的 SoC/板级配置、GPU（GMU/固件/时钟/供电/SMMU）输入和验证记录；在此之前 `gpu` area 必须保持 `planned`、无“已通过 GPU”的声明。
3. 本 Wiki 不自行改写 `components.toml`、`profiles`、`board.toml`、DTS 或脚本。

## 4. 社区参考仓（仅作参考）

### 4.1 地址与可访问性核验

- 用户/任务给出的地址：`https://github.com/ye39i2/unixnu-oneplus-8-pro`，分支 `codex/metal-r1-baseline-20261113`。实际探测该账号/仓库路径返回 404，无法访问【差异/参考】。
- 主仓 `devices.toml` 第 1891 行起登记的社区设备条目为：

```toml
name = "instantnoodlep-ye3912"
repository = "ye3912/unixnu-oneplus-8-pro"
revision = "c986bfc0b6108f02647836f2367656b6c9b271f3"
board = "instantnoodlep"
soc = "SM8250"
os_profile = "ipados-17.7.11-21H461"
components = ["ArmDTPlatform", "ArmCpu", "SoftwareAES", "AppleKeyStoreState", "XnuPrelink", "DarwinBoot", "RamBlock", "GopFramebuffer"]
record_state = "invalid"
# record_error = "ye3912/unixnu-oneplus-8-pro/display: invalid evidence kind"
```

  也就是说，主仓目录记录的是 `ye3912`（不是 `ye39i2`）。实际检查 `ye3912/unixnu-oneplus-8-pro`：`codex/metal-r1-baseline-20261113` 分支存在且指向与 `main` 相同的 `c986bfc` 提交【参考】。

### 4.2 该参考快照的内容（只作背景，不采纳）

以下仅根据临时下载的 `ye3912/unixnu-oneplus-8-pro` 分支快照的 README、`support/` 目录、`source-pins.json` 与 `evidence/` 概述；**未复制其代码/配置/常量到本仓库或本 Wiki 的实现建议中**：

- **定位**：其 README 自述为“iPadOS 17.7.11（21H461）、Metal 已在设备运行的 **R1 源码基线**”，镜像是开发源码快照；同时声明“正在另外重建的上游 GPU R2 尚未实测，未混入此版本”。
- **GPU 实现路线**：`source-pins.json` 显示其核心组件固定为 `drivers/Adreno740`、`drivers/AdrenoMetal`（revision `ce5e19e3…`）、`kits/AdrenoFirmware`、`AdrenoPM4`、`ArmSmmu4K`、`AirNir` 等旧组件版本，加上 `support/a650-reference/` 的 A650 本地源码（如 `A650Gmu.c`、`Sm8250AliothMetal.cpp` 等）；`porting.toml gpu` area 为 `implemented`，记录 R48–R59 的 A650 探针/提交过程与 R1 结果，并提到当时使用的 iOS 17 plugin 与 Turnip 以及 R72 addon（`evidence/r72-addon-inputs.json`：addon 哈希、plugin/Turnip CDHash）。**它是旧的 AdrenoMetal/Turnip + A650 参考实现，不是官方 NativeMetal 路线**。
- **硬件结果（该仓自述）**：用户确认 GPU 拷帧后“撕裂没有了，卡顿明显改善”；`evidence/r1-device-result.json` 记录 `gpu_presenter_ready_observed = true`、`gpu_copy_completion_observed = true`，同时明确 `physical_vblank_or_page_flip_verified = false`、`full_stability_accepted = false`、观察到 1 次 `backboardd` watchdog 重启、745 条 `verify_swap` 拒绝日志；该结果仅属于该参考镜像（SHA-256 `493568fd…`），**未在本工作区复现，也不能转移到本项目的 GPU 状态**。
- **边界**：该参考快照的 `source-pins.json` 明确 `r2_included = false`、`binaries_included = false`，并声明外部固件/IPSW/kernelcache/owner policy/Data 未包含；它自身也不是从干净机器重新构建/启动验证的发行包。主仓 `devices.toml` 将其记录标为 `invalid`（display 证据 kind 无效）。
- 其 `porting.toml gpu` 的 `next_action` 与 R1 说明也承认仍未解决 `verify_swap`、初始 `backboardd` watchdog 与帧尾延迟，不能声称稳定 60 FPS 或物理 vblank/page flip。

### 4.3 使用边界

- 该社区仓仅作为**外部进度/现象的背景参考**；不可照搬其 XNU 补丁、A650 源码、addon 哈希、产物路径、寄存器序列、分区/UUID 或启动参数。
- 不可把其 `implemented` 状态与 R1 设备反馈写进本项目的 `porting.toml`、验证记录或 GPU 结论；本项目 instantnoodlep 的 GPU 仍为 `planned`、未实现、未验证。
- 本项目 GPU 架构方向必须遵循官方 NativeMetal 路线；若将来需要参考社区实现，只能作为问题定位的旁证，并在引入任何代码前回到主仓/`UniXNU/LLM-Docs` 核对当前官方接口与许可。

## 5. 给后续维护者的 GPU 检查清单

1. **先读官方来源**：主仓 `docs/xnu/boot-arguments.md` 的 NativeMetal 环境变量章节；外部 `UniXNU/LLM-Docs` 的当前进度与 native-metal 架构说明（本工作区不可用）；确认官方 `UniXNU/NativeMetal` 仓库的 pin 与 LICENSE。
2. **不要在 catalog 里把旧 `AdrenoMetal` 误当作 NativeMetal**：`legacy_name = "NativeMetal"` 是兼容名；新增/选择新路线前先核对 repository identity 与源文件路径。
3. **先解决硬件代际**：SM8250 是 A650；当前 catalog 只有 Adreno740（A740/SM8550）。需要独立的 A650 内核 GPU 后端（含 GMU/CP/SMMU/固件/供电/时钟）与对应 NativeMetal 前端支持，不能直接套用 A740 的 `Sm8550Platform`/固件输入。
4. **检查 SoC/设备配置**：SoC `sm8250.dtsi` 的 GPU/GMU/SMMU 节点目前 disabled；设备 `board.toml` 未选 GPU 组件；`CONFIG_XNU_NATIVE_ADRENO` 未启用。修改这些属于代码/配置变更，需按流程单独提交，不在本 Wiki 范围内。
5. **验证口径**：记录主机可验证项（编译/ABI/静态检查）与真机结果（提交完成、映射/fence、已知图像、Metal 呈现）分开；未实测前保持 `planned`/Draft，不声称通过。
6. **文档同步**：若未来补齐 NativeMetal 迁移，同步更新主仓 `docs/porting/gpu.md`、`docs/drivers/adreno-metal.md`、`docs/drivers/repositories.md`、迁移表与 `docs/xnu/boot-arguments.md`（本快照仍新旧并存），并遵守 GPU/显示 PR 必须更新 `UniXNU/LLM-Docs` 的规定。
