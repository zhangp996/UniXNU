# 参考镜像 DarwinBoot 前段对齐记录（2026-12-10）

参考镜像：`/opt/in2020/boot/boot-gpudiag8.img`（已验证进入 iPadOS 17 用户态）。
本轮只改仓库与构建产物，不上机；内核/payload 仍是 iOS 16.5（kernel.macho
`5041a6d1…`、Data seed `58456fb4…`）。产物 `/opt/in2020/boot/boot-refpre.img`。

## 0. 结论摘要

- 参考 FD（4 MiB，sha256 `9b9621ef…`）的内层 FV 有 **39** 个 FFS；本轮重建的
  设备 FV 有 **55** 个，**参考的 39 个全都在**（missing 0），多出 16 个是本设备的
  USB/AdvancedLog/RamManager/ACPI/BDS-UI 与开机图，属于内核前设备驱动，不替换。
- 参考 MemoryMapLib 表共 **46** 条，含 `RAM Bank 2`（0xC0000000，3 GiB）和
  `RAM Bank 3`（0x180000000，4 GiB）；`DXE Heap` 真实起止为
  **0x9E800000..0x9F000000（8 MiB）**。这就是 4 GiB 窗口的来源：`RAM Bank 3`
  正好是 0x1_80000000..0x2_80000000 的 4 GiB 连续 conventional 区间。
- 本地 `drivers/DarwinBoot` 的 **+199/-18 已全部撤回**（`git checkout`）。实测：
  撤回前后构建出的 DarwinBoot PE 完全相同（40,960 B，sha256 `d8cff122…`），说明
  交付过的 `boot-audit.img` 里本来就没有那批诊断补丁；参考 PE
  （22,016 B，`686f72d7…`）是更早的上游特性集（有 RootPolicies/VROOTB01，
  无 window-auto / darwinboot-memory-excluded / loader-inputs / outside / DT
  区域规范化）。因此“参考 ≈ 当前上游”这一前提不成立，详见 §2/§3。
- `MemoryMapLib` 已换成参考的 DDR 表（33 条，逐字段一致），删掉本地
  `Kernel`、第二份 `DXE Heap`（0xB0000000）以及参考没有的 `Sched Heap`/
  `FV Region`/`ABOOT FV`/`SEC Heap`/`MMU PageTables`/`Log Buffer`/`Info Blk`/
  `DBI Dump`/`MPSS EFS`/`TZApps Reserved`/`PIL Reserved`；保留设备自身的
  IMEM 与 MMIO/TLMM 窗口（内核前驱动需要）。
- ADT `/chosen`：`darwinboot-memory-size = 0x1_0000_0000`（4 GiB），
  `dram-base/size = 0x80000000/0x2_0000_0000`（8 GiB）；占位符为 `RAMDisk` +
  `TrustCache`（dense RAMDisk，无 GpuAddon）。参考是 `PackedRAMDisk` +
  `TrustCache` + `GpuAddon`，见 §6。
- 16.5 的 trust cache 是 Apple v2 裸格式（`02 00 00 00` + uuid + count +
  24 B 条目，2759 条）。上游 `ValidTrustCaches` 只认 fileset 容器，所以**没有**
  继续改 DarwinBoot，而是在 payload 侧把 IMG4 解包并包成
  `u32 count / u32 offset[] / 每条 v2 cache`；转换后 66,265 B → 66,248 B，
  sha256 `96f873df…`，条目数/偏移/排序全部校验通过（§7）。

## 1. 参考 FD 与内层 FV

| 项 | 值 |
| --- | --- |
| FD 路径/大小 | `boot-gpudiag8.img` 的 kernel 字段 = 112 B BootShim + 4,194,304 B FD |
| FD sha256 / md5 | `9b9621ef74317ace6834824a2e15d746586b0f7c0a137ed39d3fabf038ef8da1` / `162131943be8f16baa3d43b8c64b1ff6` |
| kernel 字段大小/sha256 | 4,194,416 B / `44007625ebaaba0bfa53ed58495500d2c962887fd64cf3b5479afc96d5e3ccd5` |
| 外层 FFS | pad(F0,44) + `9affb503…`(SEC,type 03,53,128 B) + `9e21fd93…`(LZMA FV,type 0b,248,377 B) |
| 内层 FV | 1,155,072 B（LZMA 解出），GUID 8c8ce578…（FFS3） |
| 内层 FFS 数 | 39 |

