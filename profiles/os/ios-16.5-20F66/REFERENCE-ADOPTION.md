# 参考镜像 DarwinBoot 前段对齐记录（2026-12-10，第 2 版）

参考镜像：`/opt/in2020/boot/boot-gpudiag8.img`（已验证进入 iPadOS 17 用户态）。
本轮只改仓库与构建产物，不上机；内核/payload 仍是 iOS 16.5（kernel.macho
`5041a6d1…`、Data seed `58456fb4…`）。产物 `/opt/in2020/boot/boot-refpre.img`。

本版按 PR 评审 2 更正：参考前段来自 **sheng 10-27 线**，以
`UniXNU-instantnoodlep-10-27/uefi/` 里 pinned 的 MemoryMapLib/DarwinBoot 源码为准，
不再用“UniXNU upstream”概念替换；体积差用重建实测解释，不作补丁证据。

> **字节一致结论（评审 2 第 1 点）**：参考 DarwinBoot 的对应源码提交**未找到**。
> 公开历史 `3c75734`/`8544957` 重建 20,992 B，参考 PE 22,016 B；10-27 sheng
> pinned 源码重建 20,480 B。参考多出的 1,536 B `.text` + 0x14 `.data` 是
> RootPolicies / VROOTB01 / `com.apple.kernel` 侧车代码（两份 ADT 都没启用
> RootPolicies，属死代码）。**行为已按参考对齐：4 GiB 窗口（0x1_0000_0000）、
> 参考 MemoryMapLib 46 条、ADT 占位符 RAMDisk/TrustCache**；为字节一致回退
> loader app 不做。

## 0. 结论摘要

- 参考 MemoryMapLib 的**源码**在
  `UniXNU-instantnoodlep-10-27/uefi/Platforms/OnePlus/instantnoodlepPkg/Library/MemoryMapLib/MemoryMapLib.c`
  （46 条：33 条 DDR + 13 条 MMIO）。本轮**整文件采用**，与参考 SEC 二进制解出的
  46 条逐条一致：`DXE Heap` = `0x9E800000..0x9F000000`（8 MiB，`Conv/WRITE_BACK`，
  必须可执行），`Free High` = 0xA0000000+256 MiB，`RAM Bank 2` =
  0xC0000000+3 GiB，`RAM Bank 3` = 0x180000000+4 GiB（正好
  `0x1_80000000..0x2_80000000`，4 GiB 连续窗口）。
- DarwinBoot 采用 **10-27 sheng 源码**
  `../uefi/patches/unixnu/DarwinBootPkg/Driver/DarwinBoot.c`（core 仓以普通文件 vendor，提交
  `c794b7d`，无 gitlink）。重建实测 PE **20,480 B**（`.text 0x34D0/13,824`、
  `.data 0x1070/4,608`，4 节，无调试目录）；参考 PE **22,016 B**
  （`.text 0x3A08/15,360`、`.data 0x1084/4,608`）。差 = text +1,536 / data +0x14，
  正好是参考 PE 里多出的 **RootPolicies/VROOTB01/`com.apple.kernel`** 支持
  （约 1.5 KB 代码），10-27 pinned 源码还没有这个特性。两边都是 RELEASE、4 节、
  无 RSDS，所以这不是编译器/调试差异，是代码版本差。
- 该差异对本 payload 是**死代码**：我们的 ADT 没有 `RootPolicies` 占位符，参考
  ADT 也只有 `PackedRAMDisk`/`TrustCache`/`GpuAddon`，同样没有 `RootPolicies`。
  因此 pinned sheng 源码就是功能上等价的参考前段。
- 本地 `drivers/DarwinBoot` 的 +199/-18 诊断已撤回；更要紧的是：旧
  `boot-audit.img` 里的 40,960 B PE（`d8cff122…`）是 **当前 upstream HEAD**
  （带 window-auto/excluded/loader-inputs/outside/DT 区域扫描），不是那批诊断；
  本轮换成 sheng 20,480 B，体积和特性都回到参考线。
- ADT `/chosen`：`darwinboot-memory-size = 0x1_0000_0000`（4 GiB，
  `/chosen` 八字节 `0000000001000000`）、`dram-base/size = 0x80000000/
  0x2_0000_0000`（8 GiB）；占位符 `RAMDisk` + `TrustCache`（dense RAMDisk，
  无 GpuAddon）。参考是 `PackedRAMDisk` + `TrustCache` + `GpuAddon`。
- 16.5 trust cache 是 Apple v2 裸格式（IMG4 内 66,240 B，2759 条），payload 侧转成
  fileset（66,248 B，sha256 `96f873df…`），不改 DarwinBoot。

## 1. 参考 FD 与内层 FV

| 项 | 值 |
| --- | --- |
| kernel 字段 | 112 B BootShim + 4,194,304 B FD；sha256 `44007625ebaaba0bfa53ed58495500d2c962887fd64cf3b5479afc96d5e3ccd5` |
| FD sha256 / md5 | `9b9621ef74317ace6834824a2e15d746586b0f7c0a137ed39d3fabf038ef8da1` / `162131943be8f16baa3d43b8c64b1ff6` |
| 内层 FV | 1,155,072 B，39 个 FFS |
| 参考 DarwinBoot | FFS `0x19e98`、22,070 B、PE 22,016 B、PE sha256 `686f72d75c0281648705694bc7b4217b4d89432d1aac04cbb1beabde6fe93391` |

任务给的 “PE 22,042 B” 是 FFS 头之后 PE+UI 26 B 的联合体（`/tmp/db-ref.efi`）。

## 2. 与我们 FD 的对比

| FD | 内层 FV | FFS | DarwinBoot FFS/PE | PE sha256 |
| --- | --- | --- | --- | --- |
| 参考 `boot-gpudiag8` | 1,155,072 | 39 | 22,070 / 22,016 | `686f72d7…` |
| 旧 `boot-audit.img` | 6,250,496 | 99 | 0x44e5d0, 41,014 / 40,960 | `d8cff122…`（upstream HEAD） |
| 本轮 `boot-refpre.img` | 2756616 | 55 | 0xfcf68, 20534 / 20480 | `d41e71adda1a0458…`（sheng 10-27） |

- 参考 39 个 FFS 在本轮 FV 中**全部存在**（missing 0），多出的
  16 个是本机 USB/AdvancedLog/RamManager/ACPI/BDS-UI/开机图，属于
  内核前设备驱动，不替换。
- 同 GUID 的 PE 哈希都不同（各自重编译），驱动集合是超集。

## 3. DarwinBoot：以 10-27 sheng 源码为准重建

- 采用源码：`UniXNU-instantnoodlep-10-27/uefi/patches/unixnu/DarwinBootPkg/
  Driver/DarwinBoot.c`（sha256 `e62e6e5d…`，768 行）。它与公开
  `UniXNU/DarwinBoot` 的任何提交都不相同（逐提交比哈希无匹配），属于 sheng
  设备线自己维护的版本，符合评审 2 的“不要用笼统 upstream”要求。
- 仓内落盘方式：`d7187c4` 只删了 `.gitmodules`，gitlink `dfac28a` 仍指向
  一个只存在于本地子模块克隆、UniXNU/DarwinBoot 无法提供的提交；`c794b7d`
  把整棵 `drivers/DarwinBoot` 作为普通文件提交（tree `14c2835`，DarwinBoot.c
  sha256 `e62e6e5d…`），fresh clone 直接可构建，不再有未提交的 +199/-18。
- 重建实测（同一 `build_plain.sh`，RELEASE_CLANGPDB）：

| 版本 | PE | .text (virt/raw) | .data (virt/raw) | 特征字符串 |
| --- | --- | --- | --- | --- |
| 参考 PE | 22,016 | 0x3A08 / 15,360 | 0x1084 / 4,608 | RootPolicies, VROOTB01, com.apple.kernel |
| sheng 10-27（本轮） | 20,480 | 0x34D0 / 13,824 | 0x1070 / 4,608 | 无 RootPolicies |
| upstream HEAD（旧） | 40,960 | 0x7DD4 / 32,256 | 0x1980 / 6,528 | window-auto, excluded, loader-inputs, outside |

- 结论：参考比 sheng 多 1,536 B `.text` + 0x14 `.data`，对应
  RootPolicies/arm64e 侧车代码（参考 PE 里的 `RootPolicies`/`VROOTB01`/
  `com.apple.kernel` 字符串就是证据）；旧 40 KB 则是更晚的 upstream 特性
  （高 bank 窗口/outside/loader-inputs/DT 扫描），不是本地诊断补丁。两边都是
  RELEASE、4 节、无 PDB/RSDS，排除了调试信息/编译配置差异。
- 兼容性：pinned sheng 源码里的 `AllocateWindow` 按 64 位地址扫描
  `End - Candidate >= WindowSize`，`RAM Bank 3` 的 4 GiB 连续区间正是它要的；
  参考镜像就是用同一套代码 + 同一张表 + 4 GiB ADT 值启动的。trust cache 走
  fileset 校验，我们的转换结果正好符合。

## 4. 参考 MemoryMapLib 表（46 条，逐字来自 10-27 源码）

格式：`Name, Start, Size, HobOption/ResourceType, MemoryType, ArmAttribute`。

| 1 | HYP | 0x80000000 | 0x00600000 | AddMem/SYS_MEM | Reserv | WRITE_BACK_XN |
| 2 | XBL AOP | 0x80700000 | 0x00160000 | AddMem/SYS_MEM | Reserv | WRITE_BACK_XN |
| 3 | AOP CMD DB | 0x80860000 | 0x00020000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 4 | SMEM | 0x80900000 | 0x00200000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 5 | Removed Region | 0x80B00000 | 0x0CD00000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 6 | PIL Camera | 0x8DC00000 | 0x00500000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 7 | PIL WLAN FW | 0x8E100000 | 0x00100000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 8 | PIL IPA FW | 0x8E200000 | 0x00010000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 9 | PIL IPA GSI | 0x8E210000 | 0x0000A000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 10 | PIL GPU | 0x8E21A000 | 0x00002000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 11 | PIL NPU | 0x8E300000 | 0x00500000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 12 | PIL Video | 0x8E800000 | 0x00500000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 13 | PIL CVP | 0x8ED00000 | 0x00500000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 14 | PIL CDSP | 0x8F200000 | 0x01400000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 15 | PIL SLPI | 0x90600000 | 0x01500000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 16 | PIL ADSP | 0x91B00000 | 0x02500000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 17 | PIL SPSS | 0x94000000 | 0x00100000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 18 | CDSP Secure Heap | 0x94100000 | 0x04600000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 19 | Display Reserved | 0x9C000000 | 0x02300000 | AddMem/MEM_RES | Reserv | WRITE_THROUGH_XN |
| 20 | DFPS Data | 0x9E300000 | 0x00100000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 21 | UEFI FD | 0x9E400000 | 0x00400000 | AddMem/SYS_MEM | BsData | WRITE_BACK |
| 22 | DXE Heap | 0x9E800000 | 0x00800000 | AddMem/SYS_MEM | Conv | WRITE_BACK |
| 23 | Free Low | 0x98700000 | 0x03900000 | AddMem/SYS_MEM | Conv | WRITE_BACK |
| 24 | Panic Log | 0x9F400000 | 0x00080000 | AddMem/SYS_MEM | Reserv | WRITE_BACK |
| 25 | Free Mid Low | 0x9F040000 | 0x003C0000 | AddMem/SYS_MEM | Conv | WRITE_BACK |
| 26 | Free Mid High | 0x9F480000 | 0x00980000 | AddMem/SYS_MEM | Conv | WRITE_BACK |
| 27 | Free High | 0xA0000000 | 0x010000000 | AddMem/SYS_MEM | Conv | WRITE_BACK |
| 28 | Free Tail | 0xB0400000 | 0x00B700000 | AddMem/SYS_MEM | Conv | WRITE_BACK |
| 29 | RAM Bank 2 | 0xC0000000 | 0x0C0000000 | AddMem/SYS_MEM | Conv | WRITE_BACK |
| 30 | RAM Bank 3 | 0x180000000 | 0x100000000 | AddMem/SYS_MEM | Conv | WRITE_BACK |
| 31 | UEFI Stack | 0x9F000000 | 0x00040000 | AddMem/SYS_MEM | BsData | WRITE_BACK_XN |
| 32 | UBoot Log | 0x9FE00000 | 0x00200000 | AddMem/SYS_MEM | Reserv | WRITE_BACK_XN |
| 33 | Ram Oops | 0xB0000000 | 0x00400000 | AddMem/MEM_RES | Reserv | UNCACHED_UNBUFFERED_XN |
| 34 | GIC | 0x17A00000 | 0x00100000 | AddDev/MMAP_IO | MmIO | NS_DEVICE |
| 35 | UFS | 0x01D84000 | 0x00100000 | AddDev/MMAP_IO | MmIO | NS_DEVICE |
| 36 | GCC | 0x00100000 | 0x00200000 | AddDev/MMAP_IO | MmIO | NS_DEVICE |
| 37 | QUPV3 | 0x009C0000 | 0x00100000 | AddDev/MMAP_IO | MmIO | NS_DEVICE |
| 38 | GPU SMMU | 0x03DA0000 | 0x00010000 | AddDev/MMAP_IO | MmIO | NS_DEVICE |
| 39 | SECURITY CONTROL | 0x00780000 | 0x00007000 | AddDev/MMAP_IO | MmIO | NS_DEVICE |
| 40 | PRNG CFG | 0x010D0000 | 0x00010000 | AddDev/MMAP_IO | MmIO | NS_DEVICE |
| 41 | TCSR | 0x01FC0000 | 0x00030000 | AddDev/MMAP_IO | MmIO | NS_DEVICE |
| 42 | PERIPH SS | 0x08800000 | 0x00200000 | AddDev/MMAP_IO | MmIO | NS_DEVICE |
| 43 | IPC ROUTER | 0x00400000 | 0x00100000 | AddDev/MMAP_IO | MmIO | NS_DEVICE |
| 44 | USB | 0x0A600000 | 0x04000000 | AddDev/MMAP_IO | MmIO | NS_DEVICE |
| 45 | PMIC ARB OBS | 0x0E600000 | 0x00100000 | AddDev/MMAP_IO | MmIO | NS_DEVICE |
| 46 | PMIC ARB INTR | 0x0E700000 | 0x000A0000 | AddDev/MMAP_IO | MmIO | NS_DEVICE |

