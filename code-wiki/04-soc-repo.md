# 04 SoC 仓 UniXNU-sm8250-common

工作区：`/workspace/UniXNU-sm8250-common-wgpi7nuf`（提交 `3481a8bfd60fb9f8cefe5cfdf402b64c8b303b1e`，2026-10-28）。

## 1. 定位与仓库内容

SoC 仓只承载 **SM8250 / SM8250-AC（kona）跨板共享** 的事实与资源：CPU 拓扑、GICv3、timer 频率、外设寄存器块、共享 config fragment、共享 XNU patch series 与 kit 挂载点。板级内存图、保留内存、分区几何、外设使能和组件选择属于设备仓【代码/文档】。

仓库非常精简：

| 文件 | 内容 |
| --- | --- |
| `soc.toml` | `schema_version = 2`；SoC 名称、描述、硬件来源、Linux 参考 revision、默认组件 include |
| `dts/sm8250.dtsi` | Kona 共享设备树源 |
| `configs/sm8250.config` | 共享内核配置片段（当前仅一条注释与 `# CONFIG_XNU_NATIVE_ADRENO is not set`） |
| `patches/xnu/series` | 空（仅注释：kona 不需要 arm64/OS 系列之外的额外 XNU 补丁） |
| `kits/` | `.gitkeep`（无 SoC 专属 kit） |
| `README.md`、`AGENTS.md` | 仓库说明与工作规范（要求 `soc.toml` 与 `sm8250.dtsi` 保持一致，并记录每个地址的测量来源） |

`soc.toml` 关键字段【代码】：

```toml
schema_version = 2

[soc]
name = "sm8250"
description = "Qualcomm SM8250 / SM8250-AC (kona): Kryo 585, Adreno 650, UFS 3.0"
hardware_source = "IN2020 stock boot_a + dtbo_a"
source_repository = "https://github.com/torvalds/linux"
source_revision = "06090c9b622a7e1f797e775db4c035e0d779b76e"

[components]
include = ["ArmCpu", "ArmDTPlatform"]
```

含义：

- 主要硬件证据来自 IN2020 原厂 `boot_a`/`dtbo_a`；地址在驱动消费前还要与板级设备树交叉核对（注释明确说明）。
- `source_repository`/`source_revision` 记录 Linux 上 SM8250 事实的上游参考版本。
- 默认只选择所有 kona 板都需要的 `ArmCpu` 与 `ArmDTPlatform`；存储、显示、输入、GPU 等由板级仓按自身探针结果追加。

## 2. `dts/sm8250.dtsi` 资源清单

根节点 `compatible = "qcom,sm8250"`，`#address-cells = <2>`、`#size-cells = <2>`、默认 `interrupt-parent = <&gic>`【代码】。