参考 DarwinBoot：FFS 偏移 `0x19e98`、FFS 22,070 B、PE32 段 22,016 B、
PE sha256 `686f72d75c0281648705694bc7b4217b4d89432d1aac04cbb1beabde6fe93391`
（任务给的 “PE 22,042 B / `686f72d7…`” 是 FFS 头之后的 PE+UI 26 B 联合体；
`db-ref.efi` 就是这 22,042 B）。

## 2. 与我们 FD 的逐条对比

| FD | 内层 FV | FFS 数 | DarwinBoot FFS/PE | PE sha256 |
| --- | --- | --- | --- | --- |
| 参考 `boot-gpudiag8` | 1,155,072 B | 39 | 22,070 / 22,016 | `686f72d7…` |
| 旧 `boot-audit.img`（99 驱动全量版） | 6,250,496 B | 99 | 0x44e5d0, 41,014 / 40,960 | `d8cff122…` |
| 本轮 `boot-refpre.img`（55 驱动精简版） | 2,777,096 B | 55 | 0xfd568, 41,014 / 40,960 | `d8cff122…` |

- 参考的 39 个 FFS **全部**存在于本轮 FV（GUID 一一对应）；本轮多 16 个：
  `UsbBusDxe`、`UsbKbDxe`、`UsbMassStorageDxe`、`AdvancedLogDxe`、`RamManagerDxe`、
  `AcpiTable`(raw)、`BootGraphicsResourceTableDxe`、`SetupBrowser`、
  `BootManagerMenuApp`、`MsBootPolicy`、`UFPLoader`、`ufpdevicefw`、
  `MassStorage`(app)、`BootLogo.bmp`、`NoBootOS.bmp`、`MassStorage.bmp`。
- 同 GUID 的 PE 哈希全部不同（重新编译），属正常构建差异；驱动集合是超集，
  不需要为了“参考”删本设备驱动。
- 关键更正：旧 `boot-audit.img` 的 DarwinBoot PE 与本轮撤回补丁后的 PE **完全
  相同**（`d8cff122…`）。也就是说 +199/-18 从未进入该产物；参考 PE 的 22 KB
  不是“去掉诊断”就能得到，见 §3。

## 3. `drivers/DarwinBoot` 的改动与结果

- 本地 diff：`DarwinBootPkg/Driver/DarwinBoot.c` +199/-18，内容为
  `Print()`/`DiagDraw()` 诊断、内存 map dump、10–20 s `Stall`、
  `AllocateMaxAddress`/`AllocateAnyPages` 回退，以及 `ValidTrustCaches` 里对
  Apple v2 裸格式的额外接受分支。**已 `git checkout` 全部撤回**，子模块回到
  上游 HEAD `59fcf5d`（Merge PR #8, 2026-12-04），`git status` 干净。
- 撤回后重建：DarwinBoot PE 40,960 B、sha256 `d8cff122…`，与撤回前产物一致。
  结论：这批补丁影响的是源码树与可复现性，不影响交付镜像里的 PE。
- 参考 PE（22,016 B）特性集：有 `RootPolicies`/`VROOTB01`；
  无 `window-auto`、`darwinboot-memory-excluded`、`darwinboot-loader-inputs`、
  `darwinboot-memory-outside`、`cont_splash_region`/PIL 区域名等。公开历史里
  最接近的提交是 `3c75734`/`8544957`，本地重建均为 20,992 B（与参考差 1,024 B，
  多出 .text 512 B + .data 512 B），没有找到字节一致的提交。
- 处理决定：**保留上游 HEAD 源码**（与本仓库同一 checkout 构建出的 UniXNU
  loader app 的 `UniXNULoader` ABI 必须匹配；单独回退 DarwinBoot 到 10 月版本
  会与当前 app 的握手协议不一致）。对参考行为的对齐放在内存表、窗口值和 ADT
  占位符上——这些才是本轮窗口问题的直接变量。字节级一致的 DarwinBoot 列为
  遗留项（需要同时回退 app，或拿到参考二进制对应的确切提交）。

## 4. 参考 MemoryMapLib 区域表（46 条，从参考 SEC PE 按 72 B 记录精确解出）

记录布局（`MemoryMapLib.h`，实际编译 sizeof=0x48）：
`Name[32]`、`Address u64`、`Length u64`、`HobOption u32`、`ResourceType u32`、
`ResourceAttribute u64`、`ArmAttributes u32`、尾部 4 B（MemoryType/对齐）。
Type 列用已验证的 `HobOption/ResourceType`（与源码逐条对上）。

