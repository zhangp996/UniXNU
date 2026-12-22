# 03 设备仓 UniXNU-instantnoodlep

工作区：`/workspace/UniXNU-instantnoodlep-zezyylod`（提交 `a234b1c237dcbd916a4bcecbeb9475473ea612ab`，2026-12-11）。

## 1. 设备身份与总体状态

| 项 | 值 | 来源 |
| --- | --- | --- |
| 设备 | OnePlus 8 Pro（IN2020 / `instantnoodlep`） | `board.toml [board]` |
| SoC | Qualcomm SM8250（kona），8 GiB RAM，1440×3168 AMS678UW01 面板（固件扫描输出 1080×2376） | `board.toml [board].description` |
| OS profile | `ios-16.5-20F66`（iOS 16.5 / Darwin 22.5.0 / 源 `xnu-8796.121.2`） | `[board].os_profile` |
| 选定组件（9） | `ArmDTPlatform`、`ArmCpu`、`SoftwareAES`、`XnuPrelink`、`DarwinBoot`、`QcomXnuUsbDebug`、`KonaUfs`、`VerifiedRoot`、`VirtioMmioBlock` | `[components].include` |
| SoC feed | `../UniXNU-sm8250-common`（本地同级目录，未发布前用 `local`） | `feeds.toml` |
| 固件仓 | Mu-Silicium 移植 `uefi-instantnoodlep`（工作流使用 `zhangp996/Mu-Silicium`） | `[firmware]`、`.github/workflows/package.yml` |
| 移植记录 | 14 个 area：9 个 `implemented`（configuration、firmware、cpu、memory、storage、display、packaging、diagnostics、usb-debug）与 5 个 `planned`（input、gpu、network、audio、power） | `porting.toml` |

> **注意**：`README.md` 开头仍是设备模板文本（“Device template”、SM8550、iPadOS 17.7.11），但末尾追加了 IN2020 USB debug 章节；实际配置以 `board.toml`、`porting.toml` 为准。这是已知文档滞后（见 [08-porting-status.md](./08-porting-status.md)）。

## 2. 目录与文件

| 路径 | 说明 |
| --- | --- |
| `board.toml` | 设备配置（schema v2）：组件、kernel、DTS、firmware、bootimg、payload/ADT、userdata、package/os_overrides |
| `porting.toml` | 逐 area 移植记录（status、paths、inputs、configuration、findings、limits、next_action、evidence） |
| `dts/instantnoodlep.dts` | 板级 DTS，`/include/ "sm8250.dtsi"`（来自 SoC 仓 `dts/sm8250.dtsi`） |
| `configs/instantnoodlep_defconfig` | 内核 defconfig（`CONFIG_XNU_*`） |
| `configs/diagnostic.toml` | 诊断构建覆盖（`[build] kernel_args`），只能通过 `--config` 显式叠加 |
| `drivers/KonaUfs/` | 板级 SM8250 UFS 驱动源码（本仓即其仓库源） |
| `os-profiles/ios-16.5-20F66/` | 采集/评审快照（**非构建输入**）：README、PATCH-TRIAGE、PRELINK-RECORD、PAYLOAD-INPUTS、REFERENCE-ADOPTION、profile.toml 等 |
| `docs/process.md` | 分支/评审/porting-record 检查流程；分叉 catalog 的临时说明 |
| `docs/security-bringup.md` | 安全绕过清单与 Route A（PMGR provider）恢复条件 |
| `docs/usb-debug.md` | QcomXnuUsbDebug 接入、SM8250 资源表、补丁与固件决策 |
| `docs-audit/remediation.md` | 2026-12-11 文档审计整改记录（正式/诊断参数隔离、AMFI 补丁门控、buildability 状态） |
| `scripts/package.sh` | 从主仓 `templates/package.sh` 复制的打包入口 |
| `scripts/patch-amfi-skip-init.py` | 对 AMFI 分支的一字补丁（仅诊断门控使用） |
| `scripts/prepare-data-seed-ci.py` | macOS runner 上生成首装 Data seed（挂载 IPSW OS 卷、复制 `/private/var`、写 CA 偏好、扩展 APFS 并打包） |
| `.github/workflows/package.yml` | macOS 26 打包工作流（secret 提供平台种子；上传 1 天期制品） |
| `.github/workflows/data-seed.yml` | 仅生成 Data seed 的工作流 |
| `.github/workflows/porting-record.yml` | `Device documentation` / `Porting record` 检查（分叉 catalog + GitHub API 校验 revision） |
| `patches/xnu/series` | 仅包含 `component:QcomXnuUsbDebug/patches/darwin22/0001...`、`0002...` 两条，且必须最后应用 |
| `package/`、`proprietary-files.txt` | 目前仅 `.gitkeep` 与空头注释；板级包产物尚未加入 |
| `feeds.toml`、`unixnu.lock` | SoC 本地 feed；锁定 Apple 源 commit（XNU 固定为 `c54f35ca…`） |

