#!/usr/bin/env python3
"""Create a first-install APFS Data seed from a read-only IPSW OS mount.

The resulting seed is installation state. Keep it for subsequent builds: APFS
UUIDs and transaction metadata make a new invocation a different installation.
"""
import argparse
import json
import os
from pathlib import Path
import re
import plistlib
import shutil
import stat
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'drivers/DarwinBoot/Test'))
import packed_ramdisk


APFS_CONTAINER_HINT = 'EF57347C-0000-11AA-AA11-00306543ECAC'


def apfs_entities(attached):
    """Physical store, APFS container and volume devices of a freshly attached image."""
    entities = [(entry.get('dev-entry', ''), entry.get('content-hint', '').upper())
                for entry in attached.get('system-entities', [])]
    hints = dict(entities)
    stores = [device for device, _ in entities
              if re.fullmatch(r'/dev/disk\d+', device) and hints[device] != APFS_CONTAINER_HINT]
    containers = [device for device, _ in entities
                  if re.fullmatch(r'/dev/disk\d+', device) and hints[device] == APFS_CONTAINER_HINT]
    volumes = [device for device, _ in entities if re.fullmatch(r'/dev/disk\d+s\d+', device)]
    if len(stores) != 1 or len(containers) > 1:
        raise SystemExit('unexpected image attachment: ' + repr(entities))
    return stores[0], (containers[0] if containers else None), volumes


def apfs_containers(reference):
    listing = plistlib.loads(subprocess.check_output(['diskutil', 'apfs', 'list', '-plist', reference]))
    return listing.get('Containers', [])


def data_role_volumes(containers):
    found = []
    for container in containers:
        for volume in container.get('Volumes', []):
            if 'Data' in (volume.get('Roles') or []):
                found.append('/dev/' + volume['DeviceIdentifier'])
    return found


def newfs_apfs_help():
    try:
        result = subprocess.run(['newfs_apfs', '-h'], capture_output=True, text=True)
    except FileNotFoundError:
        return 'newfs_apfs is not available', 'newfs_apfs'
    return ((result.stdout or '') + (result.stderr or '')).strip(), 'newfs_apfs -h'


def add_data_role_volume(container, store):
    """Create the userdata volume with APFS_VOL_ROLE_DATA (0x40) and prove the role before anything is written.

    hdiutil create -fs APFS makes a role-less volume, and usermanagerd then refuses the disk with "disk1s1 Volume Data
    role 0 Not a System or data volume" and launchd keeps the LoginWindow UID (UMD_INIT ENODEV)."""
    errors = []
    for arguments in (['diskutil', 'apfs', 'addVolume', container, 'APFS', 'Data', '-role', 'D'],
                      ['diskutil', 'apfs', 'addVolume', container, 'Data', 'APFS', '-role', 'D']):
        result = subprocess.run(arguments, capture_output=True, text=True)
        found = data_role_volumes(apfs_containers(container))
        if result.returncode == 0 and len(found) == 1:
            print('created %s with APFS_VOL_ROLE_DATA' % found[0], flush=True)
            return found[0]
        errors.append('%s -> exit %d %s%s' % (' '.join(arguments), result.returncode,
                                              (result.stdout or '').strip(), (result.stderr or '').strip()))
    help_text, label = newfs_apfs_help()
    if re.search(r'^\s*-R\b|\brole\b', help_text, re.M):
        subprocess.run(['diskutil', 'apfs', 'deleteContainer', container], check=True)
        created = subprocess.run(['newfs_apfs', '-v', 'Data', '-R', 'D', store], capture_output=True, text=True)
        found = data_role_volumes(apfs_containers(store))
        if created.returncode == 0 and len(found) == 1:
            print('created %s with APFS_VOL_ROLE_DATA through newfs_apfs' % found[0], flush=True)
            return found[0]
        errors.append('newfs_apfs -v Data -R D -> exit %d %s%s'
                      % (created.returncode, (created.stdout or '').strip(), (created.stderr or '').strip()))
    else:
        errors.append('%s advertises no role option' % label)
    raise SystemExit('cannot create a Data volume with APFS_VOL_ROLE_DATA on %s:\n  %s\n%s'
                     % (container, '\n  '.join(errors), help_text))


def mount_volume(device, mount):
    """Mount the volume at mount, where the caller writes the seed's files.

    diskutil apfs addVolume mounts the new volume itself (at /Volumes/<name>), so it is unmounted first; the mount is
    asserted with os.path.ismount because a volume mounted somewhere else silently packs an empty Data volume."""
    subprocess.run(['diskutil', 'unmount', device], capture_output=True, text=True)
    attempts = [['mount_apfs', '-o', 'noowners', device, str(mount)],
                ['diskutil', 'mount', '-mountPoint', str(mount), device]]
    failures = []
    for arguments in attempts:
        result = subprocess.run(arguments, capture_output=True, text=True)
        if result.returncode == 0 and os.path.ismount(mount):
            print('mounted %s at %s' % (device, mount), flush=True)
            return
        failures.append('%s -> exit %d %s%s' % (' '.join(arguments), result.returncode,
                                                (result.stdout or '').strip(), (result.stderr or '').strip()))
    raise SystemExit('cannot mount %s at %s:\n  %s' % (device, mount, '\n  '.join(failures)))