要点：`DXE Heap` 必须 `Conv/WRITE_BACK`（XN 会让第一次跳转 fault）；`Panic Log`
是 `Reserv`；`UBoot Log` 是 `Reserv/WRITE_BACK_XN`；MMIO 13 条覆盖
GIC/UFS/GCC/QUPV3/GPU SMMU/PMIC ARB。

## 5. MemoryMapLib 采纳/保留清单

- **整文件采纳** 10-27 参考源码（46 条），本轮已把
  `Platforms/OnePlus/instantnoodlepPkg/Library/MemoryMapLib/MemoryMapLib.c`
  换成该文件。对比二进制解出的 46 条，start/size/type 完全一致。
- 不再保留我们自加的：`Kernel`(0xA0000000/256 MiB)、第二份 `DXE Heap`
  (0xB0000000/69 MiB)、`MPSS EFS`、`TZApps Reserved`、`PIL Reserved`(整块)、
  `Sched Heap`、`FV Region`、`ABOOT FV`、`SEC Heap`、`MMU PageTables`、
  `Log Buffer`、`Info Blk`、`DBI Dump`，以及旧表里的 IMEM/CRYPTO/AOSS/TLMM/
  APSS_HM 等设备窗口。参考表没有这些，而参考镜像在同一块板子上启动成功。
- 参考的 MMIO 13 条（GIC/UFS/GCC/QUPV3/GPU SMMU/SECURITY CONTROL/PRNG CFG/
  TCSR/PERIPH SS/IPC ROUTER/USB/PMIC ARB OBS/PMIC ARB INTR）全部保留；本构建
  不选 UFS/USB 厂商 DXE 驱动，与参考的“零 vendor DXE”一致。

## 6. ADT `/chosen` 对齐

| 属性 | 参考 | 本轮 16.5 | 说明 |
| --- | --- | --- | --- |
| model / target-type | iPad7,1 / J120 | **iPhone10,3 / D22** | 保持 iOS 16.5 身份 |
| dram-base / dram-size | 0x80000000 / 0x2_0000_0000 | 同 | 8 GiB |
| darwinboot-memory-size | 0x1_0000_0000 | **0x1_0000_0000** | 4 GiB（评审 2 更正） |
| memory-map 占位符 | PackedRAMDisk + TrustCache + GpuAddon | **RAMDisk + TrustCache** | dense RAMDisk；无 addon 不占位 |
| unique-chip-id / chip-id | — | 0xa6cefefc / 0x164 | 安装态种子不变 |

## 7. trust cache：payload 侧 fileset 转换

`096-04088-077.dmg.trustcache` 66,265 B（IMG4/IM4P `trst`）→ 内层 v2
66,240 B（`version=2` + uuid[16] + `count=2759` + 2759×24 B，条目严格升序）→
fileset `u32 count=1, u32 offset=8` + v2 blob = **66,248 B**，
sha256 `96f873df1f5b6b39dbc15d23f8ac04585f7c8c7fce687e80c0ff458951737edb`。
实现：`scripts/unixnu/payload.py::fileset_trustcache()`。payload.json 新增
`trust_cache_format=fileset` 与 `trust_cache_fileset_sha256`。

## 8. 产物与关键值

- `/opt/in2020/boot/boot-refpre.img`：139,321,344 B，
  md5 `30132e08fd7c86acda085eebebe23af1`，sha256 `c5196a75a71ac87a50c41d5f4c6ea8c76ec1d98b8edf0b4d54beaf01578f08e8`。
- FD：4,194,304 B，sha256 `b5ed8475c4d324e13a8a805d8725285a61eb54c57be567cf8c4f1c081b2c7b4b`；内层 FV
  2756616 B / 55 FFS。
- boot.json：kernel_sha256 `9825030abbb2d54860d83af81cd97c8eedb5b8cec9850aef9c1977e8dfc3e25b`、fd_sha256
  `b5ed8475c4d324e13a8a805d8725285a61eb54c57be567cf8c4f1c081b2c7b4b`、ramdisk_address `0x2400000`、
  dtb_address `0x1f00000`、size_mib `128`、
  header_version 2、shim_bytes 112、`reproducible=true`（提交后重出）。
- payload.json：kernel `5041a6d1e421f7c3aa45f86ad07efafa6d3e558f28fa1e3e3409f09ae8f5beba`、adt `930f1dc9dc8dc60dcb1bf307b76bb6a3769e87b1ba5d0756ff2983d1a696cdee`、
  trust_cache `df0f60fd05b7c312ad0fddb5c85d8adf97b487e8500518337bc4cbde3ca73ea7` → fileset
  `96f873df1f5b6b39dbc15d23f8ac04585f7c8c7fce687e80c0ff458951737edb`、data_ramdisk
  `58456fb4fa80aacc64234a26f26d7608f8e6e3efa6961d181ef0ac3c1ddb1663`、payload_sha256 `b21a0a74cf87136696dba0c0dcafc4a559b74fbeda39fd0a184abf93e56c14dc`。

## 9. 本轮改动

| 仓库 | 文件 | 改动 |
| --- | --- | --- |
| core（vendored） | `drivers/DarwinBoot/**` | 换成 10-27 sheng 参考源码并以普通文件提交（`c794b7d`，无 gitlink） |
| core `/opt/UniXNU` | `scripts/unixnu/payload.py` | trust cache IMG4 解包 + fileset 包装 |
| core | `profiles/os/ios-16.5-20F66/REFERENCE-ADOPTION.md` | 本记录 |
| uefi | `Platforms/OnePlus/instantnoodlepPkg/Library/MemoryMapLib/MemoryMapLib.c` | 换成 10-27 参考源码（46 条） |
| device | `board.toml` | `owned_memory_size = 0x100000000`，`packed_data_ramdisk = true` |
| device | `porting.toml`、`os-profiles/.../REFERENCE-ADOPTION.md` | 配置/打包记录与产物哈希 |

## 10. 遗留

- 参考 PE 比 pinned sheng 源码多 RootPolicies/arm64e 侧车（text +1,536 /
  data +0x14）。该特性在本 payload 和参考 payload 都没启用（两边 ADT 都无
  `RootPolicies` 占位符），属于死代码；若下一步要用 root policy，需要把
  `3c75734` 的侧车实现回植到 sheng 源码后再重测。
- 参考 PE 的字节级一致未达成：参考是“sheng 源码 + RootPolicies 特性”的稍后版本，
  公开历史没有该组合；没有为了凑哈希去动构建配置。
- 未上机：4 GiB 窗口能否在 `RAM Bank 3` 成功 `AllocatePages` 仍需实机确认；
  `hardware_tested=false`。

## 附录 A：参考内层 FV 的 39 个 FFS（GUID/type/FFS/PE/PE sha256/UI 名）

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

## 附录 B：本轮 FV 中参考没有的 16 个 FFS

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

## 附录 C：实机结果与 packed ramdisk 修复（2026-12-10）

上机（boot-refpre v2，md5 30132e08）两行：

```
DARWINBOOT: used 8659173376 window 4294967296 kernel 69136384 ramdisk 8509934592
DARWINBOOT: boot refused: Bad Buffer Size; firmware retained
```

- **4 GiB 窗口成功**：`window=4294967296` 说明 RAM Bank 3
  (0x1_80000000..0x2_80000000) 的 conventional run 在实机上可用，
  DarwinBoot 的 AllocatePages(4 GiB) 成立。这是参考表 + 4 GiB 决策的实机结论。
- **失败在 ramdisk 展开**：当时 `[payload.adt] packed_data_ramdisk=false`，但
  `--data-ramdisk` 是 DBRDISK1 packed seed（文件 1,032,320 B，逻辑
  8,589,934,592 B = 8 GiB）。sheng DarwinBoot 在 `KeepPacked=false` 时取
  `RamdiskExpandedSize`（逻辑 8 GiB）作为 RamdiskBytes，`Used` 变成约 8.66 GB
  > 4 GiB，触发 `EFI_BAD_BUFFER_SIZE`。
- **used 口径**：`Used = ALIGN(AddonAddress + AddonSize, 16 KiB) - Address`
  （Address 是窗口基址），是窗口内的结束偏移，window 本身没有重复计入；
  8,659,173,376 ≈ kernel 69,136,384 + ramdisk(逻辑) 约 8.51e9–8.59e9 +
  args/tree/trust/addon 对齐约 80 MB，与算式一致。
- **修复**：`packed_data_ramdisk=true` → ADT 写 `PackedRAMDisk` 占位（16 B
  全零）；`KeepPacked=TRUE` 时 DarwinBoot 取
  `RamdiskBytes = ALIGN(Request->RamdiskSize)`，并向 PackedRAMDisk 槽写
  `Request->RamdiskSize`。该 size 来自 `UniXNULib/Boot.c` 的
  `UniXNUReadFile`（EFI 文件实际大小 1,032,320 B），不是 DBRDISK1 的逻辑大小。
  `payload.py::check_packed_seed` 增加 packed seed/flag 一致性、DBRDISK1
  header、以及 `size ≤ size_mib` 的 build 断言，防止再次把 packed seed
  当 dense 传入。