| 1 | HYP | 0x80000000 | 0x600000 | AddMem/SYS_MEM | 0x703c07 | WRITE_BACK_XN |
| 2 | XBL AOP | 0x80700000 | 0x160000 | AddMem/SYS_MEM | 0x703c07 | WRITE_BACK_XN |
| 3 | AOP CMD DB | 0x80860000 | 0x20000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 4 | SMEM | 0x80900000 | 0x200000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 5 | Removed Region | 0x80b00000 | 0xcd00000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 6 | PIL Camera | 0x8dc00000 | 0x500000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 7 | PIL WLAN FW | 0x8e100000 | 0x100000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 8 | PIL IPA FW | 0x8e200000 | 0x10000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 9 | PIL IPA GSI | 0x8e210000 | 0xa000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 10 | PIL GPU | 0x8e21a000 | 0x2000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 11 | PIL NPU | 0x8e300000 | 0x500000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 12 | PIL Video | 0x8e800000 | 0x500000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 13 | PIL CVP | 0x8ed00000 | 0x500000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 14 | PIL CDSP | 0x8f200000 | 0x1400000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 15 | PIL SLPI | 0x90600000 | 0x1500000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 16 | PIL ADSP | 0x91b00000 | 0x2500000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 17 | PIL SPSS | 0x94000000 | 0x100000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 18 | CDSP Secure Heap | 0x94100000 | 0x4600000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 19 | Display Reserved | 0x9c000000 | 0x2300000 | AddMem/MEM_RES | 0x703c07 | WRITE_THROUGH_XN |
| 20 | DFPS Data | 0x9e300000 | 0x100000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 21 | UEFI FD | 0x9e400000 | 0x400000 | AddMem/SYS_MEM | 0x400703c07 | WRITE_BACK_XN |
| 22 | DXE Heap | 0x9e800000 | 0x800000 | AddMem/SYS_MEM | 0x700703c07 | WRITE_BACK_XN |
| 23 | Free Low | 0x98700000 | 0x3900000 | AddMem/SYS_MEM | 0x700703c07 | WRITE_BACK_XN |
| 24 | Panic Log | 0x9f400000 | 0x80000 | AddMem/SYS_MEM | 0x703c07 | WRITE_BACK_XN |
| 25 | Free Mid Low | 0x9f040000 | 0x3c0000 | AddMem/SYS_MEM | 0x700703c07 | WRITE_BACK_XN |
| 26 | Free Mid High | 0x9f480000 | 0x980000 | AddMem/SYS_MEM | 0x700703c07 | WRITE_BACK_XN |
| 27 | Free High | 0xa0000000 | 0x10000000 | AddMem/SYS_MEM | 0x700703c07 | WRITE_BACK_XN |
| 28 | Free Tail | 0xb0400000 | 0xb700000 | AddMem/SYS_MEM | 0x700703c07 | WRITE_BACK_XN |
| 29 | RAM Bank 2 | 0xc0000000 | 0xc0000000 | AddMem/SYS_MEM | 0x700703c07 | WRITE_BACK_XN |
| 30 | RAM Bank 3 | 0x180000000 | 0x100000000 | AddMem/SYS_MEM | 0x700703c07 | WRITE_BACK_XN |
| 31 | UEFI Stack | 0x9f000000 | 0x40000 | AddMem/SYS_MEM | 0x400703c07 | WRITE_BACK_XN |
| 32 | UBoot Log | 0x9fe00000 | 0x200000 | AddMem/SYS_MEM | 0x703c07 | WRITE_BACK_XN |
| 33 | Ram Oops | 0xb0000000 | 0x400000 | AddMem/MEM_RES | 0x400 | UNCACHED_UNBUFFERED_XN |
| 34 | GIC | 0x17a00000 | 0x100000 | AddDev/MMAP_IO | 0xb00000400 | NS_DEVICE |
| 35 | UFS | 0x1d84000 | 0x100000 | AddDev/MMAP_IO | 0xb00000400 | NS_DEVICE |
| 36 | GCC | 0x100000 | 0x200000 | AddDev/MMAP_IO | 0xb00000400 | NS_DEVICE |
| 37 | QUPV3 | 0x9c0000 | 0x100000 | AddDev/MMAP_IO | 0xb00000400 | NS_DEVICE |
| 38 | GPU SMMU | 0x3da0000 | 0x10000 | AddDev/MMAP_IO | 0xb00000400 | NS_DEVICE |
| 39 | SECURITY CONTROL | 0x780000 | 0x7000 | AddDev/MMAP_IO | 0xb00000400 | NS_DEVICE |
| 40 | PRNG CFG | 0x10d0000 | 0x10000 | AddDev/MMAP_IO | 0xb00000400 | NS_DEVICE |
| 41 | TCSR | 0x1fc0000 | 0x30000 | AddDev/MMAP_IO | 0xb00000400 | NS_DEVICE |
| 42 | PERIPH SS | 0x8800000 | 0x200000 | AddDev/MMAP_IO | 0xb00000400 | NS_DEVICE |
| 43 | IPC ROUTER | 0x400000 | 0x100000 | AddDev/MMAP_IO | 0xb00000400 | NS_DEVICE |
| 44 | USB | 0xa600000 | 0x4000000 | AddDev/MMAP_IO | 0xb00000400 | NS_DEVICE |
| 45 | PMIC ARB OBS | 0xe600000 | 0x100000 | AddDev/MMAP_IO | 0xb00000400 | NS_DEVICE |
| 46 | PMIC ARB INTR | 0xe700000 | 0xa0000 | AddDev/MMAP_IO | 0xb00000400 | NS_DEVICE |