## 3. `board.toml` 详解

### 3.1 组件与内核

- `[components].include` 列出 9 个；注释说明显示、存储、输入、GPU、无线组件将按 `docs/porting/drivers` 的顺序逐个加入。当前存储已经有 `KonaUfs`，调试有 `QcomXnuUsbDebug`，GPU 未选组件【代码】。
- `[kernel]`：
  - `defconfig = "instantnoodlep_defconfig"`；
  - `config_fragments = ["arch:configs/common.config", "soc:configs/sm8250.config", "os:configs/ios.config"]`；
  - `patch_series` 默认走 `arch:patches/xnu/series`，但 `[os_overrides."ios-16.5-20F66".kernel]` 覆盖为 `arch:patches/xnu-8796/series` → `soc` → `os` → `device`。
- `[device_tree]`：`source = "device:dts/instantnoodlep.dts"`，`include_dirs = ["soc:dts"]`。
- `[os_overrides."ios-16.5-20F66".kernel]` 替换 `[kernel].archives` 列表（数组是替换而非追加），顺序为：
  `build-corecrypto-14.py`、`build-corecrypto-14.py --namespace`、`component:ArmDTPlatform`、`component:ArmCpu`、`component:SoftwareAES`、`component:QcomXnuUsbDebug`、`component:KonaUfs`、`build-ufs-vr-stub.py`、`component:VirtioMmioBlock`、`build-software-aes-bindings.py`、`build-mockfs-fixture.py`、`build-libpthread-kernel.py`。
- 另有 `[os_overrides."ios-16.5-20F66-8796".kernel]`，显式标注实验/非生产，与主 profile 相同 patch_series。

### 3.2 固件与 boot 镜像

| Key | 值 | 说明 |
| --- | --- | --- |
| `[firmware].config` | `instantnoodlep` | 指向 Mu-Silicium `Resources/Configs/instantnoodlep.toml` |
| `[firmware].dsc` | `Platforms/OnePlus/instantnoodlepPkg/instantnoodlep.dsc` | |
| `[firmware].fd` | `Build/instantnoodlepPkg/{target}_CLANGPDB/FV/SILICIUM_UEFI.fd` | FD base/size 由固件配置给出（0x9E400000 / 4 MiB） |
| `[firmware].submodules` | `Binaries`、`Common/Mu`、`Common/Mu_OEM_Sample`、`Silicium-ACPI` | `Mu_Basecore` 经 `{edk2}` 提供 |
| `[firmware].packages` | `{uefi}`、平台包、`Silicium-ACPI`、`Mu`、`Mu_OEM_Sample`、`Silicon/Qualcomm`、`Silicon/Silicium`、`{edk2}`、`{tree}/package`、`{tree}/drivers/DarwinBoot` | |
| `[firmware.defines]` | `ENABLE_SECUREBOOT=0`、`MEMORY_PROTECTION=FALSE`、`SHIP_MODE=FALSE`、`DEVICE_MODEL=0` | 零 vendor DXE 驱动；`SimpleFbDxe` 画到 ABL framebuffer，`KonaKeysDxe` 读 PMIC 按键（按注释） |
| `[bootimg.image].header_version` | `2` | IN2020 ABL 只启动 DT 位于 dtb 字段的 v2 镜像（见主仓 `LOCAL-PATCHES.md`） |
| `base` / `kernel_offset` / `tags_offset` / `pagesize` | `0` / `0x8000` / `0x100` / `4096` | |
| `kernel_compression` | `"none"` | kernel 字段为 raw BootShim + 4 MiB FD |
| `dtb_in_header` / `dtb_offset` | `true` / `0x1f00000` | 与 `dtb_in_header` 配套；否则镜像会回到 fastboot |
| `ramdisk_offset` | `0x2400000` | 128 MiB payload 放在 `0x02400000..0x0a400000`，避开 DTB 的 4 MiB 余量，并低于 `USB30_PRIM` `0x0a600000` |
| `ramdisk_compression` | `"none"` | |
| `cmdline` | `console=ttyMSM0,115200n8 androidboot.hardware=qcom` | Android 侧 cmdline |

### 3.3 Payload 与 ADT