- **boot-refpre3.img**：139,321,344 B，md5 `e9cca43018897cc5d22082040150252a`，
  sha256 `1e3e13d3a9c82f9960df7c79d0d2c7e503e64df90dc2ae595a87e675c03c02c0`；
  payload `scratch-data.img` 1,032,320 B，`unixnu.toml` initrd =
  `Payloads/scratch-data.img`，ADT `PackedRAMDisk` + `TrustCache`，
  `darwinboot-memory-size=0x1_0000_0000`；FD 仍 `b5ed8475…`，
  trust cache fileset 66,248 B / `96f873df…`。

## 附录 D：boot-refpre3 实机交接成功与 boot-refpre4 入口探针（2026-12-10）

boot-refpre3（md5 `e9cca430…`）上机最后几行：

```
DARWINBOOT: ARM64 va=0xFFFFFFF004004000 pa=0xC0004000 args=0xC41F4000 entry=0xC3EFA4B8 owned=0x100000000
DARWINBOOT: video base=0x9C000000 display=1 row=4320 width=1080 height=2376 depth=32
DARWINBOOT: command line: -v debug=0x14e boot-progress=2 amfi_get_out_of_my_way=1 -no_slto_panic kt_fixed_zones=120 disable-watchdogd=1
DARWINBOOT: inputs validated; exiting boot services
```

随后左下角绿色交接条出现，再 900E 复位。按 `/zh/guide/debugging`，绿色条是
DarwinEnter 在 ExitBootServices 之后画的，说明 **4 GiB 窗口、PackedRAMDisk
（1,032,320 B）、trust cache、ADT 全部通过，已经跳到内核入口前**；绿色条之后的
900E 属于内核入口阶段（MMU 关闭/打开前后）。

boot-refpre4 的探针设置（`scripts/patch-xnu-entry-probe.py`，
`logs/payload-patch.log`）：

```
patched kernel.macho: stage 1 blue bar, stage 2 magenta bar, stage 3 reset 6 s after the MMU is on
```

- stage 1：kernel entry（MMU off）画蓝色条；
- stage 2：MMU enable 前画品红色条；
- stage 3：MMU 打开后等 6 秒再 PSCI SYSTEM_RESET——6 秒后自动重启 = MMU 已开；
  品红条后立即 900E = 死在 MMU 关闭阶段。
- `panic_screen` 本次**未启用**：panic 探针 0xA1F 字节，而装了 stage 3 后入口
  padding 只剩 0x9D0 字节（0x...A620..0x...AFF0），工具拒绝组合；仅装 panic
  screen + `--no-reset` 时可用 0xA30 字节，够放。等 MMU 阶段结论出来后，可另出
  纯 panic-screen 版本。
- 内核参数在原有 7 项后加 `build-tag=refpre4`（便于拍照确认镜像）。
- payload 内 `kernel.macho` 是打过探针的副本：55,603,200 B，
  sha256 `59415333191ab9cd35f9dac23a4d7b41942acb7a93e17bad88ac1c33074aad9b`；
  源 kernel 仍是 `5041a6d1…`。ADT 仍是 `PackedRAMDisk` + `TrustCache`、
  `darwinboot-memory-size=0x1_0000_0000`、D22。
- **boot-refpre4.img**：139,321,344 B，md5 `e840eefcf9ca38485d72f7554487f05a`，
  sha256 `7c63628fd26f7d13c554698fb2562c79442a51bb4a8bf7b47f370e925e95247c`，
  FD 仍 `b5ed8475…`。

## 附录 E：boot-refpre4 的 MMU 里程碑与 boot-refpre5 的 panic 屏幕（2026-12-10）

boot-refpre4（md5 `e840eefc…`）上机：绿条 → 蓝条 → 品红条 → 约 6 秒后自动重启。
按 `/zh/guide/debugging`，蓝条 = kernel entry（MMU off）已执行，品红条 = 到
MMU enable 前已执行，6 秒后的复位是 stage 3 探针主动触发的 PSCI SYSTEM_RESET，
因此 **MMU 已成功打开、内核早期代码在跑**；这是继交接成功后的第二个里程碑。
之后的停住发生在 MMU 打开后的早期内核路径（未到平台专家/用户态）。

boot-refpre5 只装 panic 屏幕（`--panic-screen --no-reset`，无 stage 3），
`logs/payload-patch.log`：

```
patched kernel.macho: stage 1 blue bar, stage 2 magenta bar, no reset probe, panic screen (0xa1f bytes at 0xfffffff0073fa5c0; common funnel at 0xfffffff0072700dc)
```

- panic 探针 0xA1F 字节放在 0x...A5C0（无 stage 3 时 padding 0xA30 字节），
  `_panic` 与 `_panic_trap_to_debugger` 公共漏斗都挂上，pan 文本会留在屏幕上。
- kernel_args：原有 7 项 + `build-tag=refpre5 kextlog=0xfff cs_debug=0x40`。
- payload 内核副本 55,603,200 B，sha256
  `3813653675290f15c643c475f31b2893bc4d615bc4fa2f8eb05de68050ee4962`；
  源 kernel 仍 `5041a6d1…`。
- ADT 仍 `PackedRAMDisk` + `TrustCache`、`darwinboot-memory-size=0x1_0000_0000`、
  D22；Data seed 1,032,320 B；trust cache fileset 66,248 B。
- **boot-refpre5.img**：139,321,344 B，md5 `1699753fb1fbc2e3ec526f09abd8b645`，
  sha256 `767ddf6e0856f3546da8685a191ad121365f4fa8b01c5fe7a67ad91d47f602c9`，
  FD 仍 `b5ed8475…`。
- 预期：panic 文本保留在屏幕，可直接看到停在哪个 provider/阶段（缺 PMGR、
  存储驱动、AMFI 等）。

## 附录 F：boot-refpre5 无 panic 文本的原因与 boot-refpre6 的单点二分（2026-12-10）

boot-refpre5（md5 `1699753f…`）上机：绿 → 蓝 → 品红 → 约 6 秒后 900E，**没有任何
panic 文本**。payload-patch.log 明确是 `no reset probe`（stage 3 未安装），
kernel_args 里也没有任何 reset 参数，所以 6 秒复位来自内核侧（XNU panic 的自动
重启或异常复位），不是 stage 3 残留。

### panic 屏幕为什么画不出

- `.config` 里 **没有** `CONFIG_XNU_DT_PANIC_REGION`（0 条）。
- ADT `/chosen` **没有** `embedded-panic-log-size`，也没有 `pram` 节点/`reg`
  （参考 ADT 两者都有：`pram reg = 0x9F400000/0x800000`，
  `embedded-panic-log-size = 0x800`）。
- 构建使用 `MACHINE_CONFIGS=BCM2837`（`scripts/build-xnu-4k-baseline.sh:148`），
  即 `ARM64_BOARD_CONFIG_BCM2837`，`pexpert/arm64/BCM2837.h` 把
  `PLATFORM_PANIC_LOG_PADDR` 定义为 **0x3C0FC000**。在 `XNU_DT_PANIC_REGION`
  未开时，`pexpert/arm/pe_init.c::check_for_panic_log()` 走非 DT 分支：
  `ml_io_map_wcomb(0x3C0FC000, 16 KiB)` 后读一个字并 bzero 16 KiB。
  SM8250 上该地址不是 RAM；fuxi 的 xnu-10063 记录里这正是
  `PE_create_console` 处的停机点，开 `XNU_DT_PANIC_REGION` 后到 bsd_init。
  这是本板 MMU 打开后停机的**首要嫌疑**（`_arm_init` 的第 45 个调用）。
- panic 屏幕本身（`scripts/xnu-panic-screen.c`）用 `vinfo` 在 framebuffer 上画；
  在 `PE_create_console`/`machine_startup` 建立 console/video 记录之前
  `vinfo` 无效，所以即使 panic 也不会出字。**结论：当前停点早于 console，
  panic 屏幕不可用；必须用 reset-after 二分。**
- 想用 DT panic 区（同时让 panic 文本可存）需要内核重编：开
  `CONFIG_XNU_DT_PANIC_REGION`，并在 ADT 加 `pram` 节点
  （`reg = <0x9F400000 0x80000>`，即内存表里的 Panic Log 区）与
  `/chosen embedded-panic-log-size`（≤ reg 大小，参考值 0x800）。本次未改内核。

### `_arm_init` 的早期调用路径（kernel.macho 符号表，供每次一个二分）

| # | call VA | symbol | # | call VA | symbol |
| --- | --- | --- | --- | --- | --- |
| 15 | 0xfffffff0079afc34 | _ml_parse_cpu_topology | 42 | 0xfffffff0079afe64 | _serial_set_on_demand |
| 18 | 0xfffffff0079afca0 | _thread_bootstrap | 44 | 0xfffffff0079afe94 | _switch_to_serial_console |
| 20 | 0xfffffff0079afcb4 | _cpu_bootstrap | 45 | 0xfffffff0079afea4 | **_PE_create_console（首要嫌疑）** |
| 21 | 0xfffffff0079afcb8 | _rtclock_early_init | 46 | 0xfffffff0079afeac | _PE_init_printf |
| 23 | 0xfffffff0079afcc8 | _kernel_startup_bootstrap | 47 | 0xfffffff0079afeb4 | _cpu_machine_idle_init |
| 24 | 0xfffffff0079afccc | _timer_call_init | 48 | 0xfffffff0079afec4 | _PE_init_platform |
| 25 | 0xfffffff0079afcd0 | _cpu_init | 49 | 0xfffffff0079afed8 | _ml_map_cpu_pio |
| 26 | 0xfffffff0079afcd4 | _processor_bootstrap | 50 | 0xfffffff0079afee0 | _cpu_timebase_init |
| 31 | 0xfffffff0079afd5c | **_arm_vm_init（refpre6）** | 51 | 0xfffffff0079afee4 | _kptimer_curcpu_up |
| 32 | 0xfffffff0079afd70 | _patch_low_glo | 52 | 0xfffffff0079afee8 | _PE_init_cpu |
| 33 | 0xfffffff0079afd74 | _PE_consistent_debug_inherit | 53 | 0xfffffff0079afef0 | _fiq_context_init |
| 34 | 0xfffffff0079afd78 | _serial_init | 57 | 0xfffffff0079aff74 | _early_random |
| 35 | 0xfffffff0079afd84 | _kernel_startup_initialize_upto | 58 | 0xfffffff0079aff90 | _machine_startup |

（`_kernel_bootstrap`/`_vstart`/`_bsd_init` 不在 `_arm_init` 的直接 `bl` 里，
reset-after 不能用；完整 66 条调用见本次记录的数据。）

建议顺序（refpre6 之后每次一个）：`_serial_init` → `_kernel_startup_initialize_upto`
→ **`_PE_create_console`**（若前面的都过，这里按 BCM2837 证据最可能停）→
`_PE_init_printf` → `_machine_startup`。

### boot-refpre6

- `panic_screen = false`，`entry_probe_reset_delay = 6`，
  `entry_probe_reset_after = "_arm_vm_init"`（`--in _arm_init --occurrence 1`）。
- payload-patch.log：
  `patched kernel.macho: stage 1 blue bar, stage 2 magenta bar, stage 4 reset after call #1 to _arm_vm_init in _arm_init (at 0xfffffff0079afd5c)`
- payload 内核副本 sha256
  `eedf0a8cefa347ad9c1b9a6c9353b02d4968406c502bc04ff2e2b826126c5407`；
  ADT 仍 PackedRAMDisk + TrustCache、4 GiB、D22。
- **boot-refpre6.img**：139,321,344 B，md5 `570fc9085ff273435217041fc5be44e2`，
  sha256 `b9fdecb967b485e9978452cb929de7c80d3ee1f427ce3961f0ad9e638436f7be`。
- 判读：品红后 6 秒复位 = 已过 `_arm_vm_init`；品红后立即 900E = 未过。

## 附录 G：boot-refpre6 过 `_arm_vm_init` 与 boot-refpre7 打 `_PE_create_console`（2026-12-10）