要点：`DXE Heap` = `0x9E800000 + 0x800000`（止于 `0x9F000000`）；`RAM Bank 2`
= `0xC0000000 + 0xC0000000`；`RAM Bank 3` = `0x180000000 + 0x100000000`
（正好 `0x1_80000000..0x2_80000000`，4 GiB 连续）。`Free High` = 0xA0000000 +
256 MiB。ADT `dram-size` 8 GiB 与这些 bank 的总跨度一致（0x80000000..0x2_80000000）。

## 5. MemoryMapLib 采纳/保留清单

采纳（与参考逐字段一致，共 33 条 DDR 区）：
`HYP`、`XBL AOP`、`AOP CMD DB`、`SMEM`、`Removed Region`、12 条 `PIL *`、
`CDSP Secure Heap`、`Free Low`、`Display Reserved`(0x2300000)、`DFPS Data`、
`UEFI FD`(0x9E400000/4 MiB)、`DXE Heap`(0x9E800000/8 MiB)、`UEFI Stack`
(0x9F000000)、`Free Mid Low`、`Panic Log`、`Free Mid High`、`UBoot Log`、
`Free High`、`Ram Oops`、`Free Tail`、`RAM Bank 2`、`RAM Bank 3`。

删除（本地/模板有、参考没有）：
`MPSS EFS`、`TZApps Reserved`、`PIL Reserved`(整块)、`Sched Heap`、
`DBI Dump`、`FV Region`、`ABOOT FV`、`SEC Heap`、`MMU PageTables`、
`Log Buffer`、`Info Blk`、`Kernel`(0xA0000000/256 MiB)、本地 `DXE Heap`
(0xB0000000/69 MiB)。

保留（参考没有、但本设备内核前驱动需要）：
`IMEM Base`/`IMEM Cookie Base`，以及 MMIO 段 `IPC_ROUTER_TOP`、
`SECURITY CONTROL`、`QUPV3_2/0/1_GSI`、`PRNG_CFG_PRNG`、`CRYPTO0 CRYPTO`、
`TCSR_TCSR_REGS`、`GPU_GMU_CX_BLK`、`GPU_CC`、`QUPV3_SSC_GSI`、`PERIPH_SS`、
`USB30_PRIM`、`USB_RUMI`、`USB30_SEC`、`AOSS`、`TLMM`、`SMMU`、`APSS_HM`。
参考的 MMIO 列表是 13 条（`GIC/UFS/GCC/QUPV3/GPU SMMU/…`），其中
`GIC`/`UFS`/`GCC`/`QUPV3` 等已由我们的 SEC 固件在别处覆盖，未逐条照抄，
以免丢失 TLMM/USB/AOSS 等本设备窗口。

说明：任务里的 `Kernel`/`DDR Pool`/`RAM Window` 在当前仓库只以 `Kernel` +
第二份 `DXE Heap` 的形式存在（`DDR Pool`/`RAM Window` 未在源码中出现），
本轮把这些自加区域全部去掉并换成参考的 free/RAM bank 区。

## 6. ADT `/chosen` 对齐