- `[payload]`：FAT 卷标 `IN2020`、菜单超时 20 秒、`tools = true`（Tools → Advanced Logger）、`size_mib = 128`、`loader = "firmware"`、标题 `iOS 16.5`、`panic_screen = true`。
- `trust_cache_sha256` 固定 3 个哈希：`df0f60fd…`、`a05cfb08…`、`501fa23c…`（static、raw trst、Cryptex1）。本目录快照也是 3 个；主仓 `profiles/os/ios-16.5-20F66/profile.toml` 当前只列 2 个（缺 `a05cfb08…`），设备层 `board.toml` 的数组会覆盖 profile 值【差异】。
- `kernel_args` 正式集合（共 10 项）：
  `-v`、`debug=0x14e`、`boot-progress=1`、`-no_slto_panic`、`kextlog=0xfff`、`native-ufs-root=1`、`pmgr=2`、`qcom-usb-debug=1`、`kona-publish-reverse=1`、`build-tag=in2020`。
  注释说明：`boot-progress=1` 在当前 clean line 无解析器（`zzz-boot-progress.patch` 停留在 UFS bring-up 分支），保留以与正式集合一致；诊断开关（AMFI、未验证 root、CS attach、cs_debug、boot-progress=2、diag tag）放在 `configs/diagnostic.toml`，只有 `--config` 时叠加。
- `[payload.adt]`：

| Key | 值 | 用途 |
| --- | --- | --- |
| `chip_id` | `"164"`（0x164 = 356） | SM8250 SoC ID |
| `unique_chip_id` | `"required"` | 平台种子不入库，由 `unixnu.local.toml` / `UNIXNU_UNIQUE_CHIP_ID` / `--unique-chip-id` 提供（示例值不在仓库保存） |
| `owned_memory_size` | `0x100000000`（4 GiB） | DarwinBoot 交给 XNU 的连续窗口（RAM Bank 3 可满足） |
| `panic_log_region` | `0x9F400000:0x800000` | 配合 `CONFIG_XNU_DT_PANIC_REGION` 的 `/pram` + `/chosen embedded-panic-log-size` |
| `loader_inputs` | `false` | 不使用 loader 输入 |
| `root_match_volume_uuid` | `95b5ac16-83b3-4a89-8368-6f44a0bd86d2` | OS 根卷匹配；注意 `porting.toml` 与 `docs-audit/remediation.md` B3 把 `97a3eb1a-5218-4936-bc85-9574ec2c8cc9` 记为 20F66 OS 卷（称 `95b5…` 是同一容器内 checksum 无效的 APSB 片段），但 `board.toml`、主仓 profile 与 `os-profiles/.../profile.toml` 仍写 `95b5…`（见 [08-porting-status.md](./08-porting-status.md) 差异 #4） |
| `packed_data_ramdisk` | `true` | 8 GiB 逻辑 Data seed 以 `DBRDISK1` 打包形式传给 DarwinBoot（避免按 dense 展开超 4 GiB） |
| `psci_method` | `"smc"` | PSCI 调用方式 |
| `ipad_identity` | `false` | 保持 iPhone10,3 / D22 身份 |

- `[userdata]`：`first_lba = 4133800`、`last_lba = 30513146`、`lba_bytes = 4096`，容量约 100.6 GiB。
- `[package]`：`unixnu = "../UniXNU"`；`defconfig` 映射 `"ios-16.5-20F66" = "instantnoodlep_defconfig"`。
- `[os_overrides."ios-16.5-20F66".kernel]` 见 3.1；`[package]`/`os_overrides` 中的 Apple 构建输入（trust cache、Data seed、unique chip id、kernelcache、SDK）均由外部/CI 提供。

## 4. defconfig 与诊断覆盖

`configs/instantnoodlep_defconfig`【代码】：

| 开关 | 值 | 作用 |
| --- | --- | --- |
| `CONFIG_XNU_SOURCE_CORECRYPTO14` | y | 编译/链接源 corecrypto-2023 |
| `CONFIG_XNU_SOURCE_PTHREAD` | y | 编译/注册 libpthread |
| `CONFIG_XNU_ARM_DT_PLATFORM` | y | 链接 `ArmDTPlatform` |
| `CONFIG_XNU_ARMCPU` | y | 链接 `ArmCpu` |
| `CONFIG_XNU_NATIVE_AES` | 未设置（注释禁用） | 其 `NativeAES` 构造函数在实验 prelink 中调用未重定位的 `IOAESAccelerator::IOAESAccelerator`（`0x4A80038`），bring-up 阶段关闭；待 prelink 支持 kernel→component 分支重定位后再启用 |
| `CONFIG_XNU_NATIVE_UFS` | y | 链接 `KonaUfs` |
| `CONFIG_XNU_NATIVE_ADRENO` | 未设置 | GPU 驱动未启用（见第 07 章） |
| `CONFIG_XNU_OWNER_DATA_VOLUME_UUID` | 全零占位 | runtime 阶段 `bind_seed` 用 Data seed 的 APFS UUID 替换 |
| `CONFIG_XNU_DT_PANIC_REGION` | y | 使用 DT panic region，替代 BCM2837 固定地址 |
| `CONFIG_XNU_QCOM_USB_DEBUG` | y | 编译 `libQcomXnuUsbDebug.a`，6 个 XNU 单元加 `-DXNU_QCOM_USB_DEBUG=1`；运行时由 `qcom-usb-debug=1` 启用 |

