/* SPDX-License-Identifier: MIT
 * Kona (SM8250) GCC + QSMMUv500 + DWC3 profile for QcomXnuUsbDebug,
 * instantiated for the OnePlus 8 Pro (IN2020 / instantnoodlep).
 *
 * Register layout assumed = the SM8550 profile layout: Qualcomm QSCRATCH
 * wrapper, clk_branch2 CBCRs, one USB3 GDSC, non-secure QSMMUv500 (SMMUv2
 * programming model), inherited DEVICE-mode PHY and power.  Only the resource
 * values below differ, plus the two checks the kona GDSC needs.
 *
 * Every value names its source.  The board evidence is the device tree the
 * running Android on this IN2020 hands out, extracted to data/dt (a directory
 * per node, big-endian u32 properties).  The global SoC facts that the DT does
 * not carry (GCC CBCR offsets, GDSC bit layout) come from the upstream kona
 * clock driver gcc-sm8250.c; they are marked as not board-read where that is
 * the case.  The alioth (Redmi K40, also kona) profile this file started from
 * is kept as a cross-check in the comments.
 */
#ifndef QUD_SM8250_H
#define QUD_SM8250_H
#define QUD_SOC_NAME "sm8250-instantnoodlep"

/* Development IDs inherited from m1n1 and from the SM8550 profile; not a
 * product allocation.  Kept identical so one host collector finds the SM8550
 * and SM8250 boards with the same serial name. */
#define QUD_USB_VID 0x1209u
#define QUD_USB_PID 0x316du
#define QUD_USB_SERIAL "QcomXnuUsbDebug"
#define QUD_USB_PRODUCT "Qualcomm XNU Debug"

/* GCC: data/dt/soc/qcom,gcc@100000  reg = <0x100000 0x1f0000>,
 *      compatible "qcom,gcc-kona".  The 0x1f0000 size (not the SM8550
 *      profile 0x40000) covers the USB3-PRIM 0xf0xx branch window and the
 *      QUSB2PHY_PRIM reset in one mapping. */
#define QUD_GCC_BASE 0x00100000ULL
#define QUD_GCC_BYTES 0x1f0000u

/* DWC3: data/dt/soc/ssusb@a600000  reg = <0xa600000 0x100000> (wrapper,
 *       "qcom,dwc-usb3-msm"); child dwc3@a600000 reg = <0xa600000 0xd93c>,
 *       compatible "snps,dwc3", dr_mode "drd", maximum-speed "super-speed".
 *       The QSCRATCH wrapper window is inside the same 1 MiB mapping, as on
 *       SM8550, so the shared core address-whitelists one range.  The running
 *       kernel confirms the core: /sys/class/udc reports "a600000.dwc3".
 *       (upstream sm8250.dtsi states 0xcd00 for the core; the vendor DT of
 *       this board states 0xd93c.  Both fit the 1 MiB window.) */
#define QUD_DWC3_BASE 0x0a600000ULL
#define QUD_DWC3_BYTES 0x100000u

/* Apps SMMU: data/dt/soc/apps-smmu@15000000  reg = <0x15000000 0x100000
 *      0x15182000 0x20>, compatible "qcom,qsmmu-v500" (SMMUv2 programming
 *      model), qcom,use-3-lvl-tables.  Same window as SM8550. */
#define QUD_SMMU_BASE 0x15000000ULL
#define QUD_SMMU_BYTES 0x100000ULL

/* USB stream ID: data/dt/soc/ssusb@a600000 iommus = <0x47 0x0 0x0>, i.e.
 * apps_smmu (phandle 0x47) with SID 0 and no mask, and
 * qcom,iommu-dma-addr-pool = <0x90000000 0x60000000>.  SID 0x0 here, not the
 * SM8550 profile 0x40; the module stream scans are ID-driven, so only this
 * value changes.  (The second controller ssusb@a800000 is status "disabled"
 * and carries SID 0x20.) */
#define QUD_STREAM_ID 0x0u

/* Device-visible IOVA for the module own DMA arena.  The 2 MiB-aligned
 * 32-bit value the module three-page builder needs, and the first page of this
 * board own iommu DMA pool (qcom,iommu-dma-addr-pool above).  Our arena is
 * ours alone; the installer scans the stream table and refuses a live
 * collision before it writes. */
#define QUD_DMA_IOVA 0x90000000ULL