| 属性 | 参考 | 本轮 16.5 | 说明 |
| --- | --- | --- | --- |
| model / target-type | iPad7,1 / J120 | **iPhone10,3 / D22** | 身份保持 iOS 16.5，不照搬 iPad |
| dram-base / dram-size | 0x80000000 / 0x2_0000_0000 | 同 | 8 GiB |
| darwinboot-memory-size | 0x1_0000_0000 | **0x1_0000_0000** | 4 GiB 窗口（原 256 MiB） |
| memory-map 占位符 | PackedRAMDisk + TrustCache + GpuAddon | **RAMDisk + TrustCache** | 我们 RAMDisk 是 dense（`packed_data_ramdisk=false`），占位符因此叫 `RAMDisk`；GpuAddon 无文件故不占位 |
| unique-chip-id / chip-id | — | 0xa6cefefc / 0x164 | 安装态种子不变 |

DarwinBoot 对 `RAMDisk`/`PackedRAMDisk` 都接受（后者才置 `KeepPacked`）；我们
payload 里是 `scratch-data.img`（dense），所以用 `RAMDisk` 槽位与参考等价，
只是不做 packed 展开。参考有 `GpuAddon` 是因为它的 payload 带了 addon；我们
`gpu_addon_sha256=null`，若照抄占位符会被 DarwinBoot 以
`gpuaddon-placeholder-without-file` 拒绝。

## 7. trust cache：payload 侧转换（不改 DarwinBoot）

输入 `096-04088-077.dmg.trustcache` 66,265 B（IMG4/IM4P `trst`）：
内层 v2 cache 66,240 B = `version=2` + uuid[16] + `count=2759` + 2759×24 B，
条目按 hash 严格升序（已校验）。上游 `ValidTrustCaches` 要的是 fileset：
`u32 count` + `u32 offset[count]` + 每条 cache。转换在
`scripts/unixnu/payload.py::fileset_trustcache()`：
IMG4 DER 里取出 OCTET STRING → 校验 `24+24*count == len` 且条目升序 →
写成 `count=1, offset=8` + 原 v2 blob。结果 **66,248 B**，
sha256 `96f873df1f5b6b39dbc15d23f8ac04585f7c8c7fce687e80c0ff458951737edb`，
payload 内文件头 `01 00 00 00 08 00 00 00 02 00 00 00` 已被
`bootimg`/DarwinBoot 的解析规则复核通过。payload.json 新增
`trust_cache_format: "fileset"` 与 `trust_cache_fileset_sha256`。

## 8. 产物与构建

- `/opt/in2020/boot/boot-refpre.img`：139,321,344 B，
  md5 `ea2cd53394edd192b87e4956f702a346`，sha256 `50bb89e12b85dcf43d862568bd078b9bd65086b15871e4263e98e34c83bef7b8`。
- boot.json：image_sha256 `50bb89e12b85dcf43d862568bd078b9bd65086b15871e4263e98e34c83bef7b8`、fd_sha256
  `e0f943ca17754a3ad96716ce7dd35b9e7a778accff109125cef2b71846bafee4`、kernel_sha256 `1583af10f424ec3d881c001952bf8630f20326731fc834473b70b358f981b377`、
  ramdisk_address `0x2400000`、dtb_address `0x1f00000`、
  size_mib `128`、header_version 2、shim_bytes 112、`reproducible=true`。
- 新 FD：4,194,304 B，sha256 `e0f943ca17754a3ad96716ce7dd35b9e7a778accff109125cef2b71846bafee4`；
  内层 FV 2,777,096 B / 55 FFS。
- payload.json：kernel_sha256 `5041a6d1e421f7c3aa45f86ad07efafa6d3e558f28fa1e3e3409f09ae8f5beba`、
  adt_sha256 `930f1dc9dc8dc60dcb1bf307b76bb6a3769e87b1ba5d0756ff2983d1a696cdee`、trust_cache_sha256
  `df0f60fd05b7c312ad0fddb5c85d8adf97b487e8500518337bc4cbde3ca73ea7`、trust_cache_fileset_sha256
  `96f873df1f5b6b39dbc15d23f8ac04585f7c8c7fce687e80c0ff458951737edb`、data_ramdisk_sha256
  `58456fb4fa80aacc64234a26f26d7608f8e6e3efa6961d181ef0ac3c1ddb1663`、payload_sha256 `b21a0a74cf87136696dba0c0dcafc4a559b74fbeda39fd0a184abf93e56c14dc`。
- 构建命令见 `os-profiles/ios-16.5-20F66/PAYLOAD-INPUTS.md` 第 3–8 步；
  本轮 FD 用 `build_plain.sh`（RELEASE_CLANGPDB，`-D FD_BASE=0x9E400000
  -D FD_SIZE=0x400000`），payload 用 66,265 B 静态 trust cache，bootimg 用
  `data/partitions/fdt.dtb`。

## 9. 代码改动