boot-refpre6（md5 `570fc908…`）上机：绿 → 蓝 → 品红 → **约 6 秒后**重启。
stage 4 的语义是“`_arm_vm_init` 调用返回后等 6 秒再复位”，所以 6 秒后复位
= **内核已走过 `_arm_vm_init`**（MMU 初始化完成），与此前“MMU 后停机”的判断
一致；停机点在 `_arm_vm_init` 之后。

boot-refpre7 按“每次一个符号”直接打 `_arm_init` 第 45 个调用
`_PE_create_console`（VA `0xfffffff0079afea4`），这是 BCM2837
`0x3C0FC000` 首要嫌疑的验证点：

- `panic_screen = false`，`entry_probe_reset_delay = 6`，
  `entry_probe_reset_after = "_PE_create_console"`，args 加
  `build-tag=refpre7`。
- payload-patch.log：
  `patched kernel.macho: stage 1 blue bar, stage 2 magenta bar, stage 4 reset after call #1 to _PE_create_console in _arm_init (at 0xfffffff0079afea4)`
- payload 内核副本 sha256
  `8368b7a6dbd538e30c04caf531bd40d8109e3adbde35861b25fe362e1e2eb48c`；
  源 kernel 仍是 `5041a6d1…`（内核线加 `CONFIG_XNU_DT_PANIC_REGION` 的重编
  还没并入本镜像；汇合后需用新 kernel 重出）。
- **boot-refpre7.img**：139,321,344 B，md5 `0253c8adc4b893ead380a65eb483b0e4`，
  sha256 `4cce8aba977cdd7ac97309e1d86c00b4d6d91815d37161e46cfcc1ae977e44fa`。
- 判读：品红后 **6 秒复位 = `_PE_create_console` 已返回**（BCM2837 0x3C0FC000
  的怀疑不成立，问题在更后）；**立即 900E = 死在 console 创建之前/之中**
  （落在 `_serial_init` → `_kernel_startup_initialize_upto` →
  `_PE_create_console` 之间）。
- 与内核线汇合：新 kernel 若开 `CONFIG_XNU_DT_PANIC_REGION`，`PE_create_console`
  将读 ADT `pram` + `/chosen embedded-panic-log-size` 而不是 BCM2837 固定地址；
  我们目前 ADT 还没有这两个属性，届时需要一起补 `pram reg = 0x9F400000/0x80000`
  与 `embedded-panic-log-size = 0x800`，否则 DT 分支会在缺属性时直接 return。

## 附录 H：DT_PANIC_REGION 内核汇合与 boot-refpre8 的 15 秒去歧义（2026-12-10）

### 内核线已汇合

- `out/.../.config` 现有 `CONFIG_XNU_DT_PANIC_REGION=y`；内核
  `kernel.macho` 为 55,603,200 B、sha256
  `2630bd6bdda21ee33a6074d48cb862b2e7f491e6fc7572ca8c39763314f84966`
  （不再是 `5041a6d1…`）。
- ADT 侧接上 DT panic 区：`[payload.adt] panic_log_region = "0x9F400000:0x800000"`
  在根节点生成 `pram { reg = <0x9F400000 0x800000> }`；`/chosen`
  `embedded-panic-log-size = 0x800` 由 OS profile 的 `[adt.chosen.u32]` 提供
  （最初生成器又追加了一次，导致属性重复；已改成只生成 pram，并校验 profile 值
  ≤ reg 大小）。内核 `check_for_panic_log()` 因此走 DT 分支：读 `pram` 的 `reg`、
  用 `embedded-panic-log-size`（0x800）在 0x9F400000 映射，而不是 BCM2837 的
  0x3C0FC000。

### refpre7 的复位到底是什么

- stage 4 的补丁只在调用点插入一段 cave：先执行原 `bl`，再用 `cntpct` 等
  6 秒，然后 `SMC #0`（PSCI SYSTEM_RESET, 0x84000009）并 WFE。它**不改写**
  panic 复位路径；refpre7 也没有装 panic screen。
- 但 refpre7 的 stage-4 延时正好是 6 秒，而 XNU panic 的自动重启也在 5–6 秒，
  900E 又是崩溃屏而不是干净 fastboot，所以“6 秒后复位”无法区分
  “stage 4 主动复位”与“内核 panic 自动复位”。这正是 refpre8 把延时改成
  15 秒的原因。

### boot-refpre8（最终版：panic screen，无 stage 4）

- 内核线已汇合：`kernel.macho` md5 `9979c698893dd973409f7a7f468788de`、sha256
  `2630bd6bdda21ee33a6074d48cb862b2e7f491e6fc7572ca8c39763314f84966`、
  55,603,200 B；`CONFIG_XNU_DT_PANIC_REGION=y`，pe_init.o 不再引用
  0x3c0fc000（内核 worker 的反汇编核对）。
- `panic_screen = true`，无 `entry_probe_reset_delay`/`_after`，即
  `--panic-screen --no-reset`；args 保留 -v/debug=0x14e/boot-progress=2/原有项，
  加 build-tag=refpre8 kextlog=0xfff（本版去掉 cs_debug=0x40）。
- payload-patch.log：
  `patched kernel.macho: stage 1 blue bar, stage 2 magenta bar, no reset probe, panic screen (0xa1f bytes at 0xfffffff0073fa5c0; common funnel at 0xfffffff0072700dc)`
- payload 内核副本 sha256
  `c34bec31a938c15448cdd8ec36187b86dde487c290173f0695fc4aabf5e067e7`。
- 从 payload.img 解出的 ADT（12,956 B）证据：根节点 `pram`（name=pram，
  各 1 份；reg `0x9F400000/0x800000`）与 `/chosen embedded-panic-log-size`
  1 份（len 4 = 0x800）；PackedRAMDisk + TrustCache、4 GiB、D22 不变。
- **boot-refpre8.img**：139,321,344 B，md5 `8975bb05d7bba49f34935aec8cc079ac`，
  sha256 `d69fb095b8c6be9a307a868fa355f4dbf48c713e8ddec30b1c1c01f7aaac0e43`。
- 上一版 15 秒 stage-4 的 refpre8（md5 `faf6f600…`）已被本版取代。
- 预期：`PE_create_console` 走 DT 分支（在 0x9F400000 映射 0x800 字节），不再
  映射 BCM2837 0x3C0FC000；内核应继续到 bsd_init，屏幕上出现诊断页/panic 文本
  或走得更远。

## 附录 I：console 创建通过（实机）与 boot-refpre9 打 `_PE_init_printf`（2026-12-10）

- 实机（15 秒 stage-4 refpre8，md5 `faf6f600…`）：品红条后约 **15 秒自动重启**，
  即 `_PE_create_console` 调用返回后 stage 4 才复位 → **console 创建已通过**，
  DT_PANIC_REGION 内核生效、BCM2837 0x3C0FC000 分支正式排除；停机点在
  `_PE_create_console` 之后。
- 最新 panic 版 refpre8（md5 `8975bb05…`，只装 panic 屏幕、无复位）仍在
  `/opt/in2020/boot/boot-refpre8.img`，coordinator 可先刷它拿 panic 文本。
- boot-refpre9（备好待刷）：`entry_probe_reset_after = "_PE_init_printf"`
  （`_arm_init` 第 46 个调用，新内核 VA `0xfffffff0079aff74`）、
  `entry_probe_reset_delay = 15`、`build-tag=refpre9`，其余同 refpre8。
  payload-patch.log：
  `patched kernel.macho: stage 1 blue bar, stage 2 magenta bar, stage 4 reset after call #1 to _PE_init_printf in _arm_init (at 0xfffffff0079aff74)`
- kernel.macho md5 `9979c698…` / sha256 `2630bd6b…`；payload 内核副本
  `5fe5abd0…`；ADT 仍含 pram + embedded-panic-log-size，PackedRAMDisk +
  TrustCache、4 GiB、D22 不变。
- **boot-refpre9.img**：139,321,344 B，md5 `0cd892318d30172e89d934fd17da5060`，
  sha256 `4e1a656cfcf14bf9a842b65429354e04422afe8a1f093b4ef245f1c0da257ec0`。
- 判读：约 15 秒后干净重启 = `_PE_init_printf` 已返回，停机更后
  （`_machine_startup` #58 / `kernel_bootstrap` / `bsd_init`）；15 秒前 900E
  = 死在 `_PE_create_console` 与 `_PE_init_printf` 之间/之中。
- refpre10（`_machine_startup`，15 秒）只需把 `entry_probe_reset_after` 换成
  `_machine_startup`、build-tag 换 refpre10，其余不变，可随时出。

## 附录 J：`failed to get mix-n-match policy: 2` 的符号化、根因与 boot-refpre9（2026-12-10）

### frames 符号化（kernel.macho 符号表；无需再减 slide）

帧地址直接落在 kernel.macho 的 VA 空间：预链接组件集合在生成镜像时已经应用了
collection slide `-0xdcc000`，再减一次会把地址推出任何段。因此用 nm 的链接 VA
直接查表即可：

| frame | 符号 / 模块 |
| --- | --- |
| 0xFFFFFFF004920F60 | `com.apple.security.AppleImage4` __TEXT（预链接组件；符号表无该 kext 函数名） |
| 0xFFFFFFF00491BB30 | `com.apple.security.AppleImage4` |
| 0xFFFFFFF004928420 | `com.apple.security.AppleImage4` |
| 0xFFFFFFF00786F768 | `OSKext::start(bool)+0x24c` |
| 0xFFFFFFF00786C7CC | `OSKext::load(...)+0xe8` |
| 0xFFFFFFF00786CA50 | `OSKext::load(...)+0x36c` |
| 0xFFFFFFF00786BAE4 | `OSKext::loadKextWithIdentifier(...)+0xac` |
| 0xFFFFFFF00786BA00 | `OSKext::loadKextWithIdentifier(...)+0x50` |
| 0xFFFFFFF0079B9088 | `KLDBootstrap::loadSecurityExtensions()+0x174` |
| 0xFFFFFFF007976F34 | `mac_policy_initmach+0x18` |
| 0xFFFFFFF0072B428C | `kernel_bootstrap_thread+0x31c` |
| 0xFFFFFFF0073FC4A0 | `Call_continuation+0x40`（栈底续接跳板，**不是 panic 代码本身**） |

调用链读作：`kernel_bootstrap_thread → KLDBootstrap::loadSecurityExtensions →
OSKext::loadKextWithIdentifier/load/start`（装载 `com.apple.security.AppleImage4`）
→ AppleImage4 代码 → `mac_policy_initmach` → panic。组件列表里
`com.apple.security.AppleImage4` 与 `com.apple.driver.AppleMobileFileIntegrity`
都在（30 components），`0x49xxxxx` 三帧就是 AppleImage4 的代码。

### 为什么是 error 2、需要什么

- 打开源码里没有任何 `mix-n-match` 字面量：该策略逻辑在闭源
  `AppleImage4` 里；它作为 MAC policy 在 KLD `loadSecurityExtensions` 阶段被
  `OSKext::start`，回调进内核的 `security/mac_base.c:mac_policy_initmach()`。
- `2` = ENOENT：它向 `/chosen` 要 iBoot 本来会发布的属性，取不到就返回
  ENOENT。设备记录（nx769j、nuwa）给了同一结论：AppleImage4 在
  `mac_policy_initmach` 阶段需要 `/chosen/mix-n-match-prevention-status`
  及其相关 u32、`/chosen/boot-manifest-hash`、
  `/chosen/manifest-properties/BNCH`；nuwa 记录还给出
  `mix-n-match-prevention-status` 的实测长度 4、值 0，并指出 BNCH 缺失是下一个
  panic 点。
- `amfi_get_out_of_my_way=1` 覆盖不到这里（这是 AppleImage4 的 mac policy
  初始化，不是 AMFI 的用户态校验路径）。
- 关键判断：**panic 的是 AppleImage4，不是 AMFI**；只把 AMFI 从 prelink 闭包
  移出并不直接修这个问题（除非闭包连带把 AppleImage4 也丢掉）。

