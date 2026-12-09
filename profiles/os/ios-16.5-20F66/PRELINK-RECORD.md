# xnu-8796 / iOS 16.5 prelink record

Every input below was read from the pinned restore image; no value is a placeholder.
The kernel it prelinks is the source-built native kernel from `PATCH-TRIAGE.md`.

## Inputs and sources

| Input | Value | Source |
| --- | --- | --- |
| Native kernel | `build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837/mach.development.bcm2837.unstripped` | `./unixnu build kernel` on xnu-8796.121.2 |
| Kernelcache | `/opt/UniXNU/out/ipsw/20F66/kernelcache.decompressed` | IPSW `KernelCache` IM4P, LZFSE, arm64 slice; sha256 `e6fa75598f47b5a9460a60913e2ac8e4cd6cd60eb475bb31da65b68ffbcfdad5` (matches the profile pin) |
| `__PRELINK_INFO.__info` | va `0xfffffff007bb8000`, file offset `0x2d60000`, size `0x328000` | kernelcache segment table |
| Slide | `-0xdcc000` | native `__PRELINK_TEXT` va `0xfffffff004004000` (`ARM64_PLKSEG_ADDR`) minus original `__PRELINK_TEXT` va `0xfffffff004dd0000` |
| Roots | 29 explicit roots (30 executable components after the AMFI dependency closure) | iOS 16.5 boot-critical list from the official 16.5 port (`docs/devices/nx769j-xwsjjctz.md`), verified entry by entry against this kernelcache's `_PrelinkInfoDictionary`; see Roots selection |
| Early security initializer | unset (see below) | contract in `kits/XnuPrelink/patches/xnu-10063.141.1-security-init.patch` |
| Prelink patches | `xnu-10063.141.1-security-init.patch`, `xnu-10063.141.1-sparse-index.patch` | `kits/XnuPrelink/patches/`; both apply unchanged to xnu-8796 and are now in the 8796 series |

The `slide` is not copied from the iPadOS profile. That profile's `-0x1000000` moves the
coalesced range somewhere the native kernel did not reserve; the emitter rewrites the
coalesced segment VAs to `original + slide`, so the value is measured from the two images.

## Roots selection

The iOS 16.5 (20F66) boot-critical set is the semantic starting point, not the iPadOS
17.7.11 list: the official 16.5 port (UniXNU-NX769J `os-profiles/ios-16.5-20F66/profile.toml`,
summarised in `docs/devices/nx769j-xwsjjctz.md`) keeps the same set without
`com.apple.iokit.IOHIDEventDriver`. That bundle is a codeless personality container in
this kernelcache (no `CFBundleExecutable`, no `_PrelinkExecutableLoadAddr`), so dropping
it removes no executable; every remaining entry is present in `_PrelinkInfoDictionary`.

For bring-up `com.apple.driver.AppleMobileFileIntegrity` is also left out of the explicit
roots (the reference 10-27 board removes it because AMFI panics with "AMFI: No PMGR?"
until a PMGR provider exists), leaving 29 roots.

**Decision (2026-12-10): accept the emitted closure as it is.** 显式 roots 已去 AMFI，
但闭包被 IOHIDFamily/sandbox 的 OSBundleLibraries 拉回（30 components、0 codeless 是
真实闭包结果）；真正移出需改 XnuPrelink 闭包排除（MH_EXECUTE 不支持前导 `!`，只有
`fileset_emit.py`）；出现 AMFI/PMGR panic 再动。In code terms: `plan()` pulls AMFI back
through `IOHIDFamily`/`sandbox`/`IOMobileGraphicsFamily` `OSBundleLibraries`, and the
MH_EXECUTE prelink path has no leading-`!` exclusion (`fileset_emit.py` only), so
`kits/XnuPrelink` is deliberately left unchanged. The boot argument
`amfi_get_out_of_my_way=1` is the documented diagnostic switch; restore the explicit root
once the board has a PMGR provider.

