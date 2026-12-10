"""Userdata payload: the raw image for the device's `userdata` partition.

It holds the unchanged OS and SystemOS disk images of the IPSW, byte for byte, behind a small manifest
(the SHNGROOT layout the native UFS root driver reads):

    0x000000  manifest block (4096 bytes), zero padding to 1 MiB
    0x100000  window "OS"        the whole attached OS disk image, 1 MiB aligned
    ....      window "SystemOS"  the whole attached SystemOS disk image, 1 MiB aligned

    ....      data objects (--object NAME=FILE[:OFFSET]), each 1 MiB aligned

Manifest (little endian): "SHNGROOT", u32 version, u32 count, u64 image_bytes, then `count` 128-byte entries
{char name[32], u64 offset, u64 size, u32 block_size, u32 flags, u8 sha256[32], 40 reserved},
and at byte 4064 the SHA-256 of bytes 0..4063. A window has block_size 512 and flags 1 (read-only block device).
Version 2 adds data objects with block_size 4096 and flags 3: the kernel reads them itself and never publishes
them as block devices (the hash tables of header-only root policies, firmware). Version 1 holds windows only.

The OS profile lists the windows ([userdata] windows; optional ones are skipped when the IPSW lacks them) and the
device sets the partition geometry. The images come from the IPSW (a local file or a remote URL, see ipsw.py),
are decrypted when the IPSW ships them as AEA, and are checked against the pins of board.toml. The raw disk of each disk image is read without mounting: attached read-only with hdiutil on macOS,
decoded by udif.py on other hosts. Nothing is flashed: the report prints the fastboot command, to be run by the user.

The OS window's APFS partition UniqueGUID is pinned to that image's root volume UUID (docs/guide/userdata step 3).
The partition scheme publishes that GPT UniqueGUID as kIOMediaUUIDKey while it creates the volume media, before the
media is registered, so /chosen/root-matching selects the root without a property set after registration. Only the
two GPT copies and their CRCs change; the APFS container inside the partition is untouched.
"""
import contextlib
import hashlib
import json
import platform
import plistlib
import re
import struct
import zlib
import subprocess
from pathlib import Path

from . import udif
from .ipsw import Ipsw
from .util import Error, log, run, sha256_file, tool

MIB = 1 << 20
CHUNK = 8 * MIB


def paths(ctx):
    out = ctx.work / 'userdata'
    return out, out / 'userdata-root.img', out / 'userdata-root.json'


def image_size(dmg):
    if platform.system() != 'Darwin':
        return udif.Image(dmg).size
    info = subprocess.run(['hdiutil', 'imageinfo', '-plist', str(dmg)], capture_output=True, check=True).stdout
    return plistlib.loads(info)['Size Information']['Total Bytes']


def attach(dmg):
    """Attach read-only without mounting; return the whole-disk device."""
    out = subprocess.run(['hdiutil', 'attach', '-nomount', '-readonly', '-noverify', '-noautofsck', str(dmg)],
                         capture_output=True, text=True, check=True).stdout
    for line in out.splitlines():
        match = re.match(r'(/dev/disk\d+)\s', line)
        if match:
            return match.group(1)
    raise Error('could not find the attached disk device')


def disk_blocks(dmg, size):
    """The raw disk of a disk image, in order: hdiutil's /dev/rdiskN on macOS, udif.py on other hosts."""
    if platform.system() != 'Darwin':
        yield from udif.Image(dmg).blocks()
        return
    device = attach(dmg)
    try:
        raw = device.replace('/dev/disk', '/dev/rdisk')
        done = 0
        with open(raw, 'rb', buffering=0) as handle:
            while done < size:
                want = min(CHUNK, size - done)
                data = handle.read(want)
                if len(data) != want:
                    raise Error(f'short read from {raw} at {done}')
                yield data
                done += want
    finally:
        subprocess.run(['hdiutil', 'detach', device], capture_output=True)