`configs/diagnostic.toml` 的 `[build] kernel_args` 为：`boot-progress=2`、`build-tag=diag`、`amfi_get_out_of_my_way=1`、`kona-allow-unverified=1`、`kona-cs-attach-nocheck=1`、`cs_debug=1`。注释明确：AMFI 字节补丁是构建开关（`UNIXNU_DIAGNOSTIC_AMFI=1`），不是 boot arg；rootauth/CS-attach 绕过补丁不在 main 线，仍留在 UFS bring-up 分支。

## 5. 板级 DTS

`dts/instantnoodlep.dts` 关键内容【代码】：

- 身份：`compatible = "oneplus,instantnoodlep", "qcom,sm8250", "qcom,kona", "qcom,kona-mtp"`；`qcom,msm-id = <356 131073>`、`qcom,board-id = <65544 0>`；`psci` method `smc`；`cpus.timebase-frequency = 19.2 MHz`。
- 内存：`memory@80000000` 写为 `reg = <0x00 0x80000000 0x02 0x00000000>`（单个 8 GiB 窗口）；注释却写 “three windows as the phone's DT describes them”，与 `porting.toml` 中“三个窗口”的文字相符，但实际 reg 只有一个窗口【差异】。
- 保留内存（`reserved-memory`）：完整列出 `hyp`、`xbl_aop`、`kboot_uboot_logmem`（`0x9fe00000` + 2 MiB）、`smem`、`removed`、各 `pil_*`（camera/wlan/ipa/gsi/gpu/npu/video/cvp/cdsp/slpi/adsp/spss）、`cdsp_secure_heap`、`cont_splash`（`0x9c000000` + 0x2300000）、`disp_rdump`、`dfps_data`、`ramoops@b0000000`、多个动态 `shared-dma-pool`（adsp、sdsp、cdsp、mem_dump、sp、user_contig、qseecom、qseecom_ta、secure_display、cnss_wlan、`linux,cma`、mailbox）与 `no-map` 属性。
- 启用节点：`&i2c_touch`（Samsung S6SY791，IRQ TLMM 39，reset TLMM 38，面板坐标 `0x59f × 0xc60`）、`&ufshc`、`&ufsphy`、`&usb0`、`&pcie0`、`&pcie2`、`&cnss`（wlan-en GPIO 20）、`&mdss`、`&dsi_ctrl0`、`&dsi_phy0`、`&kgsl`、`&gmu`、`&tlmm`；`bt_qca6390` 保持 `disabled`（reset GPIO 21、sw-ctrl GPIO 124）。
- ADT 属性：`&cpu0..3` 标记 `unixnu,adt-compatible = "arm,cortex-a55"`，`&cpu4..7` 为 `"arm,cortex-a77"`；`&intc` 写 `unixnu,adt-name = "intc"`、`#interrupt-cells = <4>`、`redistributor-stride = <0x20000>`，并删除 `interrupts`/`interrupt-parent`（避免 `IODTGetICellCounts` 空指针路径）。

**与当前 SoC DTSI 的静态对照【差异】**：`sm8250.dtsi` 中定义的标签为 `cpu0..7`、`gic`、`gmu`、`gpu`、`gpu_smmu`、`qupv3_id_0`、`ufs`、`ufsphy`；板级 DTS 引用的 `&intc`、`&ufshc`、`&kgsl`、`&i2c_touch`、`&usb0`、`&pcie0`、`&pcie2`、`&cnss`、`&mdss`、`&dsi_ctrl0`、`&dsi_phy0`、`&tlmm` 在该 dtsi 中均未定义（`gic` 与 `intc`、`ufs` 与 `ufshc`、`gpu` 与 `kgsl` 名称不一致）。本快照若直接 `dtc` 该板级 DTS 会报未定义标签；这说明 SoC dtsi 与板级 DTS 的同步尚未完成（可能来自快照裁剪或 WIP）。本 Wiki 只记录现状，不修改代码。

## 6. OS profile 采集目录（仅评审用）

`os-profiles/ios-16.5-20F66/` 的 `README.md` 明确声明：**不是构建输入**，不由任何脚本/工作流读取；真正生效的是 UniXNU 主仓 `profiles/os/ios-16.5-20F66/profile.toml`。二者差异【文档】：