/* The five CBCRs inspected before the DWC3 is touched.
 * Source: Linux drivers/clk/qcom/gcc-sm8250.c (kona), clk_branch halt_reg.
 * These offsets are NOT in the board device tree: the DT names clock ids
 * (core_clk 182, utmi_clk 184, sleep_clk 187, plus the SS PHY aux clocks) and
 * the vendor numbering differs from upstream, so the offsets below are the
 * upstream kona driver values and are not board-read.
 *   master    (GCC_USB30_PRIM_MASTER_CLK,      id 173) 0xf010  BRANCH_HALT_VOTED
 *   sleep     (GCC_USB30_PRIM_SLEEP_CLK,       id 178) 0xf018  BRANCH_HALT
 *   utmi      (GCC_USB30_PRIM_MOCK_UTMI_CLK,   id 175) 0xf01c  BRANCH_HALT
 *   phy-aux   (GCC_USB3_PRIM_PHY_AUX_CLK,      id 185) 0xf054  BRANCH_HALT
 *   phy-com   (GCC_USB3_PRIM_PHY_COM_AUX_CLK,  id 187) 0xf058  BRANCH_HALT
 * Enable bit is BIT(0) and CLK_OFF is BIT(31) for each (clk-branch.c).
 * gcc_usb3_prim_phy_pipe_clk (0xf05c) is BRANCH_HALT_DELAY and clocked by the
 * PHY, so it is deliberately not in the inspected set. */
#define QUD_GCC_CBCR_OFFSETS {0xf010u, 0xf018u, 0xf01cu, 0xf054u, 0xf058u}

/* Only the first three (master, sleep, utmi) are required.  This board stock
 * DT enables usb_1_ssphy (data/dt/soc/ssphy@88e8000 without a status property,
 * qcom,qmp-phy-init-seq present) and the controller runs at "super-speed", so
 * the two PHY aux branches should read on as well; requiring them would still
 * refuse a controller whose firmware only started the high-speed path, which
 * is the mode this module uses (full/high-speed descriptors). */
#define QUD_GCC_CBCR_REQUIRED 3u

/* Block reset for the primary USB3 wrapper.  data/dt/soc/ssusb@a600000
 * resets = <0x16 0x22> (GCC phandle 0x16, reset index 34) and
 * reset-names = "core_reset".  gcc_sm8250_resets[] maps reset 34
 * (GCC_USB30_PRIM_BCR) to 0xf000.  The reset index agrees with the DT, the
 * register offset is the upstream driver value. */
#define QUD_GCC_BCR_OFFSET 0xf000u

/* usb30_prim_gdsc (gcc-sm8250.c): .gdscr = 0xf004, PWRSTS_RET_ON, no flags.
 * Legacy GDSCR bit semantics (gdsc.c): PWR_ON BIT(31), HW_CONTROL BIT(1),
 * SW_COLLAPSE BIT(0).  data/dt/soc/ssusb@a600000 has
 * USB3_GDSC-supply = <0x180>, i.e. the controller is a GDSC consumer. */
#define QUD_GCC_GDSCR_OFFSET 0xf004u

/* CFG_GDSCR = GDSCR + 0x4 (gdsc.c).  DIFFERENCE FROM SM8550, recorded because
 * it changes a check: usb30_prim_gdsc has no .flags and gcc-sm8250.c never
 * sets POLL_CFG_GDSCR, so Linux tests PWR_ON bit 31 of the GDSCR itself and
 * CFG_GDSCR.POWER_UP_COMPLETE (bit 16) is not the documented indicator on
 * kona.  QcomUsbInspectInherited uses QUD_GDSC_POWER_BIT_LEGACY below to pick
 * the legacy bit; the measured hardware value of either bit is unknown without
 * a boot, and a refusal is visible on the panic screen (qcom_result). */
#define QUD_GCC_CFG_GDSCR_OFFSET 0xf008u
#define QUD_GDSC_POWER_BIT_LEGACY 31u

/* QSCRATCH inside the wrapper window.  Wrapper base 0x0a6f8800
 * (upstream sm8250.dtsi: usb@a6f8800, reg <0x0a6f8800 0x400>) +
 * QSCRATCH_HS_PHY_CTRL 0x10 (dwc3-qcom.c) = 0x0a6f8810, i.e. offset 0xf8810
 * from the mapped 0x0a600000 window.  The board vendor DT folds the wrapper
 * into ssusb@a600000 and does not state the QSCRATCH base, so this offset is
 * the upstream one.  Bit meanings (dwc3-qcom.c): UTMI_OTG_VBUS_VALID BIT(20),
 * SW_SESSVLD_SEL BIT(28); dwc3_qcom_vbus_override_enable() sets both.
 * SS_PHY_CTRL 0x30 / LANE0_PWR_PRESENT BIT(24) is not owned by this module:
 * it runs USB 2.0 only. */
#define QUD_QSCRATCH_HS_PHY_CTRL_OFFSET 0xf8810u
#define QUD_QSCRATCH_VBUS_MASK ((1u << 20) | (1u << 28))

/* PSCI SYSTEM_RESET through SMC: this board already resets that way.  The
 * device ADT is built with psci_method = "smc" (board.toml [payload.adt]) and
 * the bring-up probe images use the same conduit.  The reboot command still
 * installs the final restart callback only when PE_halt_restart is NULL, so it
 * can never displace another owner. */
#define QUD_PSCI_SMC_RESET 1

/* Not software-visible from any source in this workspace, left at the module
 * defaults from include/QcomUsbScreenshot.h: this board has no display driver
 * that registers a framebuffer provider yet, so screenshot answers
 * "unavailable". */
#endif