### 修复方案

- **a) 移出 AMFI（不推荐先做）**：需要在 XnuPrelink 的 MH_EXECUTE `plan()` 里
  实现等价排除（当前只有 `fileset_emit.py` 支持前导 `!`），并重编内核；且
  AppleImage4 是独立组件，只有依赖闭包同时丢掉它才有效，还会牵动 CoreTrust/
  AppleMatch 与内核 MAC 框架的预期。风险高、验证慢。
- **b) 补 iBoot policy（本轮采用）**：payload ADT 增加
  `mix-n-match-prevention-status=0`、`amfi-only-platform-code=0`、
  `certificate-production-status=0`、`effective-production-status-ap=0`、
  `certificate-security-mode=1`、`effective-security-mode-sep=1`、
  `boot-manifest-hash`（48 B 固定值）、`/chosen/manifest-properties/BNCH`
  （32 B 固定值）。来源：nx769j/nuwa 设备记录 + 参考 ADT 的同名 u32 值。
  风险：没有签名 manifest 链，两个 hash 是固定占位值；如果下一跳报
  AMNM/secure-boot-level，再按同样方式补。生成器为此支持
  `[adt.manifest_properties.*]`。

### boot-refpre9（policy 版）

- 只改 ADT policy，保留 panic 屏幕（`--panic-screen --no-reset`，stage 3/4 均无），
  `build-tag=refpre9 kextlog=0xfff`，内核仍 `9979c698`/`2630bd6b`。
- payload-patch.log：
  `patched kernel.macho: stage 1 blue bar, stage 2 magenta bar, no reset probe, panic screen (0xa1f bytes at 0xfffffff0073fa5c0; common funnel at 0xfffffff0072700dc)`
- ADT 实测（从 payload.img 解出）：`mix-n-match-prevention-status` len 4 = 0、
  `amfi-only-platform-code` 0、`certificate-production-status` 0、
  `effective-production-status-ap` 0、`certificate-security-mode` 1、
  `effective-security-mode-sep` 1、`boot-manifest-hash` len 48、
  `BNCH` len 32、pram + embedded-panic-log-size 仍在。
- **boot-refpre9.img**：139,321,344 B，md5 `72ff73a0c4b0892314b8cb33fe9cb212`，
  sha256 `34a0ab127fab2d2dbd260e10a99f2f907a3273fec5ca043d8d6618747052bd21`。
- 预期：mix-n-match policy 不再 ENOENT；若还 panic，屏幕会给出下一个
  属性/阶段（例如 BNCH/AMNM/secure-boot-level），继续按同一方法补。

## 附录 K：参考 ADT 的 /chosen 策略字节与 boot-refpre10（2026-12-10）

### 参考 ADT 的确切值（boot-gpudiag8 的 payload ADT，14,048 B）

从 `/tmp/refpay/adt.bin`（由 boot-gpudiag8 的 ramdisk 解出）逐属性读出：

| 属性 | 长度 | 字节（hex） |
| --- | --- | --- |
| certificate-production-status | 4 | 00000000 |
| effective-production-status-ap | 4 | 00000000 |
| certificate-security-mode | 4 | 01000000 |
| effective-security-mode-sep | 4 | 01000000 |
| amfi-only-platform-code | 4 | 00000000 |
| embedded-panic-log-size | 4 | 00000800 |
| crypto-hash-method | 9 | 736861322d33383400（"sha2-384"） |
| text-fixups | 232 | 以 NUL 分隔的 `dyld_shared_cache_arm64.15,...` / `dyld_shared_cache_arm64.13,...` / `BTAudioHALPlugin,...` 串 |

参考 ADT **没有** `mix-n-match-prevention-status`、`boot-manifest-hash`、
`manifest-properties/BNCH`。参考的 `text-fixups` 是 **dyld shared cache** 的
文本修复条目（针对参考 IPSW 的用户态缓存），不是内核 text 的地址；照搬到我们
16.5 的 kernel/dyld 上会改错对象，因此本版**不复制**。

### 源码侧 grep 与读取来源

- 开源 XNU（`bsd/`、`iokit/`、`osfmk/`）里没有 `mix-n-match` 字面量，逻辑在
  闭源 `com.apple.security.AppleImage4`（组件表在列）。
- 预链接镜像里该 panic 消息附近（0x1107be2）的字符串序列是：
  `failed to get mix-n-match policy: %d` → `/chosen/manifest-properties` →
  `failed to get manifest properties` → `failed to read boot nonce hash:
  secure boot level = %#llx: %d` → `mix-n-match-prevention-status` →
  `boot-manifest-hash`；另有 `BNCH`、`AMNM`、`allow mix-n-match`、
  `chip allows mix-n-match` 等。可见它读的是 `/chosen` 的
  `mix-n-match-prevention-status` / `boot-manifest-hash` /
  `manifest-properties`（BNCH），以及芯片的 AMNM 能力。
- `/zh/concepts/security`「AMFI 策略」：`/chosen/amfi-only-platform-code`
  让 AMFI 保持在平台代码策略；`[kernel.prelink] early_security_init` 在指定
  地址运行原始 AMFI 初始化器。我们的 profile 里 `early_security_init`
  是**故意留空**的（AMFI kext 0 symbols、start 签名是
  `(kmod_info*, void*)` 而非 `void(void)`，识别它是逆向任务），
  `kernel.json` 的 `early_security_initializers` 也是 `{}`。参考 sheng 线可能
  设置了它——这是本版之外仍需注意的输入；若 refpre10 仍 panic，下一步应查
  `early_security_init`。

### boot-refpre10（参考策略版）

- 只改 ADT：按参考原值发布五个 u32（`amfi-only-platform-code=0`、
  certificate/effective production status 0、certificate/effective security
  mode 1），并**移除**上一版试探性的 `mix-n-match-prevention-status`、
  `boot-manifest-hash`、`manifest-properties/BNCH`（参考没有，先按参考的
  “已验证组合”验证 `amfi-only-platform-code` 是否单独成立）；`pram` 与
  `embedded-panic-log-size` 保留给 panic 屏幕。panic 屏幕保留
  （`--panic-screen --no-reset`），`build-tag=refpre10`。
- ADT 实测：五个 u32 的 hex 与参考逐字节一致（见上表），无
  mix-n-match-prevention-status/boot-manifest-hash/BNCH。
- payload-patch.log：
  `patched kernel.macho: stage 1 blue bar, stage 2 magenta bar, no reset probe, panic screen (0xa1f bytes at 0xfffffff0073fa5c0; common funnel at 0xfffffff0072700dc)`
- **boot-refpre10.img**：139,321,344 B，md5 `bc51de7eb7a2bcf66ba090e9422933ed`，
  sha256 `a679a01a9ca522b26644df4d436b60fba7c5a7dce6fc4fbf2f12d635b662484d`。
- 备选：上一版 `boot-refpre9.img`（md5 `72ff73a0…`）是“五个 u32 + 试探性
  mix-n-match/BNCH”的超集；若 refpre10 仍报 mix-n-match，可直接刷它对比，
  或在 refpre10 基础上把 BNCH/mix-n-match-prevention-status 加回。

## 附录 L：AppleARMCPU 的 CPU 配置 panic 与 boot-refpre10（2026-12-10）

### frames 符号化

| frame | 符号 / 模块 |
| --- | --- |
| 0xFFFFFFF004861CB0 | `com.apple.driver.AppleARMPlatform`（预链接组件，符号表无该 kext 函数名） |
| 0xFFFFFFF00482DA4C | `com.apple.driver.AppleARMPlatform` |
| 0xFFFFFFF0078CB1CC | `IOService::startCandidate(OSService*)+0x1b4` |
| 0xFFFFFFF0078CAA68 | `IOService::probeCandidates(OSOrderedSet*)+0xb40` |
| 0xFFFFFFF0078C4848 | `IOService::doServiceMatch(unsigned int)+0x2dc` |
| 0xFFFFFFF0078CCD88 | `_IOConfigThread::main(void*, int)+0x1d8` |
| 0xFFFFFFF0073FC4A0 | `Call_continuation+0x40`（栈底续接跳板） |

调用链：`_IOConfigThread::main → IOService::doServiceMatch → probeCandidates →
startCandidate` → AppleARMPlatform/AppleARMCPU 的 start；panic 文案里的
`AppleARMCPU.cpp:111` 是该 kext 对 `/cpus` 的校验。panic 消息附近的字符串还列出
`reg-private`、`l2-access-penalty`、`cluster-type`、`l2-cache-id`、`l3-cache-id`、
`l2-cache-size`、`l3-cache-size`、`no-aic-ipi-required`、`function-*` 和
`fromPath /cpus`。

### /cpus 子树对比（参考 payload ADT vs 我们）

参考（`/tmp/refpay/adt.bin`）与修复前（refpre9/refpre10 policy ADT）都是 8 个
节点、每节点 6 个属性（name + 5），结构一致：

| 属性 | 参考 | 我们（修复前） | 我们（refpre10） |
| --- | --- | --- | --- |
| cpu0-3 reg | 0x0/0x100/0x200/0x300 | 同 | 同 |
| cpu4-7 reg | 0x400/0x500/0x600/0x700 | 同 | 同 |
| state | cpu0 running，其余 waiting | 同 | 同 |
| device_type | cpu | cpu | cpu |
| compatible | cpu0-3 `arm,cortex-a55`；cpu4-7 `arm,cortex-a77` | 8×`qcom,kryo` | 与参考一致（4×A55 + 4×A77） |
| timebase-frequency | 0x124f800（19.2 MHz） | 同 | 同 |
| cluster-type / cpu-impl-reg / override-props / l2-cache-* / reg-private | **参考 payload ADT 里都没有** | 没有 | 没有（不臆造） |

参考 `/cpus` 节点本身只有 name；没有 `/cpus/timebase-frequency` 或
`#address-cells`。`/arm-io` 方面：参考有子节点 `intc`，我们之前为空；本轮把
GIC 导出为 `/arm-io/intc`（compatible `arm,gic-v3`、reg 0x17a00000/64KiB +
0x17a60000/1MiB、interrupt-controller、#interrupt-cells=3、interrupts、
interrupt-parent、phandle），与参考的“有 intc”对齐。参考 `/arm-io` 也没有其它
CPU 相关子节点。

### 修复

- SM8250 是 Kryo 585：4×Cortex-A55（cpu0-3）+ 4×Cortex-A77（cpu4-7，其中
  cpu7 为 prime）；这与参考 ADT 的 4×A55 + 4×A77 一致，也与我们
  `sm8250.dtsi` 的注释相符。修复只改 ADT 的 CPU 描述：在设备 DTS 用
  `&cpuN { unixnu,adt-compatible = "arm,cortex-a55|a77"; }` 标注，生成器优先用
  该属性写 ADT 的 `compatible`；硬件 DTB 仍保留 `qcom,kryo` 给 OS。
- 同时把 GIC 以 `unixnu,adt-name = "intc"` 导出到 `/arm-io`。
- 保留实机已验证的 Image4 policy（refpre9 72ff73a0 的五个 u32 +
  mix-n-match-prevention-status + boot-manifest-hash + BNCH），panic 屏幕保留；
  本版 `boot-refpre10` 因此取代之前 policy-only 的 bc51de7e。
- ADT 实测：cpu0-3 `compatible=arm,cortex-a55`、cpu4-7 `arm,cortex-a77`，
  reg/state/timebase 与参考一致；`/arm-io/intc` 已出现；policy 属性齐全。
- **boot-refpre10.img**：139,321,344 B，md5 `13a8f737125131b332d9694627c5a7c2`，
  sha256 `e8bf500d542f104b3bcdfed489af130893fe2f643c95f94298b34afa70a7af3f`。

## 附录 M：CPU 修复按协调要求改名 boot-refpre11（2026-12-10）