| 项 | 本目录快照 | 主仓权威 profile |
| --- | --- | --- |
| `[payload.runtime] data_gib` | `100`（历史首版） | `8`（交付 seed） |
| `[kernel.prelink] kernel` | `TODO` | `build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837/mach.development.bcm2837.unstripped` |
| `[kernel.prelink] slide` | `TODO` | `-0xdcc000` |
| `[kernel.prelink] roots` | `[]` | 29 个显式 roots（16.5 boot-critical 列表） |
| `data_seed_tool` | `scripts/make-data-seed.py` | runtime builder（`scripts/build-boot-runtime.py`） |
| `trust_cache_sha256` / `root_match_volume_uuid` | 与权威相同 | 与权威相同 |

该目录保留的重要评审材料：

- `PATCH-TRIAGE.md`：xnu-8796/iOS 16.5 补丁集来源与 54 条拆分（44 直接应用 + 6 rebase + 4 8796 专用；3 条丢弃、3 条延后；52/52 实测可应用），说明 10063 arm64 系列不适用于 8796。
- `PRELINK-RECORD.md`：预链接输入、slide 推导（native `__PRELINK_TEXT` 与 kernelcache 原地址差）、roots 闭包校验（30 个可执行组件、7 个 `com.apple.kpi.*` 接口、65,319 个指针绑定）、`early_security_init` 尚未测得、Libm 内联系数表区间 `0xfffffff005b8e054..0xfffffff005b8e520`，以及产物 `kernel.macho`（55,611,392 B，sha256 `aa04059e…`）；同时注明该候选为实验性（`runtime_qualified`/`loadable`/`abi_qualified`/`instruction_relocation_complete` 均为 false）。
- `PAYLOAD-INPUTS.md`：trust cache 三个来源与大小、APFS UUID、IPSW DMG 哈希、payload 尺寸估算（约 54.2 MiB → 128 MiB 卷）、ramdisk 偏移重定位原因、正式 kernel args 的逐项溯源及在 `docs/zh/xnu/boot-arguments.md` 的行号。
- `REFERENCE-ADOPTION.md`：2026-12-10 对参考镜像（10-27 仓）的采纳记录：MemoryMapLib 46 条（33 DDR + 13 MMIO）、DarwinBoot 源码重建差异（1,536 B text + 0x14 data 为 RootPolicies 死代码）、删除的自加区域、iPhone10,3 身份保留、`packed_data_ramdisk` 修复、boot-refpre 系列实机结果摘要（已过绿色交接条 900E，崩溃在内核入口阶段；详见文件后续小节）。

## 7. KonaUfs 与存储路径

- **源码位置**：设备仓 `drivers/KonaUfs/`（`NativeUfs.cpp`、`UfsVrStub.c`、`GccUfs.h`、`SmmuTakeover.h`、`RootLayout.h`、`RootCommands.h`、`RootQueue.h`、`RootWindowRead.h`、`RootTransportLayout.h`、`RootPublication.h`、`RootDiagnostics.h`、`TransferPoll.h` 等）【代码】。
- **catalog 身份**：主仓 `components.toml` 的 `KonaUfs` 条目 `repository = "https://github.com/zhangp996/UniXNU-instantnoodlep.git"`，`path = "drivers/KonaUfs"`，`revision = "c68e66d7e822bad8bbd0ba03b136166d2f12adf2"`，`hardware = ["SM8250 UFS controller at 0x1d84000"]`，`os_abi = ["ios-16.5-20F66"]`，`verified_devices = []`。
- **驱动定位**：`NativeUfs.cpp` 头注释说这是“register probe, not a storage driver”的早期定位，但文件已含大量 bring-up 逻辑：两个 I/O Kit personality（匹配 `qcom,sm8550-ufshc` 兼容串与根设备 `NativeUfsRoot`）、UFS 主机寄存器探测、GPT/root 布局解析（`RootLayout.h` 校验 GPT 头/entry CRC、`userdata` 分区、manifest、窗口与 ext4 魔数）、`hostRead4k`、根卷发布（`kona-publish-reverse=1` 时 OS 先发、SystemOS 后发）、可选 `native-ufs-smmu=1` takeover 规划；默认物理 UFS DMA，不安装 apps-SMMU stream 映射。
- **Bundle 身份**：`Info.plist` 为 `CFBundleIdentifier = org.blu-sharky.NativeUfs`，`OSBundleRequired = Root`，兼容名 `sheng SM8550 UFSHCI`。
- **UFS VR stub**：`UfsVrStub.c` 提供弱 `vr_open`/`vr_open_header`/`vr_verify_block`（直接返回 0，不校验 image/key/nonce/block）与弱 `boot_progress_poll`、弱 `sheng_pmgr_run`，供 `native-ufs-root=1` 路径链接；`scripts/build-ufs-vr-stub.py` 从 `KonaUfs` 目录编译成 `build/ufs-vr-stub/libUfsVrStub.a`，由 `build-xnu-4k-baseline.sh` 在 `XNU_NATIVE_UFS=1` 时 force-load。
- **版本风险**：`docs/process.md` 记录当前 bring-up 在 `drivers/KonaUfs` 上还有 5 个本地提交（`31c35ba`、`0261b27`、`79f89d1`、`c4de1df`、`8babc8c`）叠在 pin `c68e66d` 之上但尚未推送；未推送前需用 `--local-module KonaUfs=../UniXNU-instantnoodlep` 或本地 feed，不能钉一个不存在的 commit。
- **catalog 双条目说明**：`KonaUfs` 在主仓 `components.toml` 存在，而 `qcom usb debug` 也是；但设备 `docs/process.md` 指出现有 upstream `UniXNU/UniXNU` 目录没有这两个条目，工作流临时从 `zhangp996/UniXNU` main 读取 catalog 进行校验，待上游收录后切回可复用工作流。