| 模块 | 标签 | 地址/参数 | 兼容串/属性 | 状态与备注 |
| --- | --- | --- | --- | --- |
| CPU | `cpu0..cpu7` | MPIDR `0x0/0x100/0x200/0x300`、`0x400..0x700` | `cpu0..3` = `arm,cortex-a55`（Kryo 585 Silver）；`cpu4..7` = `arm,cortex-a77`（Gold / Gold Prime） | 全部启用；`cpus.timebase-frequency = 19200000`（19.2 MHz） |
| PSCI | `psci` | — | `arm,psci-1.0`，`method = "smc"` | 次核启动 |
| GICv3 | `gic: interrupt-controller@17a00000` | distributor `0x17a00000+0x10000`；redistributor `0x17a60000+0x100000`；`#interrupt-cells = <4>`；`redistributor-stride = <0 0x20000>`；`unixnu,adt-name = "intc"` | `arm,gic-v3` | 注释说明 1 个 64 KiB distributor + 8 个 128 KiB redistributor |
| UFS 3.0 主机 | `ufs: ufshc@1d84000` | `ufs_mem` `0x1d84000+0x3000`；`ufs_ice` `0x1d90000+0x8000`；中断 SPI `265`（`<0 265 4 0>`）；`unixnu,adt-name = "ufshc"` | `qcom,sm8250-ufshc`, `qcom,ufshc` | `status = "disabled"`；ICE 窗口与 host 中断来自 kona 板实测（HEAD 提交信息） |
| UFS PHY | `ufsphy: phy@1d87000` | `0x1d87000+0x1000` | `qcom,sm8250-qmp-ufs-phy` | `status = "disabled"` |
| GPU（Adreno 650） | `gpu: gpu@3d00000` | `kgsl_3d0_reg_memory` `0x3d00000+0x40000`、`cx_mem` `0x3d9e000+0x1000`、`cx_dbgc` `0x3d61000+0x800`；`iommus = <&gpu_smmu 0 0x401>` | `qcom,adreno-650.2`, `qcom,adreno` | `status = "disabled"`；注释明确“No catalog component has A650 scope yet”（见第 4 节） |
| GMU | `gmu: gmu@3d6a000` | `gmu` `0x3d6a000+0x30000`、`rscc` `0x3de0000+0x10000`、`gmu_pdc` `0xb290000+0x10000`、`gmu_pdc_seq` `0xb490000+0x10000`；`iommus = <&gpu_smmu 5 0x400>` | `qcom,adreno-gmu-650.2`, `qcom,adreno-gmu` | `status = "disabled"` |
| GPU SMMU | `gpu_smmu: iommu@3da0000` | `0x3da0000+0x10000`；`#iommu-cells = <2>`；`#global-interrupts = <2>` | `qcom,sm8250-smmu-500`, `qcom,adreno-smmu`, `arm,mmu-500` | `status = "disabled"` |
| QUPv3 wrapper 0 | `qupv3_id_0: geniqup@9c0000` | `0x9c0000+0x6000`；`simple-bus` 子节点由板级选择 | `qcom,geni-se-qup` | `status = "disabled"`；注释说明串行引擎（含触摸可能使用的 GENI）在此 |

补充观察【代码/差异】：

- dtsi 中没有 `tlmm`、`i2c_touch`、`mdss`、`dsi_ctrl0`、`dsi_phy0`、`usb0`、`pcie0`、`pcie2`、`cnss` 等节点的定义；板级 DTS 却引用它们（见 [03-device-repo.md](./03-device-repo.md) 第 5 节与 [08-porting-status.md](./08-porting-status.md)）。
- dtsi 的 GIC 标签是 `gic`（带 `unixnu,adt-name = "intc"`），而板级 DTS 使用 `&intc`；UFS 标签是 `ufs`，板级使用 `&ufshc`；GPU 标签是 `gpu`，板级使用 `&kgsl`。这说明两仓 DTS 在快照中未完全对齐，实际构建前需要对齐标签或补充节点。
- GPU 节点 `status = "disabled"` 与 `configs/sm8250.config` 的 `# CONFIG_XNU_NATIVE_ADRENO is not set` 一致：SoC 层尚未提供 A650 组件的接入能力。

## 3. 配置与补丁

- `configs/sm8250.config`【代码】：

  ```ini
  # Shared SM8250 kernel configuration. The device defconfig is applied after this fragment.
  # The A650 GPU path is not provided by any catalog component yet.
  # CONFIG_XNU_NATIVE_ADRENO is not set
  ```

  它由设备仓 `board.toml [kernel].config_fragments` 以 `soc:configs/sm8250.config` 引入，位于 `arch:configs/common.config` 之后、`os:configs/ios.config` 与 defconfig 之前。当前内容几乎为空，说明 SoC 层还没有 kona 专属内核开关；GPU 明确标记未启用。
- `patches/xnu/series`【代码】：只有注释说明为空，设备 patch series 中 `soc:patches/xnu/series` 仍会按约定被解析，但不会追加补丁。
- `kits/`：无共享 kit；Adreno/SMMU/GPU 等 kit 目前由主仓/组件仓提供（详见 [06-component-catalog.md](./06-component-catalog.md)）。

## 4. 与 GPU / NativeMetal 的关系

