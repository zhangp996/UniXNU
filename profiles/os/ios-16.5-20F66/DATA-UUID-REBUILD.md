# Data UUID -> kernel rebuild procedure (ios-16.5-20F66)

State at the time this note was written, from the build outputs (not assumed):

- `out/instantnoodlep/ios-16.5-20F66/instantnoodlep/.config` line 34:
  `CONFIG_XNU_OWNER_DATA_VOLUME_UUID="38467574-80C4-4802-98FD-10D558462672"` (the 100 GiB seed).
- `runtime/inputs.json`: `data_volume_uuid` is the same UUID, seed
  `/opt/in2020/payload/data.dbr` sha256 `73d62ceb61fbb81e95caa30c755ddf937706de00679b4b4fe5be497a57088ede`.
- `payload/data.dbr.json`: `data_gib: 100`, `volume_uuid: 38467574-80C4-4802-98FD-10D558462672`.
- `build/xnu/owner-data-volume.h` is `/* Scratch Data IOKit selection disabled. */` and
  `.owner-data-mount-mode` is `0:0::95b5ac16-...`; the build script only defines
  `XNU_OWNER_DATA_VOLUME_UUID` when `OWNER_DATA_MOUNT=1` and `NATIVE_RAM_BLOCK=1`.
- Therefore the current `kernel.macho` does **not** contain the UUID (0 hits for `38467574`,
  `NativeRamBlock`, `offline scratch` in `strings`), and `kernel.json`/logs do not either.
  Current artifact: md5 `c0dedf9a457c118b94666a5e38a4a46d`, sha256
  `aa04059ef3f5c7aa74c660d8ea4dea5ab8d1de1eb89ba6f0c26fc462adb8ca01`, 55,611,392 bytes,
  prelink `prelink_skipped=false`, 30 components, slide `-0xdcc000`, early security init unset.

## A. New seed file supplied (official runtime path)

The runtime stage reads the seed's APFS volume UUID and rewrites the one
`CONFIG_XNU_OWNER_DATA_VOLUME_UUID` line before compiling:

```sh
# Do NOT run ./unixnu defconfig first: it rewrites .config from the fragments and the
# device defconfig, and neither carries the UUID line, so the bind would fail with
# "runtime Data requires exactly one CONFIG_XNU_OWNER_DATA_VOLUME_UUID".
rm -f out/instantnoodlep/ios-16.5-20F66/instantnoodlep/tree/build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837/bsd/DEVELOPMENT/kern_exec.o
./unixnu build kernel --data-ramdisk /opt/in2020/payload/data.dbr
md5sum out/instantnoodlep/ios-16.5-20F66/instantnoodlep/kernel/kernel.macho
```

`bind_seed` runs before `kernel.build`, so the new UUID is in `.config` for the compile;
`build kernel` also runs the prelink step. The `kern_exec.o` removal is a safety step: the
build script's `.owner-data-mount-mode` stamp does not include the Data UUID, so a UUID-only
change while the mount is already on would otherwise leave a stale object.

## B. Only the UUID string supplied

```sh
sed -i 's|^CONFIG_XNU_OWNER_DATA_VOLUME_UUID=.*|CONFIG_XNU_OWNER_DATA_VOLUME_UUID="<NEW-UUID>"|' \
  out/instantnoodlep/ios-16.5-20F66/instantnoodlep/.config
rm -f out/instantnoodlep/ios-16.5-20F66/instantnoodlep/tree/build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837/bsd/DEVELOPMENT/kern_exec.o
./unixnu build kernel
md5sum out/instantnoodlep/ios-16.5-20F66/instantnoodlep/kernel/kernel.macho
```

## C. The UUID only reaches the kernel when the Data mount is enabled

With the mount off (`OWNER_DATA_MOUNT=0` and/or `NATIVE_RAM_BLOCK=0`), swapping the UUID
changes `.config`, `runtime/inputs.json` and the generated header, but the header stays
"Scratch Data IOKit selection disabled" and the kernel binary is unchanged by the UUID.
To compile it in, the device defconfig must also carry the build script's prerequisites:

```toml
CONFIG_XNU_OWNER_BOOT_MANIFEST=y
CONFIG_XNU_OWNER_DATA_MOUNT=y
CONFIG_XNU_NATIVE_RAM_BLOCK=y
CONFIG_XNU_OWNER_DATA_VOLUME_UUID="<NEW-UUID>"
```

`OWNER_DATA_MOUNT=1` requires `OWNER_BOOT_MANIFEST=1` in the script, and the RamBlock
component/driver and the payload's packed Data seed wiring must exist for the mount to work
at boot. That is a bring-up decision, not a UUID swap.

## D. Profile state

`[payload.runtime]` now has `data_gib = 8`, `skip_setup = false`, `enabled` absent (the
runtime code defaults it to true), `gpu_addon = false`, `data_seed_tool` set. The old
local seed is still the 100 GiB one; it is replaced when CI's 8 GiB seed arrives.

## E. Decision for the first kernel milestone

The coordinator decided (2026-12-09): keep the Data mount off for this round —
`CONFIG_XNU_OWNER_BOOT_MANIFEST`, `CONFIG_XNU_OWNER_DATA_MOUNT` and
`CONFIG_XNU_NATIVE_RAM_BLOCK` stay 0 — because the DarwinBoot handoff is not yet
working and the first milestone is the kernel entry, without introducing the
RamBlock / packed-seed wiring as a second variable. The Data mount is a later
milestone.

The device defconfig now carries a clearly-marked placeholder for
`CONFIG_XNU_OWNER_DATA_VOLUME_UUID` (`00000000-...`) stating that `bind_seed`
replaces it before the build; the real value stays in `.config`/`runtime/inputs.json`
after the runtime stage.

## F. Result (8 GiB seed bound, Data mount still off)

- Seed `/opt/in2020/payload/data.dbr`: 1,032,320 bytes, sha256
  `58456fb4fa80aacc64234a26f26d7608f8e6e3efa6961d181ef0ac3c1ddb1663`,
  APFS volume UUID `EBCC2299-B76F-4E2A-ADE4-0A4D30D5180F`, `data_gib = 8`.
- Rebuild: deleted `bsd/DEVELOPMENT/kern_exec.o`, ran
  `./unixnu build kernel --data-ramdisk /opt/in2020/payload/data.dbr` (no `defconfig`);
  `bind_seed` found `.config` already equal to the seed UUID.
- Result: `kernel.macho` 55,611,392 bytes, md5 `389fd465a6ccd44a3e26f9c0af117762`,
  sha256 `fe666c28727f03b550355dfd37f40ce416e2c1a24c6aee67bdbd08e902b55bb8`,
  `prelink_skipped = false`, slide `-0xdcc000`, 30 components.
- The UUID is recorded in `.config` line 34 and `runtime/inputs.json`
  (`data_volume_uuid`). It is deliberately absent from the prelink report `kernel.json`
  and from the binary: `owner-data-volume.h` stays "Scratch Data IOKit selection disabled"
  because the Data mount is off for this milestone.