APFS_TYPE_GUID = bytes.fromhex('ef57347c0000aa11aa1100306543ecac')  # 7C3457EF-0000-11AA-AA11-00306543ECAC
APFS_VOL_ROLE_SYSTEM = 0x1


def guid_string(raw):
    """The canonical uppercase form of a GUID, as the kernel's uuid_unparse prints it."""
    first, second, third = struct.unpack_from('<IHH', raw, 0)
    return '%08X-%04X-%04X-%s-%s' % (first, second, third, raw[8:10].hex().upper(), raw[10:16].hex().upper())


def guid_bytes(value):
    """The on-disk GPT form of a canonical GUID string."""
    fields = value.split('-')
    return struct.pack('<IHH', int(fields[0], 16), int(fields[1], 16), int(fields[2], 16)) + bytes.fromhex(''.join(fields[3:]))


def uuid_string(raw):
    """The canonical uppercase form of an RFC-order 16-byte UUID (APFS superblocks keep this order)."""
    return '%s-%s-%s-%s-%s' % (raw[0:4].hex().upper(), raw[4:6].hex().upper(), raw[6:8].hex().upper(),
                               raw[8:10].hex().upper(), raw[10:16].hex().upper())


def fletcher64(data):
    """APFS object checksum: the two's complement of the Fletcher-64 sum, in the object's first 8 bytes."""
    lo = hi = 0
    for (word,) in struct.iter_unpack('<I', data):
        lo = (lo + word) % 0xFFFFFFFF
        hi = (hi + lo) % 0xFFFFFFFF
    c0 = 0xFFFFFFFF - ((lo + hi) % 0xFFFFFFFF)
    c1 = 0xFFFFFFFF - ((lo + c0) % 0xFFFFFFFF)
    return struct.pack('<II', c0, c1)


def read_at(image, offset, size):
    image.seek(offset)
    data = image.read(size)
    if len(data) != size:
        raise Error(f'short read at {offset:#x}: {len(data)} of {size} bytes')
    return data


def gpt_header(image, window, header_offset):
    """One GPT header (primary: sector 1, backup: last sector) and its entry array, CRCs verified."""
    header = bytearray(read_at(image, window + header_offset, 512))
    if header[0:8] != b'EFI PART':
        return None
    header_size, = struct.unpack_from('<I', header, 12)
    header_crc, = struct.unpack_from('<I', header, 16)
    header[16:20] = b'\0\0\0\0'
    if zlib.crc32(bytes(header[:header_size])) & 0xffffffff != header_crc:
        raise Error(f'GPT header CRC is invalid at window+{header_offset:#x}')
    entries_lba, = struct.unpack_from('<Q', header, 72)
    count, entry_size = struct.unpack_from('<II', header, 80)
    entries_crc, = struct.unpack_from('<I', header, 88)
    entries = bytearray(read_at(image, window + entries_lba * 512, count * entry_size))
    if zlib.crc32(bytes(entries)) & 0xffffffff != entries_crc:
        raise Error(f'GPT entry array CRC is invalid at window+{header_offset:#x}')
    return header, entries, entries_lba, count, entry_size, header_size


def gpt_apfs_partition(image, window, window_size):
    """The APFS partition of a GPT disk window, or None for a window without a GPT."""
    primary = gpt_header(image, window, 512)
    if primary is None:
        return None
    _, entries, _, count, entry_size, _ = primary
    for index in range(count):
        entry = entries[index * entry_size:(index + 1) * entry_size]
        if entry[:16] != APFS_TYPE_GUID:
            continue
        first, last = struct.unpack_from('<QQ', entry, 32)
        return dict(index=index, first_lba=first, last_lba=last, unique=guid_string(entry[16:32]),
                    base=first * 512, size=(last - first + 1) * 512,
                    name=entry[56:128].decode('utf-16-le', 'replace').split('\0')[0])
    return None