## 8. QcomXnuUsbDebug（USB CDC-ACM 调试控制台）

【文档：`docs/usb-debug.md`、设备 README】

- **来源与集成**：上游 `FFT-infra/QcomXnuUsbDebug` @ `ab6e3635c4b915c248e04fc042ffaea28026b207`；以普通文件 vendored 到主仓 `drivers/QcomXnuUsbDebug/`（非子模块）；新增 `soc/Sm8250.h`（`QUD_SOC_NAME = "sm8250-instantnoodlep"`）。
- **资源核实（SM8250）**：GCC `0x00100000`+`0x1f0000`；DWC3 wrapper/core `0x0a600000`；apps SMMU `0x15000000`+1 MiB（QSMMUv500，TCU `0x15182000`）；USB stream ID `0`；DMA IOVA 池 `0x90000000`+0x60000000；USB3 GDSC；USB3 core reset index 34（`GCC_USB30_PRIM_BCR = 0xf000`）；5 个 USB 时钟（core/iface/bus_aggr/utmi/sleep + xo）；HS PHY `0x88e3000`、SS PHY `0x88e8000`；第二控制器 `a800000` disabled。CBCR/BCR/GDSCR 偏移取自上游 `gcc-sm8250.c`，属非板级读取，未实机确认。
- **SM8250 vs SM8550**：只增加数据配置与宏（`QUD_GCC_CBCR_REQUIRED=3`、`QUD_GDSC_POWER_BIT_LEGACY`、GDSC 旧式 `GDSCR.PWR_ON` 等），共享代码 `usb/Dwc3.c`、`soc/QcomUsbDmaDomain.c`、`kernel/QcomXnuUsbDebug.c` 未改。
- **补丁**：`patches/darwin22/0001-qcom-usb-debug-console.patch`、`0002-qcom-usb-debug-worker.patch` 在 `xnu-8796.121.2` 上原样通过；6 个 XNU 单元开/关编译均通过；作为 `component:` 条目排在设备 `patches/xnu/series` 末尾（修改 `pe_kprintf`/`debug`/`printf`/`serial_console`/`serial_general`/`bsd_init`）。
- **运行时**：串口名 `QcomXnuUsbDebug`，VID:PID `1209:316d`；`qcom-usb-debug=1` 开日志，`qcom-usb-ctl=1` 开主机控制（status/reboot/screenshot）；panic 结束标记 `QCOM PANIC END`；内建 force-load，不改变 30 个 prelink 组件与 slide `-0xdcc000`。
- **固件策略**：本轮不加 vendor USB DXE，依赖 ABL fastboot gadget 留下的 DWC3 DEVICE 角色、HS PHY、时钟/GDSC；失败时 panic 屏幕输出 `QCOM USB WORKER unavailable phase=… error=…`。当前状态：模块编译、补丁、完整链接/prelink、采集器自检通过；USB 枚举/日志完整性/双向控制**未实机验证**，`components.toml` 也标 `verified_devices = []`。

## 9. 脚本与 CI 工作流