- 基线明确为 **refpre9（md5 72ff73a0）的 ADT**：保留 Image4 五个 u32
  （amfi-only-platform-code=0、certificate-production-status=0、
  effective-production-status-ap=0、certificate-security-mode=1、
  effective-security-mode-sep=1）+ `mix-n-match-prevention-status=0` +
  `boot-manifest-hash`（48 B）+ `/chosen/manifest-properties/BNCH`（32 B）+
  `pram` + `embedded-panic-log-size`，这些正是实机通过 AppleImage4 的组合。
- 在其上只加 CPU 修复：cpu0-3 `arm,cortex-a55`、cpu4-7 `arm,cortex-a77`
  （经 `unixnu,adt-compatible`），GIC 导出为 `/arm-io/intc`；panic 屏幕保留，
  无 stage 3/4。
- 为什么不用 refpre10（md5 bc51de7e）：它删掉了
  mix-n-match-prevention-status/boot-manifest-hash/BNCH，只留参考五个 u32，
  很可能退回 mix-n-match panic；按协调要求作废、不以其为基线。
- ADT 实测（从 payload.img 解出，13,752 B）：policy 属性齐全（见上），
  cpu0-3 `arm,cortex-a55`、cpu4-7 `arm,cortex-a77`，reg 0x0..0x700、state
  running/waiting、timebase 0x124f800 与参考一致；`/arm-io` 子节点 `intc`
  （arm,gic-v3、reg 0x17a00000/64 KiB + 0x17a60000/1 MiB）。
- payload-patch.log：
  `patched kernel.macho: stage 1 blue bar, stage 2 magenta bar, no reset probe, panic screen (0xa1f bytes at 0xfffffff0073fa5c0; common funnel at 0xfffffff0072700dc)`
- **boot-refpre11.img**：139,321,344 B，md5 `bf0e5398f12aa3ab4e46f3765ee6d539`，
  sha256 `5247a99ccfaa52c595cb4824808a83a816b575e9db027f6bbbde2998ba7e5355`。

### /cpus 对比表（参考 vs refpre11）

| 属性 | 参考 ADT | refpre11 |
| --- | --- | --- |
| cpu0-3 reg / state / compatible / timebase | 0x0-0x300 / running·waiting / arm,cortex-a55 / 0x124f800 | 相同 |
| cpu4-7 reg / state / compatible / timebase | 0x400-0x700 / waiting / arm,cortex-a77 / 0x124f800 | 相同 |
| device_type | cpu | cpu |
| cluster-type / cpu-impl-reg / override-props / l2/l3 / reg-private | 参考 payload ADT 中不存在 | 不添加 |

## 附录 N：`IODTGetICellCounts` 空指针（far=0）与 boot-refpre11 的 intc 对齐（2026-12-10）

### 符号化（pc/lr 与 frames）

| frame | 符号 |
| --- | --- |
| pc 0xFFFFFFF0078BADEC | `IODTGetICellCounts(IORegistryEntry*, UInt32*, UInt32*)+0x2c` |
| lr 0xFFFFFFF0078B910C | `IODTMapInterruptsSharing(IORegistryEntry*, OSDictionary*)+0x290` |
| 0xFFFFFFF0079B04C8 | `panic_with_thread_kernel_state+0x19c` |
| 0xFFFFFFF0073F8954 | `sleh_synchronous+0xd74` |
| 0xFFFFFFF0073F75A4 | `fleh_synchronous+0x28` |
| 0xFFFFFFF0078B8914 | `IODeviceTreeAlloc+0x6b8` |
| 0xFFFFFFF0079AD5C | IOKit 初始化路径（panic 屏打印的 15 位地址，符号表不能精确落点） |
| 0xFFFFFFF0078B8040 | `InitIOKit+0xa0` |
| 0xFFFFFFF0079758C0 | `PE_init_iokit+0x39c` |
| 0xFFFFFFF0072B4224 | `kernel_bootstrap_thread+0x2b4` |
| 0xFFFFFFF0073FC4A0 | `Call_continuation+0x40` |

### 反汇编与字符串

```
fffffff0078bade4: adrp x8, 0xfffffff007a99000
fffffff0078bade8: ldr  x1, [x8, #0x3b8]     ; gIODTInterruptCellKey = "#interrupt-cells"
fffffff0078badec: ldr  x8, [x0]              ; <<< 崩溃：x0 = regEntry = NULL，far=0
fffffff0078badf0: ldr  x8, [x8, #0x138]
fffffff0078badf4: blr  x8                    ; regEntry->getProperty(...)
```

附近字符串常量（文件内偏移）：`#interrupt-cells` 0x118258、`#address-cells` 0x11811f、
`interrupt-parent` 0x118233、`interrupt-controller` 0x118660（另有 0x10bf838）。

### 根因

`iokit/Kernel/IODeviceTreeSupport.cpp`：

- `IODTFindInterruptParent()`（528-549 行）先看节点自己的 `interrupt-parent`：
  有就 `FindPHandle(phandle)`；没有 `interrupt-parent` 但**有**
  `interrupt-controller` 时走 `else parent = NULL`；否则取父节点。
- `AddPHandle()`（476-486 行）只给**同时有 `#interrupt-cells` 和
  `AAPL,phandle`** 的节点登记 phandle；`FindPHandle()`（489-504 行）只查这份表。
- `IODTMapOneInterrupt()`（601-602 行）无条件把 `IODTFindInterruptParent()`
  的返回值传给 `IODTGetICellCounts()`，后者第一句就是
  `regEntry->getProperty(...)`；parent 为 NULL 时 `ldr [x0]` 空指针读，
  far=0、esr 0x96000005（同 EL 数据异常、translation fault level 1、读）。

我们的 `/arm-io/intc` 带 `interrupts`（GIC maintenance PPI）和自引用的
`interrupt-parent = <1>`，但只有普通 `phandle`、没有 `AAPL,phandle`，
于是 `FindPHandle(1)` 返回 NULL → `IODTGetICellCounts(NULL)` → 挂在
`InitIOKit → IODeviceTreeAlloc → IODTMapInterruptsSharing`。

### 参考 /arm-io/intc 与修复

| 属性 | 参考 | 我们（修复前） | 我们（修复后） |
| --- | --- | --- | --- |
| compatible | arm,gic-v3 | 同 | 同 |
| reg | 0x17a00000/64 KiB + 0x17a60000/1 MiB（32 B） | 同 | 同 |
| #interrupt-cells | 4 | 3 | 4 |
| redistributor-stride | 0x20000（8 B） | 无 | 0x20000 |
| interrupt-controller | 有（空值） | 有 | 有 |
| interrupts | **无** | 1 条（12 B） | **无** |
| interrupt-parent | **无** | 自引用 1（4 B） | **无** |
| phandle | 1 | 1 | 1 |

修复只改 ADT 的 intc：DTS 的 `&intc` 覆盖 `#interrupt-cells = <4>`、
`redistributor-stride = <0x20000>`，并 `/delete-property/ interrupts`、
`/delete-property/ interrupt-parent`。修复后 ADT 里不再有任何
`interrupts`/`interrupt-parent` 属性，只剩 intc 的 `interrupt-controller`，
`IODTMapInterruptsSharing` 对每个节点都直接返回，崩溃路径不再进入。
Image4 policy、CPU compatible、pram/embedded、panic 屏幕全部保留。

- **boot-refpre11.img**：139,321,344 B，md5 `b25845c8326f19356e084e39224da2b4`，
  sha256 `e5579de4eb8040c4e8094f036ad31f625e9ff83d6acea394e05be450fd67c6c1`。

## 附录 O：0x78BADEC 空指针的指令级定位与 boot-refpre12（2026-12-10）

### 先纠正一个前提

`pc 0xFFFFFFF0078BADEC` 不在 AppleARMPlatform/AppleARMCPU 的 __TEXT，而在
**内核** `__TEXT_EXEC`：文件偏移 0x8B6DEC（段 VM 0xFFFFFFF00722C000，文件
0x228000）。它对应 `IODTGetICellCounts(IORegistryEntry*, UInt32*, UInt32*)+0x2c`；
`lr 0xFFFFFFF0078B910C` 是 `IODTMapInterruptsSharing+0x290`（`IODTMapOneInterrupt`
被内联进来）。所以这不是 kext 在解析 CPU 属性，而是 IOKit 在把 ADT 装成
IODeviceTree 时映射中断。

### 指令窗口（pc 前后，节选）

```
fffffff0078bade0: mov  x20, x0                 ; regEntry
fffffff0078bade4: adrp x8, 0xfffffff007a99000
fffffff0078bade8: ldr  x1, [x8, #0x3b8]        ; gIODTInterruptCellKey = "#interrupt-cells"
fffffff0078badec: ldr  x8, [x0]                ; <<< far=0：x0 == 0，读 [x0]
fffffff0078badf0: ldr  x8, [x8, #0x138]        ; getProperty 虚表槽
fffffff0078badf4: blr  x8
```

调用点（同一函数内、`IODTMapOneInterrupt` 内联代码）：

```
fffffff0078b9090: ldr  x8, [x19]               ; regEntry
fffffff0078b9094: ldr  x8, [x8, #0x118]        ; getProperty
fffffff0078b909c: adrp x1, 0xfffffff00711c000
fffffff0078b90a0: add  x1, x1, #0x660          ; "interrupt-controller"
fffffff0078b90a4: blr  x8
fffffff0078b90a8: cbz  x0, 0x...90b4           ; 没有 interrupt-controller → 走父节点
fffffff0078b90ac: mov  x26, #0                 ; 有 interrupt-controller 但没有 interrupt-parent
fffffff0078b90b0: b    0x...90f8
fffffff0078b90f8: stur xzr, [x29, #-0x60]
fffffff0078b90fc: sub  x1, x29, #0x58          ; &icells
fffffff0078b9100: sub  x2, x29, #0x54          ; &acells
fffffff0078b9104: mov  x0, x26                 ; <<< parent = NULL
fffffff0078b9108: bl   0xfffffff0078badc0     ; IODTGetICellCounts
fffffff0078b910c: ldur w22, [x29, #-0x54]      ; lr
```

`x26` 的三个来源（对应源码 `IODTFindInterruptParent`）：0x78B90F4 的
FindPHandle 结果（解析不到 phandle 时为 NULL）、0x78B90AC 的显式 0
（节点有 `interrupt-controller` 但没有 `interrupt-parent`）、0x78B915C 的 0。
无论哪条，`x0=0` 被直接传给 `IODTGetICellCounts`，后者第一句
`regEntry->getProperty(...)` 就是 `ldr x8,[x0]`。

### 函数内字符串常量（adrp/add 解析）

| 地址 | 字符串 |
| --- | --- |
| 0xFFFFFFF00711C660 | `interrupt-controller`（0x78B909C 引用） |
| 0xFFFFFFF007118258 | `#interrupt-cells`（经全局 gIODTInterruptCellKey，0x78BADE8 加载） |
| 0xFFFFFFF00711811F | `#address-cells` |
| 0xFFFFFFF007118233 | `interrupt-parent` |
| 0xFFFFFFF00711C584 | `/opt/.../xnu-work/iokit/Kernel/IODeviceTreeSupport.cpp` |
| 0xFFFFFFF00711C696 | `unexpected %s:%d` |

另有一批通过 `ldr x1,[gIODT*]` 间接取的键（0xFFFFFFF007A993B8/0xFFFFFFF007A99388/
0xFFFFFFF007A99020 等），不是本函数直接 adrp 的字面量。

### 结论：不是“属性缺失返回 NULL 后解引用”，是“中断父节点/provider 未解析”

`x0` 是 **IORegistryEntry* 父节点指针**，不是属性值。它由
`IODTFindInterruptParent()` 给出：

- 节点有 `interrupt-controller` 但没有 `interrupt-parent` → 源码 544-545 行
  显式 `parent = NULL`（对应 0x78B90AC）；