The prelink planner is the ABI audit: `plan()` reads `_PrelinkInfoDictionary`, follows
each root's `OSBundleLibraries` closure, treats `OSKernelResource` entries (the
`com.apple.kpi.*` records) as kernel interfaces, rejects an undeclared pointer
dependency, and rejects a missing root. On this kernelcache that closure validates as:

- 30 executable components,
- 7 kernel interfaces (`com.apple.kpi.{bsd,dsep,iokit,libkern,mach,private,unsupported}`),
- 0 codeless components,
- 65,319 pointer bindings, 235,530 PC-relative encodings preserved,
- 0 missing roots out of the 29 the profile lists.

The resulting list is in `[kernel.prelink] roots`.

## Early security initializer (unset, by contract)

`OSKext::start` calls the address only when the selected security extension carries a
`_NativePrelinkEarlySecurityInit` OSNumber, `AppleSecurityExtension = true`, and the result
of `value + vm_kernel_slide` is 4-aligned inside a read-execute, non-writable segment of
that module. `com.apple.driver.AppleMobileFileIntegrity` is the reference choice; its
`__TEXT_EXEC` is `0xfffffff0056fe000..0xfffffff00571b764` in this kernelcache.

Two facts stop a sourced value here:

- the kext's symbol table is empty (0 symbols), so there is no name to look up, and
- the kext's `kmod_info_p.start` (`0xfffffff00570e774`) has type
  `kern_return_t (*)(kmod_info *, void *)`, while the hook calls `void (*)(void)`.

Identifying the `void(void)` pre-lockdown initializer is a reversing task on a stripped
kext. Until it is measured the profile leaves `early_security_init` unset; the emitter
skips the path and `OSKext` still starts AMFI through its ordinary start routine. This is a
recorded missing input, not an invented address.

## Libm coefficient tables

`com.apple.kec.Libm` keeps float/double coefficient tables in `__TEXT_EXEC` between function
epilogues. The instruction inventory decodes those words as code and rejected the first
PC-relative word that leaves the component extents (`0xfffffff005b8e1cc`). The emitter's
known-inline-data table does not match this A11 table, so `scripts/emit-prelink-8796.py`
derives each offending range from the pinned kernelcache: it takes the nearest `ret
(0xd65f03c0)` before the encoding as the start and the next `stp x29,x30,[sp,#-N]!
(0xa9807bfd | imm7)` prologue as the end, then adds the exact content (16-byte prefix,
byte count, SHA-256) to the emitter's known inline data and retries.

For this kernelcache the derived range is `0xfffffff005b8e054..0xfffffff005b8e520` (1228
bytes) after `ret` at `0xfffffff005b8e050` and before `stp` at `0xfffffff005b8e520`. The
report lists 10 known inline-data ranges in total; the wrapper refuses to continue if an
encoding is not inside a derived ret/prologue range.

## Command and output

```sh
./unixnu build prelink
```

- Output: `out/instantnoodlep/ios-16.5-20F66/instantnoodlep/kernel/kernel.macho`
- 55,603,200 bytes, Mach-O 64-bit arm64 `MH_EXECUTE`, sha256
  `5041a6d1e421f7c3aa45f86ad07efafa6d3e558f28fa1e3e3409f09ae8f5beba`
- `kernel.json`: 30 components, 0 codeless components, 7 kernel interfaces,
  `early_security_initializers = {}`,
  `slide = -0xdcc000`, `sparse_index` present, `prelink_skipped` absent (the prelink ran;
  only `--skip-prelink` staging sets it true), `source_inputs_modified = false`.
- Logs: `out/instantnoodlep/ios-16.5-20F66/instantnoodlep/logs/prelink.log` and
  `prelink.failed.json` is absent.

## Residual gaps

- `emit_prelink.py` records `runtime_qualified`, `loadable`, `abi_qualified` and
  `instruction_relocation_complete` as false in every candidate. The artifact is an
  experimental prelink candidate; hardware boot qualification is the coordinator's step.
- `early_security_init` is the one measured input still missing (above).
- The prelink was produced against the native kernel built from the 56-entry 8796 series;
  rebuilding the native kernel invalidates this candidate.