- `scripts/package.sh`：与主仓 `templates/package.sh` 相同；调用 `../UniXNU/unixnu release`（`deps、preflight、patches、build、pack、verify`）并在 `release` 模式生成 `package.manifest.json`，支持 `--check`、`--os`、`--uefi`、`--data-ramdisk`、`--init-data`、`--config` 等参数。
- `scripts/prepare-data-seed-ci.py`：需 macOS root；使用 `hdiutil` 挂载 IPSW 的 OS 卷，复制 `private/var`（保留 uid/gid/模式/时间/符号链接，跳过 `staged_system_apps`），写入 CoreAnimation 偏好（关闭 deep framebuffer / framebuffer compression / IOSurface compression），创建运行期目录，扩展 APFS 容器到目标 GiB，输出 `data.dbr` 与 JSON 元数据。
- `scripts/patch-amfi-skip-init.py`：将 AMFI profile 在 `0x4935914` 的 `bl 0x494e640`（`0x9400634b`）改为函数尾声 `b 0x493586c`（`0x17ffffd6`）；当前仅由 `UNIXNU_DIAGNOSTIC_AMFI=1` 触发（主仓 `kernel.py` 已门控），正式构建不应用。
- `package.yml`：`workflow_dispatch` 选择 OS profile 与是否 `init_data`；checkout 设备仓、`zhangp996/UniXNU`、`zhangp996/UniXNU-sm8250-common@in2020-ci`、`zhangp996/Mu-Silicium`；安装 `dtc llvm lld cmake mtools ipsw` 等并校验工具；校验 secret `UNIXNU_UNIQUE_CHIP_ID` 为 8 位十六进制；运行 `scripts/package.sh --os ... --uefi ../uefi-example`；上传 boot.img、payload.img、kernel.macho、manifest 与可选 `runtime/data.dbr`（1 天保留）。
- `data-seed.yml`：仅用 macOS runner 生成 Data seed；不再 checkout 固件/UEFI；以 secret 的 SHA-256 前 16 位与 OS profile 组成 artifact 名；上传 `data.dbr`、`data.dbr.json`、`seed.log`。
- `porting-record.yml`：`push`/`pull_request` 触发；checkout 分叉主仓 `zhangp996/UniXNU` main 作为 tools；运行 `porting-record.py check --device device --base <base>`；第二步通过 GitHub API 验证所有选中组件的 40 位 revision 存在。这与 `docs/process.md` 的“临时分叉检查”说明一致。

## 10. `porting.toml` 逐 area 状态

| Area | 状态 | 组件 | 摘要 |
| --- | --- | --- | --- |
| `configuration` | implemented | `ArmDTPlatform`、`ArmCpu`、`SoftwareAES`、`XnuPrelink`、`DarwinBoot` | SoC/OS profile、9 个组件选择、覆盖数组、defconfig 与 patch 顺序 |
| `firmware` | implemented | — | v2 boot.img、4 MiB FD @ `0x9E400000`、4 GiB 窗口、panic 日志区、ISP 输入流程 |
| `cpu` | implemented | — | 8 核 A55×4 + A77×4，19.2 MHz，GICv3 `0x17a00000`/`0x17a40000`，PPI/SGI 中断与 IPI |
| `memory` | implemented | — | 8 GiB DRAM（记录称三个窗口）、4 GiB handoff 窗口、保留内存 carveout、动态 DMA 池；apps_smmu 未归 XNU |
| `storage` | implemented | `KonaUfs`、`VerifiedRoot`、`VirtioMmioBlock` | UFS 主机 @ `0x1d84000`、GPT/userdata、持久化 Data 尚未完成、VerifiedRoot 仅占位 |
| `display` | implemented | — | GOP 显示、SimpleFbDxe、1040×2376 配置与面板/扫描输出说明 |
| `input` | planned | — | S6SY791 触摸与 PMIC 供电（当前 blocker） |
| `gpu` | planned | — | GPU/GMU 节点已使能但无组件、`CONFIG_XNU_NATIVE_ADRENO` 未开、无固件 addon |
| `network` | planned | — | QCA6390 Wi-Fi/蓝牙未选组件 |
| `audio` | planned | — | ADSP/音频路由未选组件 |
| `power` | planned | — | PMIC/电池/充电器未移植 |
| `packaging` | implemented | — | 发布脚本、签名/制品、21 页打包记录、CI 工作流 |
| `diagnostics` | implemented | — | Advance Logger、Tools、panic 屏幕/DT panic region、日志位置与检查项、开发参数拆分 |
| `usb-debug` | implemented | `QcomXnuUsbDebug` | 模块接入与镜像构建完成，真机枚举未验证 |

每个 area 的详细 `findings`/`limits`/`next_action` 以 `porting.toml` 为准；关键未决项在 [08-porting-status.md](./08-porting-status.md) 汇总。

## 11. 安全 bring-up 现状

设备仓存在两份需要对照阅读的安全材料：

1. **`docs/security-bringup.md`**（较早的 bring-up 清单）列出 3 个主动绕过 + 1 条未认证存储路径：