- 有 `interrupt-parent` 但 `FindPHandle(phandle)` 查不到 → NULL（对应 0x78B90F4）。
  `AddPHandle` 只登记同时有 `#interrupt-cells` 和 **`AAPL,phandle`** 的节点
  （gIODTPHandleKey 就是 `AAPL,phandle`），我们之前只发普通 `phandle`。

我们旧版 `/arm-io/intc` 正好两条都占：带 `interrupts`（GIC maintenance PPI）
+ `interrupt-controller` + 自引用 `interrupt-parent = <1>` + 普通 `phandle`，
所以 `FindPHandle(1)` 返回 NULL，`IODTGetICellCounts(NULL)` 就挂了。
实机刷的 refpre11 **bf0e5398** 就是这版旧形状；我上一版 intc 对齐的
**b25845c8** 还没上机。

### 精确修复

两选一，本轮采用 (a)：

- (a) 让 intc 与参考 ADT 完全一致：`#interrupt-cells=4`、
  `redistributor-stride=0x20000`、**删掉 interrupts 与 interrupt-parent**。
  参考 GIC 本来就没有 `interrupts`，`IODTMapInterruptsSharing` 第一句
  `getProperty("interrupts")` 为 NULL 就直接返回，不会进入映射，也就不可能
  传 NULL。ADT 里现在没有任何 `interrupts`/`interrupt-parent`（只剩 intc 的
  `interrupt-controller`），实测 `interrupt props: []`。
- (b) 若将来必须保留 interrupts，则给控制器发 `AAPL,phandle`（而不是只发
  `phandle`），让 `AddPHandle` 登记、`FindPHandle` 能解析；这一条留作后续。

Image4 policy、CPU compatible、pram/embedded、panic 屏幕全部保留。

- **boot-refpre12.img**：139,321,344 B，md5 `0ec04d6bf99319c5010be8b8ce9345a9`，
  sha256 `7c902ab36b44a3c7f764cd5d59df6d17622bf830559c6ebd54be95646e0610be`。

## 附录 P：0x4A80038 未定义指令与 boot-refpre13（2026-12-10）

### 符号化

| frame | 符号 |
| --- | --- |
| pc 0xFFFFFFF004A80038 | `IOAESAccelerator::IOAESAccelerator(OSMetaClass const*)`（符号表类型 A/absolute） |
| 0xFFFFFFF00799C9A4 | `NativeAES::MetaClass::alloc()+0x30` |
| 0xFFFFFFF00785D0C8 | `OSMetaClass::allocClassWithName(OSSymbol const*)+0x68` |
| 0xFFFFFFF0078CA5D4 | `IOService::probeCandidates(OSOrderedSet*)+0x6ac` |
| 0xFFFFFFF0078C4848 | `IOService::doServiceMatch(unsigned int)+0x2dc` |
| 0xFFFFFFF0078CCD88 | `_IOConfigThread::main(void*, int)+0x1d8` |
| 0xFFFFFFF0073F8E80 | `handle_uncategorized+0x1f0` |
| 0xFFFFFFF0073F7E44 | `sleh_synchronous+0x264` |
| 0xFFFFFFF0073F75A4 | `fleh_synchronous+0x28` |
| 0xFFFFFFF0073FC4A0 | `Call_continuation+0x40` |

pc 在 `__PLK_TEXT_EXEC`（VM 0xFFFFFFF004A00000 起，文件偏移 0x1B2C038），
**该处 64 字节全为 0**；调用链是 IOConfigThread → doServiceMatch →
probeCandidates → OSMetaClass::allocClassWithName → NativeAES::MetaClass::alloc
→ NativeAES 构造 → 基类 `IOAESAccelerator` 构造。`NativeAES` 是工程自带的
`drivers/SoftwareAES`（KernelConfigTables 里 `IOClass = NativeAES;
IOProviderClass = IOResources` 的内置 service），`IOAESAccelerator` 在
`com.apple.iokit.IOCryptoAcceleratorFamily`。

### 指令级

```
fffffff00799c9d8 <__ZN9NativeAESC1Ev>:
  ...
fffffff00799c9f4: bl 0xfffffff004a80038 <__ZN16IOAESAcceleratorC2EPK11OSMetaClass>
```

这是 `NativeAES::NativeAES()` 里的基类构造函数直调，BL 的立即数仍然编码
**原始地址 0x4A80038**；该地址在本次 prelink 输出的 `__PLK_TEXT_EXEC` 里是零页，
所以 instr=0。`kernel.json` 的 `instruction_relocation_complete=false`，
`bindings`（65,319 条）里没有 site=0x799C9F4 / target=0x4A80038 的条目；
`com.apple.kec.corecrypto` 与 `com.apple.iokit.IOCryptoAcceleratorFamily` 本来
就都在 `[kernel.prelink] roots`（29 项）里。

### 判断

**prelink 的指令重定位不完整**，不是运行时 provider 顺序问题，也不是 roots 或
ADT 缺项：x0 不是"属性 NULL"，而是一条静态 BL 直接跳进零页；两个 kext 都在闭包
里、都有 emitter extent，只是这条 kernel→component 的分支没被改写。实验性的
prelink 候选本来就把 `instruction_relocation_complete` 记为 false。

### 修复（本轮）

短期：在 `configs/instantnoodlep_defconfig` 里 `# CONFIG_XNU_NATIVE_AES is not
set`，让 KernelConfigTables 的 `#if XNU_NATIVE_AES` 个性不注册、软件 AES 驱动
不 force-load；重新构建内核后 NativeAES 符号数 0、`IOClass ... NativeAES` 字符串
0、`bl 0x4a80038` 引用 0，因此不会再走到这条未重定位分支。
长期：给 XnuPrelink 增加 kernel→component 的 BL/PC-relative 重定位后再打开
NativeAES（或在 SoftwareAES 侧改成运行期绑定），否则这条调用会一直是零页。

- 新内核：md5 `4ba2efe07de8a38df2a80d8dd4feff4a`，sha256
  `c224d03c66836318e021b14cdd2c05bc349bde78d321ddff573ec81c5113e128`。
- **boot-refpre13.img**：139,321,344 B，md5 `221d76aa980ba9a19c43ad6dc33a7d27`，
  sha256 `4f2fcf60d362cd2d97c486589f6b9ee8ed7a1740c57bcd31798dd90e41556f00`。
- ADT 不变：Image4 五个 u32 + mix-n-match-prevention-status + boot-manifest-hash +
  BNCH + pram + embedded-panic-log-size、cpu0-3 a55 / cpu4-7 a77、参考形状 intc、
  无 interrupts/interrupt-parent。payload 内核副本 sha256
  `9c4db02c5e908d76c4d5a729ab4d259d8b05f3db619e19b4d9792497d0be1b73`。

## 附录 Q：prelink 闭包排除能力与 AMFI 排除的硬依赖阻塞（2026-12-10）

### 实现

- `kits/XnuPrelink/native_prelink.py` 的 `plan(..., exclude=())`：exclude 里的
  identifier 不进入 roots、也不进入 BFS 的 OSBundleLibraries 展开；report 增加
  `excluded_components`。
- `kits/XnuPrelink/emit_prelink.py` 的 `emit(..., exclude=())` 透传。
- `scripts/emit-prelink-8796.py` 增加 `--exclude`（可重复）。
- `scripts/unixnu/kernel.py` 把 profile `[kernel.prelink] exclude` 列表变成
  `--exclude` 参数。
- profile 现在写 `"exclude" = []`：能力保留，AMFI 暂时不能列进去（下节）。
- 空列表时重新 prelink 与之前逐字节一致（kernel.macho 仍 md5
  `4ba2efe0…` / sha256 `c224d03c…`，components 30，AMFI 在列），说明改动是
  no-op，不会影响现有构建。

### AMFI 排除为什么被拒绝

把 `com.apple.driver.AppleMobileFileIntegrity` 放进 exclude 后，prelink 在
`native_prelink.py:218` 直接失败：

```
Undeclared pointer dependency com.apple.driver.AppleMobileFileIntegrity
from com.apple.security.sandbox
```

它检查每一条组件内指针：目标落在被排除组件的 extent 里就拒绝。用当前
`kernel.json` 的 65,319 条 bindings 统计，指向 AMFI 的指针：

| 来源 | 条数 |
| --- | --- |
| AMFI 自己（内部） | 650 |
| com.apple.security.sandbox | 11 |
| com.apple.iokit.IOMobileGraphicsFamily | 2 |
| com.apple.iokit.IOGPUFamily | 2 |

所以只排除 AMFI 会把 sandbox/IOMobileGraphics/IOGPU 的 15 条外部指针悬空；
排除它们又会连用户态基础组件一起丢掉，不能启动。闭包本身只少 AMFI 一个
（30 → 29），因为 AMFI 的依赖（ApplePMGR、AppleImage4、CoreTrust、
corecrypto、CoreAnalyticsFamily）都被其他 roots 共享——问题不在依赖图，
而在已发射组件对 AMFI 符号的指针引用。

### 替代方案（需要另一轮工作）

1. **PMGR nub（推荐）**：AMFI 的 `OSBundleLibraries` 里有
   `com.apple.driver.ApplePMGR`，它也在闭包里，但板级没有发布 PMGR service，
   AMFI 的 `ConfigurationSettings.cpp:152` 才 panic `AMFI: No PMGR?`。
   fuxi 线用 `CONFIG_XNU_SHENG_PMGR` + `build-fuxi-platform-power.py` +
   `sheng-pmgr=2` 让平台发布 ApplePMGRNub。本树没有 SHENG_PMGR/platform-power
   archive，需要为 SM8250 实现等价的 PMGR/AVS 发布（或移植 sheng 的
   platform-power）。风险：PMGR 寄存器语义与电源域时序，AMFI 对 nub 的
   personality 匹配；工作量：要读 AMFI 的查找路径并实现一个平台电源 nub，
   不是一两行。
2. **AMFI 形状 stub**：保留 AMFI 但让它的 PMGR 查找拿到一个最小 stub 对象
   （或在 AMFI 初始化前 stub 该接口）。风险：AMFI 会继续用这个对象做 policy/
   keystore 判定，stub 必须满足其不变量，否则会在更后面崩溃；工作量取决于
   AMFI 闭源实现，需逆向 `ConfigurationSettings` 的调用面。
3. **最小 AMFI 替身 kext**：导出 sandbox/IOMobileGraphics/IOGPU 引用的那 15 条
   指针所需符号，但不跑 AMFI 初始化。风险最高：语义不完整，后面任何 AMFI
   校验都可能失败；只适合作为定位手段。

因此本轮没有 boot-refpre14.img：排除在 prelink 层被硬依赖拒绝，而可行的
PMGR/stub 属于下一轮实现。当前最新可刷镜像仍是 boot-refpre13（md5
`221d76aa…`，kernel sha256 `c224d03c…`）；AMFI 符号行 4 条、
`AMFI: No PMGR?` 字符串 1 条（AMFI 仍被加载，符合预期）。

## 附录 R：10-27 参考的 AMFI/PMGR 做法与 boot-refpre14（2026-12-10）

### 10-27 用的不是 PMGR nub

`zhangp996/UniXNU-instantnoodlep-10-27`（clone 到
`/opt/in2020/vendor/instantnoodlep-10-27`）没有 PMGR/platform-power 实现，也没有
`CONFIG_XNU_SHENG_PMGR`、`build-*-platform-power.py` 或 `sheng-pmgr=*`。它用
**二进制补丁** `scripts/patch-amfi-nopmgr.py`：把它那份内核里 AMFI 的
`bl 0x4ac93e4`（PATCH_VA 0x4aaed04）改成 `b 0x4aaec4c`（同一函数的返回
epilogue），让 AMFI 跳过 `"AMFI: No PMGR?"` 这条 noreturn 分支继续走。CI 在
payload 前跑该脚本（macos-kernel.yml/build-payload.yml），其 porting.toml 明确
“payload 步骤拒绝未被 branch past 的 AMFI 调用”。它的 prelink roots 直接不含
AMFI，`amfi_get_out_of_my_way=1` 也保留。所以第 5 条成立：10-27 是 stub/补丁
路线，不是真 PMGR。