| 仓库 | 文件 | 改动 |
| --- | --- | --- |
| core `/opt/UniXNU` | `scripts/unixnu/payload.py` | `fileset_trustcache()`：IMG4 解包 + fileset 包装；报告字段 |
| core | `drivers/DarwinBoot` | 子模块本地 +199/-18 撤回（无提交，父仓 gitlink 不变） |
| core | `profiles/os/ios-16.5-20F66/REFERENCE-ADOPTION.md` | 本记录 |
| uefi `/opt/in2020/uefi-instantnoodlep` | `Platforms/OnePlus/instantnoodlepPkg/Library/MemoryMapLib/MemoryMapLib.c` | DDR 表换参考 33 条；DXE Heap 8 MiB；删 Kernel/第二 DXE Heap 等 |
| device `/opt/in2020/UniXNU-instantnoodlep` | `board.toml` | `owned_memory_size = 0x100000000` + 注释 |
| device | `porting.toml` | configuration findings/evidence、packaging/boot-refpre 记录 |

## 10. 遗留

- 参考 DarwinBoot 的字节级一致未达成（见 §3）：参考 22,016 B vs 上游 HEAD
  40,960 B，差异是上游 11 月后的新特性，且 HEAD 与当前 loader app ABI 匹配。
  若要“连驱动二进制都完全参考”，需要同时回退 app 或拿到确切提交。
- 参考是 `PackedRAMDisk`，我们是 dense `RAMDisk`；ADT 槽位等价，但 packed
  展开路径未启用（`packed_data_ramdisk=false`）。
- 未上机：`hardware_tested=false`；4 GiB 窗口能否在硬件上成功分配，取决于
  `RAM Bank 3` 的 conventional run 是否真的完整（本表按参考值）。
- 本轮新增了“参考 DDR 表 + 设备 MMIO”的混合；若硬件在早期 PEI/DXE 报
  `SEC Heap`/`FV Region` 缺失，需要在下一轮补回对应 HOB（参考固件不需要）。

## 附录 A：参考内层 FV 的 39 个 FFS（GUID/type/FFS 大小/PE 大小/PE sha256/UI 名）