def apfs_root_volume(image, base, size):
    """The live root volume of an APFS container: the newest checksummed superblock copy with role SYSTEM.

    A volume superblock is written to a new block by every transaction, so a container keeps older copies
    behind; only a copy whose Fletcher-64 checksum is valid is a superblock, and the one with the highest xid
    is the volume the container currently describes.
    """
    block = 4096
    nxsb = read_at(image, base, block)
    if nxsb[32:36] != b'NXSB':
        raise Error(f'no APFS container superblock at {base:#x}')
    block_size, = struct.unpack_from('<I', nxsb, 36)
    block_count, = struct.unpack_from('<Q', nxsb, 40)
    if block_size < block or block_size % 512 or block_count * block_size > size:
        raise Error(f'APFS container at {base:#x}: unsupported block size {block_size} or block count {block_count}')
    volumes, cursor = {}, 0
    image.seek(base)
    while cursor < block_count * block_size:
        chunk = image.read(min(CHUNK, block_count * block_size - cursor))
        if not chunk:
            raise Error(f'APFS container at {base:#x}: short read after {cursor} bytes')
        for at in range(0, len(chunk) - block_size + 1, block_size):
            superblock = chunk[at:at + block_size]
            if superblock[32:36] != b'APSB' or fletcher64(superblock[8:block_size]) != superblock[0:8]:
                continue
            xid, = struct.unpack_from('<Q', superblock, 16)
            uuid = uuid_string(superblock[240:256])
            role, = struct.unpack_from('<H', superblock, 0x3C4)
            name = superblock[0x2C0:0x3C0].split(b'\0')[0].decode('utf-8', 'replace')
            if uuid not in volumes or xid > volumes[uuid]['xid']:
                volumes[uuid] = dict(xid=xid, role=role, name=name)
        cursor += len(chunk)
    roots = [uuid for uuid, volume in volumes.items() if volume['role'] & APFS_VOL_ROLE_SYSTEM]
    if len(roots) == 1:
        uuid = roots[0]
    elif len(volumes) == 1:
        uuid = next(iter(volumes))
    else:
        described = ', '.join(f'{u} role {v["role"]} {v["name"]!r}' for u, v in volumes.items())
        raise Error(f'APFS container at {base:#x} has no single root volume: {described}')
    return dict(uuid=uuid, container=uuid_string(nxsb[0x48:0x58]), **volumes[uuid])