def merge(mount, home, name, values):
    path = mount / home / 'Library/Preferences' / (name + '.plist')
    path.parent.mkdir(parents=True, exist_ok=True)
    content = plistlib.loads(path.read_bytes()) if path.is_file() else {}
    content.update(values)
    path.write_bytes(plistlib.dumps(content, fmt=plistlib.FMT_BINARY))
    path.chmod(0o644)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('os_mount', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--gib', type=int, required=True)
    parser.add_argument('--build', required=True)
    parser.add_argument('--skip-setup', action='store_true')
    args = parser.parse_args()
    source = args.os_mount / 'private/var'
    if not (args.os_mount / 'sbin/launchd').is_file() or not source.is_dir():
        parser.error('not an IPSW OS volume')
    if args.output.exists():
        parser.error('refuse to overwrite an existing installation seed')
    if not 3 <= args.gib <= 1024:
        parser.error('--gib must be in 3..1024')
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='new-data-', dir=args.output.parent) as td:
        work = Path(td)
        raw = work / 'seed.cdr'
        subprocess.run(['hdiutil', 'create', '-size', '32m', '-layout', 'NONE', '-fs', 'APFS',
                        '-volname', 'Data', '-type', 'UDTO', raw], check=True)
        mount = work / 'mount'
        mount.mkdir()
        attached = plistlib.loads(subprocess.check_output(['hdiutil', 'attach', '-nobrowse', '-owners', 'off',
                                                           '-nomount', '-plist', raw]))
        store, container, placeholders = apfs_entities(attached)
        for placeholder in placeholders:
            # hdiutil's own volume has no APFS role; the userdata volume must be APFS_VOL_ROLE_DATA.
            subprocess.run(['diskutil', 'apfs', 'deleteVolume', placeholder], check=True)
        device = add_data_role_volume(container, store)
        mount_volume(device, mount)
        try:
            for current, dirs, files in os.walk(source, followlinks=False):
                dirs[:] = [name for name in dirs if name != 'staged_system_apps']
                dest = mount / Path(current).relative_to(source)
                dest.mkdir(exist_ok=True)
                dest.chmod(stat.S_IMODE(Path(current).stat().st_mode))
                for name in list(dirs) + files:
                    src, dst = Path(current) / name, dest / name
                    if src.is_symlink():
                        dst.symlink_to(os.readlink(src))
                        if name in dirs:
                            dirs.remove(name)
                    elif src.is_file():
                        shutil.copy2(src, dst)
            for name in ('keybags', 'mobile/tmp', 'tmp', 'run', 'containers/Bundle',
                         'containers/Data/System', 'containers/Shared/SystemGroup', 'containers/Temp'):
                (mount / name).mkdir(parents=True, exist_ok=True)
            (mount / 'tmp').chmod(0o1777)
            copied = sum(len(files) + len(dirs) for _, dirs, files in os.walk(mount))
            print('populated %s from %s (%d entries)' % (mount, source, copied), flush=True)
            if args.skip_setup:
                merge(mount, 'mobile', 'com.apple.purplebuddy', dict(SetupDone=True,
                      SetupFinishedAllSteps=True, SetupVersion=11, daemonizeNeedsToRun=False))
                merge(mount, 'mobile', 'com.apple.purplebuddy.notbackedup', {name: False for name in (
                    'ShouldRunDiagnosticsMiniBuddy', 'ShouldRunHSA2MiniBuddy', 'ShouldRunKeychainSyncMiniBuddy',
                    'ShouldRunMesaMiniBuddy', 'ShouldRunPaymentMiniBuddy', 'ShouldRunStandardMiniBuddy', 'SilentICDPUpgrade')})
                merge(mount, 'mobile', 'com.apple.managedconfiguration.notbackedup',
                      dict(LockdownActivationIndicatesCloudConfigurationAvailable=False))
                merge(mount, 'mobile', 'com.apple.springboard', dict(BKNoWatchdogs=True,
                      FBLaunchWatchdogExceptions={'com.apple.purplebuddy': 100.0}, MCForceShowCloudConfigurationUI=False))
                merge(mount, 'mobile', 'com.apple.migration', dict(LastSystemVersion=args.build,
                      DMUserDataDisposition=dict(SyntheticDidUpgrade=False, buildVersion=args.build)))
            for home in ('root', 'mobile'):
                for name in ('backboardd', '.GlobalPreferences'):
                    merge(mount, home, name, dict(CAEnableDeepFramebuffer=False,
                          CAEnableFramebufferCompression=False, CAEnableIOSurfaceCompression=False))
        finally:
            if os.path.ismount(mount):
                subprocess.run(['umount', str(mount)], check=True)
            subprocess.run(['hdiutil', 'detach', store, '-force'], check=True)
        base = work / 'base.dbr'
        packed_ramdisk.pack(raw, base)
        candidate = work / 'data.dbr'
        subprocess.run([sys.executable, ROOT / 'scripts/seed-data-grow.py', '--gib', str(args.gib), base, candidate], check=True)
        candidate.replace(args.output)
    print(json.dumps(dict(output=str(args.output), first_install=True, preserve_for_future_builds=True)))


if __name__ == '__main__':
    main()