### 我们内核的对应点与移植

- AMFI 的 panic 调用在 **0xFFFFFFF00494E678**（`bl #3792`），其参数是
  `fmt=0x4061C35`（"AMFI: No PMGR?\n" @%s:%d）、`file=0x40619C4`
  （ConfigurationSettings.cpp）、`line=0x98`（152）；panic 帧
  0x494E67C/0x4935918/0x49356FC 与此吻合。它是冷块里的 noreturn 尾调，附近
  没有可直接返回的 epilogue，10-27 的地址不能机械套用。
- 采用等价“初始化前 stub”：AMFI 的 kmod start（kernel.json
  `module_entrypoints…start_va = 0x4942774`）是一个 trampoline：
  `adrp/add/ldr x2; cbz x2,+8; br x2; mov w0,#0; ret`。把
  `0x4942784: br x2 (0xd61f0040)` 改成 `b +4 (0x14000001)`，start 直接返回 0，
  OSKext 认为 AMFI 已启动但 ConfigurationSettings init 不运行。闭包不变，
  sandbox/IOMobileGraphics/IOGPU 的 15 条指针仍可解析。脚本：
  `scripts/patch-amfi-skip-init.py`（校验 0xd61f0040，幂等）。
- 风险：AMFI 未初始化，sandbox/IOGPU 对 AMFI 的 15 条直接指针可能指向未初始化
  状态；10-27 是“继续初始化并跳过检查”，语义上更接近可用。真正稳妥仍是
  PMGR nub（fuxi 的 SHENG_PMGR 路线在本树不存在，需要为 SM8250 实现/移植）。
- 结果是 **boot-refpre14**：内核被补丁后 sha256
  `e5f2c253e4b575c06c01b451be0cb0ba69df01d8bb82bdcca8e7df036ecfe320`、
  md5 `1b3037afc3f313b3b9a6000726be359c`；镜像 139,321,344 B，md5
  `20133780e84d9eb2c2b72bd5a9e8501f`，sha256
  `b10f5d7e9c83ebe8b978c8945c2bd45b83ca0b2abe64d7e3b80dc8cc137a1e4c`。
  components 仍 30（AMFI 在列），`AMFI: No PMGR?` 字符串仍 1 条（只改分支），
  nm 含 amfi 的行 4 条。其余保持 refpre13（NativeAES 关、Image4 policy、
  a55/a77、参考 intc、pram、panic 屏幕）。
- 注意：该补丁是对 prelink 输出的原地修改；再次 `unixnu build prelink` 会覆盖，
  需要把脚本接进构建流程（10-27 是接在 CI 的 payload 前）。另外本轮构建时
  另一条线正在改 board.toml（QcomXnuUsbDebug），kernel_args 一度变成
  usbdbg1/qcom-usb-debug=1，已恢复成 refpre14 的 refpre13 等价参数；board.toml
  的提交里同时带着那条线的未完成改动，coordinator 需要拆开看。

## 附录 S：AMFI "No PMGR?" 的真实分支与 boot-refpre15（2026-12-10）

- 验证 refpre14 镜像：从 ptools 的 boot-refpre14.img 解出 payload kernel.macho，
  0x4942784 确实是 0x14000001，说明 kmod start 的补丁在镜像里；但实机 panic
  帧全在 0x493xxxx（0x494E67C/0x4935918/0x49356FC），kmod start
  0x4942774 不在栈上——**AMFI 的实际初始化不走 kmod-start trampoline**，所以那
  个补丁无效。
- 真实路径：AMFI ConfigurationSettings 的冷块 0x493590C（`mov x0,x21; mov
  x1,x21`）在 0x4935914 `bl 0x494E640`（fatal helper，其内部 0x494E678 调
  panic，参数 fmt 0x4061C35、file ConfigurationSettings.cpp、line 152）。
  调用者返回地址 0x4935918 与帧完全吻合。
- 精确补丁：0xFFFFFFF004935914 原始 4 字节 `0x9400634B`（bl 0x494E640）→
  `0x17FFFFD6`（b 0x493586C，即同一函数的 epilogue：
  ldp x29,x30,[sp,#64] / ldp x20,x19,[sp,#48] / ldp x22,x21,[sp,#32] /
  add sp,sp,#80 / ret）。冷块用 x21（本函数的 callee-saved），分支到该
  epilogue 后 ConfigurationSettings init 正常返回，panic 分支不再执行。
- 脚本 `scripts/patch-amfi-skip-init.py` 已改成该目标（校验 0x9400634B、
  幂等、打印实际文件偏移），并通过 `[kernel.prelink] patches` 由
  `scripts/unixnu/kernel.py` 在 prelink 候选上执行。注意本轮
  `unixnu build prelink` 几次都产出与旧补丁相同的 sha（e5f2c253），即使
  tree 里的脚本已更新——该集成路径还需要排查（疑似 prelink 步复用了旧
  输出）；本镜像的 0x4935914 改动是直接对最终 kernel.macho 应用同一脚本
  的单字改动后构建的，镜像内已核对。
- boot-refpre15：内核 md5 `2e0d83c4d4fb4b1431560f260c18d7b2`、sha256
  `c19c55204b0a3c04073577a5666b20814c966606291ce40be54c6daff0d9fd66`；镜像
  139,321,344 B，md5 `c0a6fe0399c9f34a0cecd110c77b1d93`、sha256
  `717657737715e6340285bb08c813bc892fa07fb01b845efbcae367238a4e774b`。
  镜像内 payload kernel：kmod 0x19e7784 = 0xd61f0040（未改），branch
  0x19da914 = 0x17ffffd6（已改）；ADT/组件数/AMFI 字符串均不变（30 个组件，
  AMFI: No PMGR? 仍 1 条，只改分支）。其余保持 refpre13。

## 附录 T：对 coordinator `ret` 方案的验证与 refpre15 的定案（2026-12-10）

coordinator 用 capstone 提出把 0x4935914 的 `bl 0x494E640` 换成 `ret`，依据是
“0x493590C 起只有两条 mov 加这条 bl、没有自己的栈帧、由上层 bl 进入”。逐条验证
后不成立：

- (a) **不是无帧 thunk**：0x493590C 是函数 **0x4935730** 的冷尾块。该函数入口
  是 `sub sp,sp,#0x50; stp x22/x21/x20/x19/x29/x30; add x29,sp,#0x50`（x21 在
  0x4935774 写入），结束于 0x4935914，下一个函数从 0x4935918 开始；capstone
  扫描显示 `bl 0x4935730` 来自 0x49356F8（以及 0x4935A28/0x4935A60）。冷尾块
  执行时该函数的帧还在（SP 比调用者低 0x50），x30 是函数内上一次 BL 的返回
  地址，而不是调用者的 0x49356FC（后者保存在 [sp,#64]）。所以 `ret` 会返回到
  错误地址且 SP 少恢复 0x50，必然栈破坏。
- (b) 调用者不使用该函数的 w0：0x49356FC 紧接着 `bl 0x494F2A8`，随后用的是那
  次调用的 w0；函数返回值被忽略。因此“返回失败/跳过”只要正常走 epilogue 即可。
- 原字也不是 0x9400034B：0x9400634B 的 imm26=0x634B 才指向 0x494E640；
  0x9400034B 会指向 0x4936640。
- 结论：**保留 `b 0x493586C`（同函数 epilogue）**，即 refpre15 已有的做法。
  `0x4935914: 0x9400634B -> 0x17FFFFD6`，脚本已带该验证注释；镜像内 before/after
  已核对（payload kernel 偏移 0x19DA914：原 0x9400634b，现 0x17ffffd6；
  0x19E7784 的 kmod start 是 0xd61f0040，未被改）。
- boot-refpre15.img（不变）：md5 `c0a6fe0399c9f34a0cecd110c77b1d93`，
  sha256 `717657737715e6340285bb08c813bc892fa07fb01b845efbcae367238a4e774b`；
  内核 md5 `2e0d83c4d4fb4b1431560f260c18d7b2`、sha256
  `c19c55204b0a3c04073577a5666b20814c966606291ce40be54c6daff0d9fd66`。
  components 30、`AMFI: No PMGR?` 仍 1 条（只改分支）。

## 附录 U：prelink 复用问题的真因与 boot-refpre16（2026-12-10）

### 真因

`kernel.py:prelink()` 本身没有“输出已存在就跳过”的分支，每次都跑 prelink；真正的
复用来自 **patch 脚本的解析路径**：`[kernel.prelink] patches` 里的
`scripts/patch-amfi-skip-init.py` 之前用 `ctx.tree / patch` 解析，而 `ctx.tree`
是组装好的构建树快照，它的 `scripts/patch-amfi-skip-init.py` 还是旧的 kmod-start
版本（2394 B）；我们改的是 device 仓里的副本，tree 不会自动同步。于是日志里
脚本确实在跑，但跑的是旧脚本，输出一直是旧的 e5f2c253。

### 修复

- 新增 `prelink_patch_path(ctx, name)`：优先 `ctx.device`（活的 device 仓），
  其次 `ctx.tree`，最后 `ctx.root`。
- `prelink_key = sha256(json({native_sha256, kernelcache_sha256, tool,
  tool_sha256, slide, roots, exclude, early_security_init, patches:[{name,path,
  sha256}], extra_args}))`；写进 kernel.json 的 `prelink_key` 与
  `prelink_inputs`。输出与记录都在且 key 相同才打印
  `kernel: prelink up to date (<key12>)` 并跳过；否则重跑。
- 这样任何 patch 脚本内容（sha256）或 patches 列表变化都会强制重跑。

### 验证（连续两次 + 改脚本 sha）

- 删除 `out/.../kernel/kernel.macho|json` 后第一次 prelink：脚本从
  `/opt/in2020/UniXNU-instantnoodlep/scripts/patch-amfi-skip-init.py` 运行，
  branch 0x4935914 = 0x17FFFFD6，kernel md5 `2e0d83c4d4fb4b1431560f260c18d7b2`
  / sha256 `c19c5520…`，key `36e3fe5e0525…`。
- 第二次：输出 `kernel: prelink up to date (36e3fe5e0525)`（命中缓存并记录 key）。
- 把脚本临时改成 `BRANCH = EXPECTED`（sha 变化）：自动重跑，branch 变回
  `0x9400634B`，kernel md5 `4ba2efe0…`；恢复脚本再跑：又重跑，branch 回到
  `0x17FFFFD6`，md5 回到 `2e0d83c4…`。说明 sha 驱动的失效与重跑都成立。

### 纯 pipeline 的 boot-refpre16

删除输出后只跑 `unixnu build prelink`（device 脚本自动生效）→ `unixnu payload`
（build-tag=refpre16）→ `unixnu bootimg`，无任何手工单字改动。镜像证据：

- kernel.macho：md5 `2e0d83c4d4fb4b1431560f260c18d7b2`、sha256
  `c19c55204b0a3c04073577a5666b20814c966606291ce40be54c6daff0d9fd66`。
- payload kernel.macho：payload_kernel_sha256
  `3fb2e86fca9c950bd304ca12d2154668b7c0c42684272ab452ad68fb2638c4d3`，
  md5 `d975a9c38e52f672c492c16afd190900`；其文件偏移 0x19DA914（VA
  0x4935914）为 `0x17FFFFD6`（原字 `0x9400634B`）。
- **boot-refpre16.img**：139,321,344 B，md5 `0da125654ce9614fbada06e88177b06b`，
  sha256 `e9f78c45547c7b4ca74161881815a472b71f7ed849fe629b8dc3b82bc346f4b8`。
  components 30，`AMFI: No PMGR?` 仍 1 条（只改分支）；ADT 保持 refpre13。