| 控制 | 当前状态（该文档） | `security_bypass` | 恢复条件 |
| --- | --- | --- | --- |
| AMFI “No PMGR?” 初始化 | 一字补丁跳过分支 | yes | 真正的 PMGR provider（Route A） |
| VerifiedRoot 块读取 | `UfsVrStub.c` 不校验直接返回成功 | yes | 签名 owner-root policy + 真 VerifiedRoot 归档 |
| Image4 mix-n-match manifest | 占位 `boot-manifest-hash` / `BNCH`，无签名链 | yes | 带真实 manifest 的 owner AP ticket |
| 根卷认证 | `zzz-rootauth-bypass.patch` 把 `FSIOC_KERNEL_ROOTAUTH` 降级为日志 | yes | 签名 root hash + system volume auth blob |

2. **当前 HEAD 的整改状态**（`docs-audit/remediation.md`、主仓 OS profile、`configs/diagnostic.toml`、`board.toml`）【差异】：

- AMFI 跳过补丁已从正式预链接移除，仅 `UNIXNU_DIAGNOSTIC_AMFI=1` 时作为 `diagnostic_patches` 应用；`security-bringup.md` 第 1 节仍写 `patches = [...]`，属于文档滞后。
- rootauth bypass 与 `kona-cs-attach-nocheck` 补丁按记录位于 UFS bring-up 分支，不在 clean main 生成线；`diagnostic.toml` 仍保留 `kona-allow-unverified=1` / `kona-cs-attach-nocheck=1` 参数，但当前 line 没有对应解析点。
- `UfsVrStub.c` 仍存在并被 `build-ufs-vr-stub.py` force-load，`VerifiedRoot` 组件被选择但 `XNU_VERIFIED_ROOT_PROBE` 未开启，真实 probe 未链接；`early_security_init` 在 16.5 profile 中被明确记录为未测得的缺失输入（PRELINK-RECORD）。
- Image4 占位属性与 `security_bypass` 报告字段在记录中仍有说明；`porting.toml` 的 limits/next_action 承认相关限制。
- **结论**：当前快照不能声称任何安全门已“通过”；仍处于 bring-up 绕过/占位状态，且文档内部存在新旧不一致，维护者应以 `porting.toml`、`profile.toml`、`configs/diagnostic.toml` 与审计整改记录的最新描述为准。

## 12. 本仓已知不一致清单

| 项 | 事实 | 影响 |
| --- | --- | --- |
| README 模板残留 | `README.md` 标题/简介仍是 “Device template”、SM8550、iPadOS 17.7.11；而 `board.toml` 是 IN2020/SM8250/iOS 16.5 | 新人易误读，应以 `board.toml` 为准 |
| DTS 起点注释与 `memory` 节点 | DTS 注释称 3 个内存窗口，实际只有一个 8 GiB `reg`；`porting.toml` memory area 也描述多个窗口 | 与实测内存表不一致 |
| DTS 标签缺失 | 板级 DTS 引用 `&intc`、`&ufshc`、`&kgsl`、`&i2c_touch`、`&usb0`、`&pcie0`、`&pcie2`、`&cnss`、`&mdss`、`&dsi_ctrl0`、`&dsi_phy0`、`&tlmm`，在当前 `sm8250.dtsi` 中未定义 | 直接用当前 SoC 仓编译板级 DTS 会失败；SoC/DTS 同步待补 |
| UUID 记录冲突 | `board.toml`、主仓/设备 OS profile 为 `95b5ac16-…`；`porting.toml storage` 与 `docs-audit/remediation.md` B3 写 `97a3eb1a-…` 是 20F66 OS 卷，并称 `95b5…` 是同一容器内 checksum 无效的 APSB 片段；`PAYLOAD-INPUTS.md` 也说明 OS UUID 取 `[payload.adt] root_match_volume_uuid` | 审计修正只落到了记录/文档，真正驱动 root 匹配的 `board.toml`/profile 仍是旧值；需核实并统一（本 Wiki 不修改） |
| kernel args 数量 | `board.toml` 实际 10 项；`porting.toml` packaging/storage 文字称 11 项 | 记录滞后 |
| 安全文档版本 | `docs/security-bringup.md` 与 `docs-audit/remediation.md`、当前 profile/board 状态不一致 | 以最新整改与当前配置为准 |
| trust cache 列表数量 | 设备 `board.toml` 与 `os-profiles` 快照列 3 个；主仓 iOS 16.5 profile 列 2 个（少 raw trst `a05cfb08…`） | 设备层覆盖使实际 payload 仍用 3 个，但 profile 记录不一致 |
| KonaUfs pin | 组件 pin 为 `c68e66d…`，本地 bring-up 有 5 个未推送提交 | 直接从 pin 构建缺少 bring-up 改动，需 local-module |
| `package/` 为空 | 只有 `.gitkeep`；设备级包脚本/产物未在快照 | 设备包服务（如 brightness/buttons 等）尚未落地 |
| `proprietary-files.txt` 为空 | 固件/专有输入未登记 | 发布前需补充可追溯来源 |