def pin_root_uuid(image, name, window, window_size):
    """Pin the OS window's APFS partition UniqueGUID to the window's root volume UUID, in both GPT copies."""
    if name != 'OS':
        return None
    partition = gpt_apfs_partition(image, window, window_size)
    if partition is None:
        log(f'userdata: {name}: the window has no GPT APFS partition to pin; the block driver publishes the volume UUID')
        return None
    volume = apfs_root_volume(image, window + partition['base'], partition['size'])
    before = partition['unique']
    log(f'userdata: {name}: GPT APFS partition {partition["index"]} LBA {partition["first_lba"]}..{partition["last_lba"]}'
        f' base={partition["base"]:#x} size={partition["size"]:#x} UniqueGUID {before}')
    log(f'userdata: {name}: root volume {volume["name"]!r} container {volume["container"]}'
        f' role {volume["role"]} xid {volume["xid"]} UUID {volume["uuid"]}')
    if before == volume['uuid']:
        log(f'userdata: {name}: the GPT UniqueGUID already is the root volume UUID')
        return dict(name=name, partition=partition, volume=volume, before=before, after=before, changed=False)
    for label, header_offset in (('primary', 512), ('backup', (window_size // 512 - 1) * 512)):
        header, entries, entries_lba, count, entry_size, header_size = gpt_header(image, window, header_offset)
        changed = False
        for index in range(count):
            entry = entries[index * entry_size:(index + 1) * entry_size]
            if entry[:16] == APFS_TYPE_GUID and guid_string(entry[16:32]) == before:
                entries[index * entry_size + 16:index * entry_size + 32] = guid_bytes(volume['uuid'])
                changed = True
        if not changed:
            raise Error(f'{name}: the {label} GPT entry array has no partition with UniqueGUID {before}')
        image.seek(window + entries_lba * 512)
        image.write(entries)
        struct.pack_into('<I', header, 88, zlib.crc32(bytes(entries)) & 0xffffffff)  # entry array CRC
        header[16:20] = b'\0\0\0\0'
        struct.pack_into('<I', header, 16, zlib.crc32(bytes(header[:header_size])) & 0xffffffff)  # header CRC
        image.seek(window + header_offset)
        image.write(header)
    pinned = gpt_apfs_partition(image, window, window_size)
    if not pinned or pinned['unique'] != volume['uuid']:
        raise Error(f'{name}: the pinned GPT UniqueGUID did not read back as {volume["uuid"]}')
    return dict(name=name, partition=pinned, volume=volume, before=before, after=volume['uuid'], changed=True)


def window_sha256(image, offset, size):
    digest = hashlib.sha256()
    image.seek(offset)
    done = 0
    while done < size:
        data = image.read(min(CHUNK, size - done))
        if not data:
            raise Error(f'short read hashing the window at {offset:#x}')
        digest.update(data)
        done += len(data)
    return digest.digest()


def build(ctx, dry_run=False):
    log('userdata payload')
    spec = ctx.board.get('userdata')
    if not spec:
        raise Error('board.toml has no [userdata]')
    if platform.system() == 'Darwin':
        tool('hdiutil', 'the disk images are attached with macOS hdiutil')
    source = Ipsw(ctx)
    capacity = (spec['last_lba'] - spec['first_lba'] + 1) * spec.get('lba_bytes', 4096)
    windows = []
    for window in spec.get('windows', []):
        try:
            source.member(window['component'])
        except Error:
            if not window.get('optional'):
                raise
            log(f'userdata: {window["name"]} skipped, {window["component"]} is not in this IPSW')
            continue
        windows.append(window)
    if not windows:
        raise Error('[userdata] windows selects no disk image; the OS profile defines them')
    if dry_run:
        for window in windows:
            name, size, _ = source.info(window['component'])
            log(f'userdata: {window["name"]} would be extracted from {name} ({size >> 20} MiB)')
        log('userdata: dry run, nothing extracted or written')
        return None
    sources = [(window['name'], source.disk_image(window['component'])) for window in windows]
    layout, cursor = [], MIB
    for name, dmg in sources:
        size = image_size(dmg)
        layout.append((name, cursor, size))
        cursor += (size + MIB - 1) // MIB * MIB
    objects = []
    for spec_text in getattr(ctx.args, 'object', None) or []:
        name, sep, rest = spec_text.partition('=')
        file_text, _, skip_text = rest.partition(':')
        path = Path(file_text).expanduser()
        if not sep or not name or len(name.encode()) > 31 or not path.is_file():
            raise Error(f'--object {spec_text}: expected NAME=FILE[:OFFSET] with an existing file and a name under 32 bytes')
        skip = int(skip_text, 0) if skip_text else 0
        size = path.stat().st_size - skip
        if skip < 0 or size <= 0:
            raise Error(f'--object {spec_text}: offset outside the file')
        objects.append((name, cursor, size, path, skip))
        cursor += (size + MIB - 1) // MIB * MIB
    if len(layout) + len(objects) > 8 or len(layout) > 4 or len(objects) > 4:
        raise Error('the root manifest holds at most 4 windows and 4 data objects')
    total = cursor
    log(f'userdata: image {total} bytes ({total / 2**30:.2f} GiB) in a partition of {capacity} bytes')
    if total > capacity:
        raise Error('the image is larger than the userdata partition')
    for name, dmg in sources:
        log(f'userdata: {name} from {dmg.name}')
    out, image, report = paths(ctx)
    out.mkdir(parents=True, exist_ok=True)
    entries = []
    root = None
    with image.open('w+b') as target:
        target.truncate(total)
        for (name, offset, size), (_, dmg) in zip(layout, sources):
            target.seek(offset)
            done = 0
            with contextlib.closing(disk_blocks(dmg, size)) as blocks:
                for data in blocks:
                    target.write(data)
                    done += len(data)
            if done != size:
                raise Error(f'{dmg.name}: {done} bytes of raw disk, expected {size}')
        for name, offset, size in layout:
            pinned = pin_root_uuid(target, name, offset, size)
            if pinned:
                root = pinned
                if pinned['changed']:
                    log(f'userdata: {name}: GPT UniqueGUID {pinned["before"]} -> {pinned["after"]}'
                        f' (primary and backup, CRCs recomputed)')
            entries.append((name, offset, size, window_sha256(target, offset, size)))
            log(f'userdata: {name} {size} bytes at {offset:#x} sha256 {entries[-1][3].hex()}')
        object_entries = []
        for name, offset, size, path, skip in objects:
            with path.open('rb') as handle:
                handle.seek(skip)
                data = handle.read(size)
            if len(data) != size:
                raise Error(f'{path}: short read for object {name}')
            target.seek(offset)
            target.write(data)
            object_entries.append((name, offset, size, hashlib.sha256(data).digest()))
            log(f'userdata: object {name} {size} bytes at {offset:#x} from {path.name}')
        header = bytearray(4096)
        header[0:8] = b'SHNGROOT'
        struct.pack_into('<IIQ', header, 8, 2 if object_entries else 1, len(entries) + len(object_entries), total)
        rows = [(e, 512, 1) for e in entries] + [(e, 4096, 3) for e in object_entries]
        for index, ((name, offset, size, digest), block, flags) in enumerate(rows):
            struct.pack_into('<32sQQII32s40s', header, 24 + 128 * index, name.encode(), offset, size, block, flags, digest, bytes(40))
        header[4064:4096] = hashlib.sha256(bytes(header[:4064])).digest()
        target.seek(0)
        target.write(header)
    expected = ((ctx.board.get('payload') or {}).get('adt') or {}).get('root_match_volume_uuid')
    if root and expected and str(expected).upper() != root['volume']['uuid']:
        log(f'userdata: WARNING: board.toml root_match_volume_uuid {expected} is not the image root volume UUID '
            f'{root["volume"]["uuid"]}; rebuild the payload and boot image with the image UUID')
    data = {'image_bytes': total, 'image_sha256': sha256_file(image), 'manifest_sha256': hashlib.sha256(bytes(header)).hexdigest(),
            'windows': [{'name': n, 'offset': o, 'size': s, 'sha256': d.hex()} for n, o, s, d in entries],
            'objects': [{'name': n, 'offset': o, 'size': s, 'sha256': d.hex()} for n, o, s, d in object_entries],
            'root_match_volume_uuid': root['volume']['uuid'] if root else None,
            'root_window': None if not root else {
                'window': root['name'], 'volume_name': root['volume']['name'], 'volume_role': root['volume']['role'],
                'container_uuid': root['volume']['container'], 'partition_base': root['partition']['base'],
                'partition_bytes': root['partition']['size'], 'partition_unique_before': root['before'],
                'gpt_unique_pinned': root['changed']},
            'userdata_bytes': capacity, 'flash_command': f'fastboot flash userdata {image}',
            'source': 'remote' if source.remote else 'local', 'hardware_tested': False}
    report.write_text(json.dumps(data, indent=2) + '\n')
    log(f'userdata: {image}')
    if root:
        log(f'userdata: root volume UUID {root["volume"]["uuid"]} ({root["volume"]["name"]!r}); '
            f'GPT UniqueGUID {"pinned" if root["changed"] else "already matched"}')
    log(f'flash it yourself with: {data["flash_command"]}')
    return image