SoC 仓对本任务 GPU 章节的重要性在于：**它如实记录了 SM8250 的 Adreno 650 硬件资源，但明确未提供 A650 驱动/组件接入**：

- `sm8250.dtsi` 给出 A650 的 GPU/GMU/GPU SMMU 寄存器、中断/IOMMU phandle 与兼容串，但三者均 `disabled`；
- 注释写明 “No catalog component has A650 scope yet, so the board leaves them disabled”；
- `sm8250.config` 同样注明 “The A650 GPU path is not provided by any catalog component yet” 并关闭 `CONFIG_XNU_NATIVE_ADRENO`；
- 设备仓 `porting.toml` 的 `gpu` area 状态为 `planned`，`components = []`，`findings` 记录“kgsl/gmu 在 DT 被使能，但 `CONFIG_XNU_NATIVE_ADRENO` 未设置且未选 GPU 组件”。
- 主仓 `devices.toml` 中少数其他 SM8250 设备条目（如 `alioth*`）列出了 `Adreno650` 组件，但当前 `components.toml` 中并无 `Adreno650` 条目【差异】；这进一步说明该快照的 catalog/设备目录/SoC 仓处于不同步状态。

因此在本快照中，**官方 NativeMetal 路线所需的 A650 原生 GPU 后端/组件尚未在 SoC 仓或 catalog 中落地**；本 Wiki 不把社区参考仓的 A650 参考实现当作 SoC 仓内容。详见 [07-gpu-nativemetal.md](./07-gpu-nativemetal.md)。

## 5. 边界与扩展规则

按 SoC 仓 `AGENTS.md` 与主仓文档：

1. **共享资源归 SoC 仓**：CPU 拓扑、GICv3、timer、控制器寄存器块、共享 config fragment、共享 XNU patch series、共享 kit。板级线序、内存映射、分区几何、外设使能与组件选择留在设备仓。
2. **`soc.toml` 与 `sm8250.dtsi` 必须一致**：新增节点/地址时同时更新两处，并记录测量来源（原厂 boot/dtbo、实机 FDT、sysfs 或 Linux 上游 revision）。
3. **地址核验**：每个地址在驱动使用前要由设备仓对板级设备树确认；不能把“猜测值”写进共享 dtsi。
4. **板级 DTS 通过 `/include/ "sm8250.dtsi"` 复用**，并在自己仓内补充板级节点、保留内存和使能策略；`device_tree.include_dirs = ["soc:dts"]` 由设备仓 `board.toml` 指定。
5. **新增 SoC 级操作/驱动**应放到组件仓，由 `soc.toml`/profile 选择；不要在 SoC 仓复制可复用驱动源码。

## 6. 验证方式

由于共享 dtsi 需要与板级 DTS 联合编译，常用检查（来自主仓 `docs/porting/platform.md` 与 SoC AGENTS）：

```sh
# 在包含 SoC 仓与设备仓的目录布局中
SOC_DTS=/path/to/UniXNU-sm8250-common/dts
BOARD_DTS=/path/to/UniXNU-instantnoodlep/dts/instantnoodlep.dts
dtc -I dts -O dtb -i "$SOC_DTS" -o /tmp/instantnoodlep-hardware.dtb "$BOARD_DTS"
dtc -I dtb -O dts /tmp/instantnoodlep-hardware.dtb
```

检查点：

- `reg`、`ranges`、phandle、中断号和 `status`；板级引用与 dtsi 标签必须匹配。
- 用实机 `/proc/device-tree` 或 bootloader 传入的 FDT 核对地址与中断（`soc.toml` 的 `hardware_source`）。
- 新改 SoC dtsi 后重新跑设备仓 `unixnu status --json` 与 `build kernel`，确认 `ArmCpu` 发布的 GIC/CPU 拓扑与 ADT 一致。

> 本快照未执行上述 `dtc` 检查；按静态对照，当前板级 DTS 存在未定义标签（见第 2 节），预期需要先解决 SoC/设备 DTS 同步问题。本 Wiki 不修改仓库代码。
