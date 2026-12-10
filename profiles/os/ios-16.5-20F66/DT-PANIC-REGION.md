# DT panic region (XNU_DT_PANIC_REGION)

## Why

Without a DT panic region, `check_for_panic_log()` in `pexpert/arm/pe_init.c` takes the
`PLATFORM_PANIC_LOG_PADDR` branch. For `MACHINE_CONFIGS=BCM2837` that is
`pexpert/pexpert/arm64/BCM2837.h:68` (`PLATFORM_PANIC_LOG_PADDR 0x3c0fc000`, size 16384).
On SM8250 `0x3c0fc000` is not RAM, so `PE_create_console` maps it write-combined and bzeroes
16 KiB — the halt/reset seen after the MMU is on.

## Config name in xnu-8796

- Defconfig key: `CONFIG_XNU_DT_PANIC_REGION=y`. The driver maps `CONFIG_XNU_<NAME>` to
  `XNU_<NAME>`.
- XNU macro: `XNU_DT_PANIC_REGION`, used at `pexpert/arm/pe_init.c:96`.
- Build script: `scripts/build-xnu-4k-baseline.sh:551-560` reads `XNU_DT_PANIC_REGION`, adds
  `pe_init.o_CFLAGS_ADD=-DXNU_DT_PANIC_REGION=...`, and deletes `pe_init.o` when the value
  changes (`.dt-panic-region-mode`).
- Patch: `patches/xnu/native-dt-panic-region.patch` (in the 8796 series).

## ADT side

- `profiles/os/ios-16.5-20F66/profile.toml`: `[adt.chosen.u32]`
  `"embedded-panic-log-size" = 0x800` (2048 bytes).
- The kernel's DT branch reads the `/pram` node's `reg` (two cells) and
  `/chosen/embedded-panic-log-size`; the `/pram` node `reg 0x9F400000/0x800000` is added by
  the device DT worker, not by this profile.
- The kernel build does not consume the ADT; the property lands when the payload/ADT is next
  assembled.

## Evidence

- Before: `pe_init.o` had `movk w0, #0x3c0f, lsl #16` and no `embedded-panic-log-size` string.
- After: `.config` line 41 `CONFIG_XNU_DT_PANIC_REGION=y`; `pe_init.o.json`
  `XNU_DT_PANIC_REGION=1`; `.dt-panic-region-mode = 1`; `pe_init.o` has 0 `#0x3c0f`
  instructions and 1 `embedded-panic-log-size` string; the native kernel has 0 `#0x3c0f`
  and 1 `embedded-panic-log-size` string.
- Artifact: `kernel.macho` 55,603,200 bytes, md5 `9979c698893dd973409f7a7f468788de`,
  sha256 `2630bd6bdda21ee33a6074d48cb862b2e7f491e6fc7572ca8c39763314f84966`,
  `prelink_skipped = false`, slide `-0xdcc000`, 30 components.
- Data mount stays off for this milestone; the seed UUID `EBCC2299-B76F-4E2A-ADE4-0A4D30D5180F`
  is in `.config` and `runtime/inputs.json`.
