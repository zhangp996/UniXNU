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