| # | offset | GUID | type | FFS | PE | PE sha256 | name |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 0x78 | fc510ee7-ffdc-11d4-bd41-0080c73c8881 | 02 | 284 | 0 | `-` |  |
| 2 | 0x198 | 9b665204-a133-47a2-9396-9e2b370a4e25 | 09 | 88112 | 88064 | `183c2bf802414e7b5283abd1ab4654dd6e0dafe22cf86f93649467ef1f780395` | UniXN� |
| 3 | 0x159c8 | 29b950cf-586d-49ea-9d71-f88645ccdaf6 | 07 | 10352 | 10240 | `c9037ba180135e99701ee3cc1bb1f0a7bf5ec4f715109b401a81764c01a864a0` | UniXNUDx� |
| 4 | 0x18238 | 75ca63ad-fbae-4a06-92a0-f937c671251d | 07 | 7258 | 7168 | `a80b2c7f843f6496b31ec9b60cbec986af7d924ad82626038e1f6cb302063037` | UniXNURamDiskDx� |
| 5 | 0x19e98 | 1b64af87-8415-4b57-9b16-680d70913b9f | 07 | 22070 | 22016 | `68657d928f42820b332426dc5771f838097b8f345af6a7c6581ed548918ad50a` | DarwinBoo� |
| 6 | 0x1f4d0 | 6b38f7b4-ad98-40e9-9093-aca2b5a253c4 | 07 | 8756 | 8704 | `7088f8000d87ed3463542c63f6c4b6289ef8e314d514e91187189e58be840d3c` | DiskIoDx� |
| 7 | 0x21708 | 1fa1f39e-feff-4aae-bd7b-38a070a3b609 | 07 | 15930 | 15872 | `f292c97f815edea1b825dd2da5639ebddb09e8a0fd8e85f6a0075708e8b4f56a` | PartitionDx� |
| 8 | 0x25548 | 961578fe-b6b7-44c3-af35-6bc705cd2b1f | 07 | 28200 | 28160 | `00ced54641d3d840ef56414f4ff6ca188772e023fdeab599758fcac62d350cbb` | Fa� |
| 9 | 0x2c370 | cd3bafb6-50fb-4fe8-8e4e-ab74d2c1a600 | 07 | 4662 | 4608 | `86a05b69172fd905ad8baba922484d1a2ea11d2140ca8efd5ba4f4a5280399fd` | EnglishDx� |
| 10 | 0x2d5a8 | dcfd1e6d-788d-4ffc-8e1b-ca2f75651a92 | 07 | 9808 | 9728 | `46566d9c741daa42d0d0195110fb03429e97afa06e83a423f123f5ba935c4b79` | SimpleFbDx� |
| 11 | 0x2fbf8 | 9c4f1b27-6a3d-4e58-9b71-2d8c5f0a3e64 | 07 | 4688 | 4608 | `2b99af2cddbbcc74086d55e8dc0e62a5bb09f26c66f28e41a995afc40a1992bc` | KonaKeysDx� |
| 12 | 0x30e48 | 50a15b6f-e3a9-4192-9640-369cb367c4de | 07 | 14934 | 14848 | `43d113cfacb8ae7a55c799df266bb0ecc2099d8454f251e04e8def0e642183b3` | SmBiosTableDx� |
| 13 | 0x348a0 | f9d88642-0737-49bc-81b5-6889cd57d9ea | 07 | 9804 | 9728 | `f63f325f571047fe1ef7671f69306d33c83ae1fbe8f7f988e40e060bbb361ea4` | SmbiosDx� |
| 14 | 0x36ef0 | 9622e42c-8e38-4a08-9e8f-54f784652f6b | 07 | 20050 | 19968 | `7522a7b7f42e709ad95e376551ab95b61bbdcbce364611b6b944830781cf78db` | AcpiTableDx� |
| 15 | 0x3bd48 | cb933912-df8f-4305-b1f9-7b44fa11395c | 07 | 3170 | 3072 | `37a800e84baa59d908507ffdd44f8b6d3a7614ca17662d41789aa8f8fb77f377` | AcpiPlatfor� |
| 16 | 0x3c9b0 | 6696936d-3637-467c-87cb-14ea8248948c | 07 | 4196 | 4096 | `dde4a451cfb49bcf3f48ac849d03195e24e9662fc6bb4468d228bbce7308a892` | SimpleTextInOutSeria� |
| 17 | 0x3da18 | 79e4a61c-ed73-4312-94fe-e3e7563362a9 | 07 | 9290 | 9216 | `a51eb0dd2194be4e5da2f317895c990e8a40419f61ab07dea0a056e419a2575c` | PrintDx� |
| 18 | 0x3fe68 | 9b680fce-ad6b-4f3a-b60b-f59899003443 | 07 | 45140 | 45056 | `bcaaf98ff2a3a8aaeba3fbc42056999f347e2d5c4f45f8ee7f1a76bce02dd019` | DevicePathDx� |
| 19 | 0x4aec0 | 51ccf399-4fdf-4e55-a45b-e123f84d456a | 07 | 10302 | 10240 | `9a8bc2b9aab0d5907fd021315f26d31c711c3d70e6de9b77befc2d2b90aa739c` | ConPlatformDx� |
| 20 | 0x4d700 | 408edcec-cf6d-477c-a5a8-b4844e3de281 | 07 | 20030 | 19968 | `4253254b70b206963a2c044b934f909531a261f976b925a75a6840fa817cf295` | ConSplitterDx� |
| 21 | 0x52540 | cccb0c28-4b24-11d5-9a5a-0090273fc14d | 07 | 16454 | 16384 | `f8593be3e4bcccd559b076a5cd153668de657e1ee335e4202be7e46b627131a6` | GraphicsConsoleDx� |
| 22 | 0x56588 | 348c4d62-bfbd-4882-9ece-c80bb1c4783b | 07 | 89168 | 89088 | `a0558cbda6e7bad53852505ad595b0be5bff06df77a46ced3aa7d161e16cae78` | HiiDatabas� |
| 23 | 0x6c1d8 | de371f7c-dec4-4d21-adf1-593abcc15882 | 07 | 11868 | 11776 | `ffc4617bbcc24ca420f19b8c32d15164e4831eb5081ca132b564cc835100cf0c` | ArmGicDx� |
| 24 | 0x6f038 | 49ea041e-6752-42ca-b0b1-7344fe2546b7 | 07 | 5728 | 5632 | `a22d99c0c886cefcbb5ebebf6e0ee931c1183821c222c616283d35c4b7784c88` | ArmTimerDx� |
| 25 | 0x70698 | d6a2cb7f-6a18-4e2f-b43b-9920a733700a | 05 | 111152 | 111104 | `e071298a29e56e372a64d6fc572c49319be775608de7675c70877ded4d8d0e28` | DxeCor� |
| 26 | 0x8b8c8 | 80cf7257-87ab-47f9-a3fe-d50b76d89541 | 07 | 14618 | 14336 | `c6ce826a9d7f77b9921bd28a71f227c95a29419a78ff8e5818d2acc4a9a8159a` | PcdDx� |
| 27 | 0x8f1e8 | b8d9777e-d72a-451f-9bdb-bafb52a68415 | 07 | 29260 | 29184 | `0439e4cc8dbf48521661f5fe259bd2aaf596311897abef5b2199b6b43ff83e7f` | ArmCpuDx� |
| 28 | 0x96438 | b601f8c4-43b7-4784-95b1-f4226cb40cee | 07 | 20558 | 20480 | `720eae1a4cf03680ff4e1aefab90881c5b93ebf1a39bffdf2407f14d40bb4d41` | RuntimeDx� |
| 29 | 0x9b488 | f80697e9-7fd6-4665-8646-88e33ef71dfc | 07 | 5720 | 5632 | `192838875e05f7a23cfcfb32cf2ced0e752553f8e55e7c473506ed2e7efb19a3` | SecurityStubDx� |
| 30 | 0x9cae0 | f099d67f-71ae-4c36-b2a3-dceb0eb2b7d8 | 07 | 3684 | 3584 | `f042ad0bbb957c94ca0d7723385c5c5474be737af6a284a81408a23d723a9dcd` | WatchdogTime� |
| 31 | 0x9d948 | 42857f0a-13f2-4b21-8a23-53d3f714b840 | 07 | 16492 | 16384 | `4ea623dc3fddfd4c10c38c5d16c4aabc762dd14f1dac91d7da40c35a97f5ea9a` | CapsuleRuntimeDx� |
| 32 | 0xa19b8 | 6c2004ef-4e0e-4be4-b14c-340eb4aa5891 | 07 | 20608 | 20480 | `978c539928ebbd402a044fe5060f8e1155524c194e64f7adbfeb1b94fdf5aa61` | StatusCodeHandlerRuntimeDx� |
| 33 | 0xa6a38 | d93ce3d8-a7eb-4730-8c8e-cc466a9ecc3c | 07 | 20602 | 20480 | `c5c6f48427e55f4d85862b465c30ab3a023848bea935e07bf19064073c4ef10f` | ReportStatusCodeRouterRuntimeDx� |
| 34 | 0xabab8 | cbd2e4d5-7068-4ff5-b462-9822b4ad8d60 | 07 | 45150 | 45056 | `0c31725d9b7c6f66c16cc8a39491b677c766edebfb56e81cba90f685613f0a1e` | VariableRuntimeDx� |
| 35 | 0xb6b18 | fcabe6a7-7953-4a84-b7ec-d29e89b62e87 | 07 | 16490 | 16384 | `aa6ddb8488738cc8180a25266aa85c3de6900654bea82539d3643025259e5b64` | EmbeddedMonotonicCounte� |
| 36 | 0xbab88 | 4b28e4c7-ff36-4e10-93cf-a82159e777c5 | 07 | 20580 | 20480 | `0cb78a8afa22b65e0bc42d6e0e7733cb66695d107f0bc2a6246a6a836222199e` | ResetSystemRuntimeDx� |
| 37 | 0xbfbf0 | b336f62d-4135-4a55-ae4e-4971bbf0885d | 07 | 16484 | 16384 | `7570c5da4857d1838e5e844df65d4fdb8b41e780b641148f2c86df6517c88c0a` | RealTimeCloc� |
| 38 | 0xc3c58 | 4c6e0267-c77d-410d-8100-1495911a989d | 07 | 3666 | 3584 | `efe28f03b77f6bf3b7ceebee6b16a281ea64fa5c288c87582cac25d9f916b301` | MetronomeDx� |
| 39 | 0xc4ab0 | 6d33944a-ec75-4855-a54d-809c75241f6c | 07 | 346766 | 346624 | `6122b187091f0911cd92811f55d90d7bb49a1796a4b242326630b511331a65aa` | BdsDx� |

## 附录 B：本轮 FV 的 55 个 FFS 中，参考没有的 16 个

AcpiTable�
AdvancedLogDx�
BootGraphicsResourceTableDx�
BootLogo.bm�
BootManagerMenuAp�
MassStorage.bm�
MassStorag�
MsBootPolic�
NoBootOS.bm�
RamManagerDx�
SetupBrowse�
UFPLoade�
UsbBusDx�
UsbKbDx�
UsbMassStorageDx�
ufpdevicef�
