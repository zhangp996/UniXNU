# Local patches to this UniXNU checkout

## bootimg.py: header v2 device-tree field (`[bootimg.image] dtb_in_header`)

The OnePlus 8 Pro (IN2020) bootloader only boots a header v2 image whose device
tree is in the **dtb field**. With the default appended `Image-dtb` form (device
tree appended to the kernel, dtb field empty, header v1) `fastboot boot`
returned to fastboot within 30 s and the firmware never ran.

With `dtb_in_header = true`:

- the kernel field is exactly `BootShim + firmware volume`;
- the device tree is passed with `--dtb` and written at `dtb_offset` (this
  board: `0x1f00000`) in a header v2 image;
- `verify()` checks the header version, a non-zero dtb size, the FDT magic and
  that the kernel field carries no appended tree.

The default (append) behaviour is unchanged.

Also, `compile_shim` accepted only `image_size == len(shim) + FD_SIZE`, while
this board's `BootShim.S` writes `FD_SIZE` and the hardware-validated images
use that form. The check now accepts both.

Device-tested: the image produced by the patched tool (md5
`9638f1ba0c93412e61322910ce7cca24`) is byte-identical to the hardware-validated
`boot-keysref.img`.

## ios-16.5-20F66 OS profile (first cut)

See `profiles/os/ios-16.5-20F66/profile.toml` and the mirrored copy in the
device repository `os-profiles/ios-16.5-20F66/`. Kernel facts from
`kernelcache.release.iphone10b`: Darwin 22.5.0, `root:xnu-8796.122.4~1/
RELEASE_ARM64_T8015`, iOS 16.5 build 20F66. `apple-oss-distributions/xnu` has
no 8796.122.4 tag, so the source pins the nearest published tag
`xnu-8796.121.2` at `c54f35ca`. The shared `profiles/arch/arm64` patch series
does **not** apply to 8796 (it needs the post-8796 `osfmk/arm64/tunables`
feature), so the kernel build stops at the first patch until that series is
rebased or a matching one is provided.


## UniXNURamDiskDxe FAT scan fallback (IN2020)

The IN2020 ABL does not write `/chosen/linux,initrd-start`/`linux,initrd-end`
into the FDT it hands over: the packed DT still carries the running Android
kernel's 8-byte values, and deleting them does not make the ABL add new ones.
`PublishInitrd()` therefore keeps `/chosen` as the first choice, then scans the
RAM regions the UEFI memory map declares (never an unmapped gap) in 2 MiB steps
for a FAT16/32 boot sector (0x55AA at 0x1FE, valid BPB) and publishes that
volume. Order: /chosen -> memory-map FAT scan.


## Payload in the kernel field + shim info page (IN2020)

`bootimg.py` `[bootimg.image] payload_in_kernel` appends the payload FAT after
BootShim + UEFI FD, and `BootShim.S` copies it to `payload_base` (default
0xA4000000) and writes a 32-byte info page at `shim_info_base` (0x9FFE0000):
magic 0x53484D31, image base, payload target, payload length. `UniXNURamDiskDxe`
checks that page before `/chosen` and the memory scan. Needed because the ABL's
`kernel:uefi` path does not hand over the ramdisk field on this device.
