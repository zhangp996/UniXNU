/** @file
  Publish the FAT initrd from a Mu-Silicium FDT handoff as a read-only block device.

  SPDX-License-Identifier: BSD-2-Clause
**/

#include <Uefi.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>
#include <Library/DebugLib.h>
#include <Library/FdtLib.h>
#include <Library/HobLib.h>
#include <Library/MemoryAllocationLib.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Protocol/BlockIo.h>
#include <Protocol/DevicePath.h>
#include <Protocol/Decompress.h>

// Mu-Silicium SEC stores the incoming x0 value in this HOB as a UINT64.
STATIC CONST EFI_GUID mEntryArgHobGuid = {
  0xDAEE82E6, 0x8090, 0x4E72, { 0xBF, 0xB9, 0x78, 0xC1, 0x3C, 0xD4, 0xE3, 0x59 }
};

STATIC
UINT64
ReadCells (
  IN CONST VOID  *Data,
  IN UINT32      Cells
  )
{
  if (Cells == 2) {
    return Fdt64ToCpu (ReadUnaligned64 (Data));
  }

  return Fdt32ToCpu (ReadUnaligned32 (Data));
}

#define RAM_BLOCK_SIZE  512

#pragma pack(1)
typedef struct {
  VENDOR_DEVICE_PATH          Vendor;
  EFI_DEVICE_PATH_PROTOCOL    End;
} RAM_BLOCK_DEVICE_PATH;
#pragma pack()

STATIC RAM_BLOCK_DEVICE_PATH  mDevicePath = {
  {
    { HARDWARE_DEVICE_PATH, HW_VENDOR_DP, { (UINT8)sizeof (VENDOR_DEVICE_PATH), (UINT8)(sizeof (VENDOR_DEVICE_PATH) >> 8) } },
    { 0xA9C6827C, 0x1BD8, 0x410C, { 0x88, 0x5A, 0xC4, 0x65, 0x00, 0xF7, 0xD8, 0x36 } }
  },
  { END_DEVICE_PATH_TYPE, END_ENTIRE_DEVICE_PATH_SUBTYPE, { sizeof (EFI_DEVICE_PATH_PROTOCOL), 0 } }
};

STATIC UINT8                    *mRamBase;
STATIC EFI_BLOCK_IO_MEDIA       mMedia;
STATIC EFI_DECOMPRESS_PROTOCOL  *mDecompress;
STATIC UINTN                    mSourceBytes;
STATIC UINT64                   mLogicalBytes;
STATIC UINT32                   mChunkCount;
STATIC UINT8                    *mChunkCache;
STATIC VOID                     *mScratch;
STATIC UINT32                   mScratchBytes;
STATIC UINT32                   mCachedChunk = MAX_UINT32;

#define PACKED_HEADER_SIZE  24
#define PACKED_CHUNK_SIZE   (1024 * 1024)

STATIC
EFI_STATUS
ReadPackedChunk (
  IN UINT32  Index
  )
{
  EFI_STATUS  Status;
  UINT32      Offset;
  UINT32      Length;
  UINT32      DestinationBytes;
  UINT32      ScratchBytes;
  UINT32      Expected;

  if (Index == mCachedChunk) {
    return EFI_SUCCESS;
  }
  if (Index >= mChunkCount) {
    return EFI_INVALID_PARAMETER;
  }
  Offset = ReadUnaligned32 ((CONST UINT32 *)(mRamBase + PACKED_HEADER_SIZE + Index * 8));
  Length = ReadUnaligned32 ((CONST UINT32 *)(mRamBase + PACKED_HEADER_SIZE + Index * 8 + 4));
  if ((Offset < PACKED_HEADER_SIZE + mChunkCount * 8) || (Length < 8) ||
      ((UINT64)Offset + Length > mSourceBytes)) {
    return EFI_COMPROMISED_DATA;
  }
  Status = mDecompress->GetInfo (mDecompress, mRamBase + Offset, Length,
                               &DestinationBytes, &ScratchBytes);
  Expected = (UINT32)MIN ((UINT64)PACKED_CHUNK_SIZE, mLogicalBytes - (UINT64)Index * PACKED_CHUNK_SIZE);
  if (EFI_ERROR (Status) || (DestinationBytes != Expected)) {
    return EFI_COMPROMISED_DATA;
  }
  if (ScratchBytes > mScratchBytes) {
    if (mScratch != NULL) {
      FreePool (mScratch);
    }
    mScratch = AllocatePool (ScratchBytes);
    mScratchBytes = mScratch == NULL ? 0 : ScratchBytes;
    if (mScratch == NULL) {
      return EFI_OUT_OF_RESOURCES;
    }
  }
  Status = mDecompress->Decompress (mDecompress, mRamBase + Offset, Length,
                                  mChunkCache, DestinationBytes, mScratch, ScratchBytes);
  if (!EFI_ERROR (Status)) {
    mCachedChunk = Index;
  }
  return Status;
}

STATIC
EFI_STATUS
EFIAPI
RamBlockReset (
  IN EFI_BLOCK_IO_PROTOCOL  *This,
  IN BOOLEAN                ExtendedVerification
  )
{
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
RamBlockRead (
  IN  EFI_BLOCK_IO_PROTOCOL  *This,
  IN  UINT32                 MediaId,
  IN  EFI_LBA                Lba,
  IN  UINTN                  BufferSize,
  OUT VOID                   *Buffer
  )
{
  if (Buffer == NULL) {
    return EFI_INVALID_PARAMETER;
  }

  if (MediaId != mMedia.MediaId) {
    return EFI_MEDIA_CHANGED;
  }

  if ((BufferSize % RAM_BLOCK_SIZE) != 0) {
    return EFI_BAD_BUFFER_SIZE;
  }

  if ((Lba > mMedia.LastBlock) || ((BufferSize / RAM_BLOCK_SIZE) > (mMedia.LastBlock + 1 - Lba))) {
    return EFI_INVALID_PARAMETER;
  }

  if (mDecompress != NULL) {
    UINT64      Position = Lba * RAM_BLOCK_SIZE;
    UINTN       Copied = 0;
    EFI_STATUS  Status;
    while (Copied < BufferSize) {
      UINT32  Index = (UINT32)(Position / PACKED_CHUNK_SIZE);
      UINTN   Offset = (UINTN)(Position % PACKED_CHUNK_SIZE);
      UINTN   Bytes = MIN (BufferSize - Copied, PACKED_CHUNK_SIZE - Offset);
      Status = ReadPackedChunk (Index);
      if (EFI_ERROR (Status)) {
        return Status;
      }
      CopyMem ((UINT8 *)Buffer + Copied, mChunkCache + Offset, Bytes);
      Copied += Bytes;
      Position += Bytes;
    }
  } else {
    CopyMem (Buffer, mRamBase + Lba * RAM_BLOCK_SIZE, BufferSize);
  }
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
RamBlockWrite (
  IN EFI_BLOCK_IO_PROTOCOL  *This,
  IN UINT32                 MediaId,
  IN EFI_LBA                Lba,
  IN UINTN                  BufferSize,
  IN VOID                   *Buffer
  )
{
  return EFI_WRITE_PROTECTED;
}

STATIC
EFI_STATUS
EFIAPI
RamBlockFlush (
  IN EFI_BLOCK_IO_PROTOCOL  *This
  )
{
  return EFI_SUCCESS;
}

STATIC EFI_BLOCK_IO_PROTOCOL  mBlockIo = {
  EFI_BLOCK_IO_PROTOCOL_REVISION,
  &mMedia,
  RamBlockReset,
  RamBlockRead,
  RamBlockWrite,
  RamBlockFlush
};

#define SHIM_INFO_BASE   0x9FFE0000ULL
#define SHIM_INFO_MAGIC  0x53484D31U

STATIC
UINT64
FatVolumeBytes (
  IN CONST UINT8  *Base
  )
{
  UINT16  Bps;
  UINT16  Rsvd;
  UINT16  NumFats;
  UINT16  TotSec16;
  UINT8   Spc;
  UINT32  TotSec32;
  UINT64  Total;

  if ((Base[510] != 0x55) || (Base[511] != 0xAA)) {
    return 0;
  }

  Bps      = (UINT16)(Base[11] | (Base[12] << 8));
  Spc      = Base[13];
  Rsvd     = (UINT16)(Base[14] | (Base[15] << 8));
  NumFats  = (UINT16)(Base[16] | (Base[17] << 8));
  TotSec16 = (UINT16)(Base[19] | (Base[20] << 8));
  TotSec32 = (UINT32)Base[32] | ((UINT32)Base[33] << 8) | ((UINT32)Base[34] << 16) | ((UINT32)Base[35] << 24);
  if ((Bps != 512) && (Bps != 1024) && (Bps != 2048) && (Bps != 4096)) {
    return 0;
  }
  if ((Spc == 0) || ((Spc & (Spc - 1)) != 0)) {
    return 0;
  }
  if ((Rsvd == 0) || (NumFats == 0)) {
    return 0;
  }
  Total = (TotSec16 != 0) ? TotSec16 : TotSec32;
  if (Total == 0) {
    return 0;
  }
  return Total * Bps;
}

//
// Fallback when the bootloader did not write /chosen/linux,initrd-*: scan only
// the RAM regions the UEFI memory map declares (never an unmapped gap) for a
// FAT16/32 boot sector, in 2 MiB steps.
//
STATIC
BOOLEAN
AddressInMap (
  IN EFI_MEMORY_DESCRIPTOR  *Map,
  IN UINTN                  Count,
  IN UINTN                  DescSize,
  IN UINT64                 Address,
  IN UINT64                 Length
  )
{
  UINTN                  Index;
  EFI_MEMORY_DESCRIPTOR  *Desc;

  for (Index = 0; Index < Count; Index++) {
    Desc = (EFI_MEMORY_DESCRIPTOR *)((UINT8 *)Map + Index * DescSize);
    if ((Desc->Type != EfiConventionalMemory) && (Desc->Type != EfiBootServicesData) &&
        (Desc->Type != EfiLoaderData) && (Desc->Type != EfiReservedMemoryType))
    {
      continue;
    }
    if ((Address >= Desc->PhysicalStart) &&
        (Address + Length <= Desc->PhysicalStart + Desc->NumberOfPages * 4096ULL))
    {
      return TRUE;
    }
  }
  return FALSE;
}

//
// Fallback when the bootloader does not write /chosen/linux,initrd-* (measured:
// the IN2020 ABL never does, in any of the three DT variants).  Try the fixed
// candidates first, then scan the RAM regions the UEFI memory map declares in
// 1 MiB steps; every address is tested against the map, so no unmapped gap is
// ever read.
//
STATIC
BOOLEAN
ScanForFwVolume (
  OUT UINT64  *Start,
  OUT UINT64  *End
  )
{
  STATIC CONST UINT64    Candidates[] = { 0x01000000ULL, 0x02000000ULL, 0x81000000ULL, 0x82000000ULL };
  UINTN                  Size;
  UINTN                  MapKey;
  UINTN                  DescSize;
  UINT32                 DescVer;
  EFI_MEMORY_DESCRIPTOR  *Map;
  EFI_STATUS             Status;
  UINTN                  Count;
  UINTN                  Index;
  UINTN                  Cand;
  EFI_MEMORY_DESCRIPTOR  *Desc;
  UINT64                 Len;
  UINT64                 Off;
  UINT64                 Vol;

  Size   = 0;
  Status = gBS->GetMemoryMap (&Size, NULL, &MapKey, &DescSize, &DescVer);
  if (Status != EFI_BUFFER_TOO_SMALL) {
    return FALSE;
  }
  Size += 8 * sizeof (EFI_MEMORY_DESCRIPTOR);
  Map   = AllocatePool (Size);
  if (Map == NULL) {
    return FALSE;
  }
  Status = gBS->GetMemoryMap (&Size, Map, &MapKey, &DescSize, &DescVer);
  if (EFI_ERROR (Status)) {
    FreePool (Map);
    return FALSE;
  }
  Count = Size / DescSize;

  for (Cand = 0; Cand < ARRAY_SIZE (Candidates); Cand++) {
    if (!AddressInMap (Map, Count, DescSize, Candidates[Cand], 0x1000)) {
      continue;
    }
    Vol = FatVolumeBytes ((CONST UINT8 *)(UINTN)Candidates[Cand]);
    if (Vol >= (4ULL << 20)) {
      *Start = Candidates[Cand];
      *End   = *Start + Vol;
      DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: FAT candidate 0x%lx size 0x%lx (fixed)\n", *Start, Vol));
      FreePool (Map);
      return TRUE;
    }
  }

  for (Index = 0; Index < Count; Index++) {
    Desc = (EFI_MEMORY_DESCRIPTOR *)((UINT8 *)Map + Index * DescSize);
    if ((Desc->Type != EfiConventionalMemory) && (Desc->Type != EfiBootServicesData) &&
        (Desc->Type != EfiLoaderData) && (Desc->Type != EfiReservedMemoryType))
    {
      continue;
    }
    Len = Desc->NumberOfPages * 4096ULL;
    if (Len < (16ULL << 20)) {
      continue;
    }
    for (Off = 0; Off + (4ULL << 20) <= Len; Off += 0x100000ULL) {
      Vol = FatVolumeBytes ((CONST UINT8 *)(UINTN)(Desc->PhysicalStart + Off));
      if ((Vol >= (4ULL << 20)) && (Vol <= (Len - Off))) {
        *Start = Desc->PhysicalStart + Off;
        *End   = *Start + Vol;
        DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: FAT candidate 0x%lx size 0x%lx (memmap)\n", *Start, Vol));
        FreePool (Map);
        return TRUE;
      }
    }
  }

  FreePool (Map);
  return FALSE;
}

STATIC
VOID
PublishInitrd (
  IN CONST VOID  *Fdt
  )
{
  EFI_STATUS  Status;
  INT32       Chosen;
  CONST VOID  *StartProp;
  CONST VOID  *EndProp;
  INT32       StartLength;
  INT32       EndLength;
  UINT64      Start;
  UINT64      End;
  BOOLEAN     Found;
  EFI_HANDLE  Handle;

  Start = 0;
  End   = 0;
  Found = FALSE;

  //
  // Discovery order: the shim info page, then /chosen, then the FAT scan.
  //


  Chosen = FdtPathOffset (Fdt, "/chosen");
  if (Chosen >= 0) {
    StartProp = FdtGetProp (Fdt, Chosen, "linux,initrd-start", &StartLength);
    EndProp   = FdtGetProp (Fdt, Chosen, "linux,initrd-end", &EndLength);
    if ((StartProp != NULL) && (EndProp != NULL) &&
        ((StartLength == 4) || (StartLength == 8)) && ((EndLength == 4) || (EndLength == 8)))
    {
      Start = ReadCells (StartProp, StartLength / 4);
      End   = ReadCells (EndProp, EndLength / 4);
      if ((End > Start) && ((End - Start) >= (4ULL << 20))) {
        Found = TRUE;
      } else {
        DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: /chosen initrd 0x%lx-0x%lx not usable\n", Start, End));
      }
    } else {
      DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: no initrd in /chosen\n"));
    }
  } else {
    DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: no /chosen\n"));
  }

  if (!Found) {
    if (!ScanForFwVolume (&Start, &End)) {
      DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: no FAT volume in the memory map\n"));
      return;
    }
    Found = TRUE;
  }

  mRamBase     = (UINT8 *)(UINTN)Start;
  mSourceBytes = (UINTN)(End - Start);
  mLogicalBytes = End - Start;
  if ((mSourceBytes >= PACKED_HEADER_SIZE) && (CompareMem (mRamBase, "UNXNFAT1", 8) == 0)) {
    UINT32  ChunkSize = ReadUnaligned32 ((CONST UINT32 *)(mRamBase + 16));
    mLogicalBytes = ReadUnaligned64 ((CONST UINT64 *)(mRamBase + 8));
    mChunkCount = ReadUnaligned32 ((CONST UINT32 *)(mRamBase + 20));
    if ((ChunkSize != PACKED_CHUNK_SIZE) || (mLogicalBytes == 0) ||
        (mLogicalBytes > 1024ULL * 1024 * 1024) || ((mLogicalBytes % RAM_BLOCK_SIZE) != 0) ||
        (mChunkCount != (mLogicalBytes + PACKED_CHUNK_SIZE - 1) / PACKED_CHUNK_SIZE) ||
        ((UINT64)PACKED_HEADER_SIZE + (UINT64)mChunkCount * 8 > mSourceBytes)) {
      DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: invalid packed geometry\n"));
      return;
    }
    Status = gBS->LocateProtocol (&gEfiDecompressProtocolGuid, NULL, (VOID **)&mDecompress);
    if (EFI_ERROR (Status)) {
      DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: decompressor %r\n", Status));
      return;
    }
    mChunkCache = AllocatePool (PACKED_CHUNK_SIZE);
    if (mChunkCache == NULL) {
      return;
    }
    Status = ReadPackedChunk (0);
    if (EFI_ERROR (Status)) {
      DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: first packed chunk %r\n", Status));
      return;
    }
    DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: packed %lu decoded %lu chunks %u\n",
            (UINT64)mSourceBytes, mLogicalBytes, mChunkCount));
  }

  //
  // The bootloader does not always end the initrd on a sector boundary: the
  // nubia NX769J hands over an end address whose low bits are 0x430. Round the
  // published length up instead of refusing the ramdisk; the bytes between the
  // real end and the rounded end are inside the RAM the bootloader reserved for
  // the initrd, and the volume is read-only.
  //
  if ((mLogicalBytes % RAM_BLOCK_SIZE) != 0) {
    UINT64  Rounded = (mLogicalBytes + RAM_BLOCK_SIZE - 1) / RAM_BLOCK_SIZE * RAM_BLOCK_SIZE;
    DEBUG ((DEBUG_WARN, "UNIXNURAMDISK: initrd 0x%lx-0x%lx rounded to 0x%lx bytes\n", Start, End, Rounded));
    mLogicalBytes = Rounded;
  }

  mRamBase                = (UINT8 *)(UINTN)Start;
  mMedia.MediaId          = 1;
  mMedia.RemovableMedia   = FALSE;
  mMedia.MediaPresent     = TRUE;
  mMedia.LogicalPartition = FALSE;
  mMedia.ReadOnly         = TRUE;
  mMedia.WriteCaching     = FALSE;
  mMedia.BlockSize        = RAM_BLOCK_SIZE;
  mMedia.IoAlign          = 1;
  mMedia.LastBlock        = mLogicalBytes / RAM_BLOCK_SIZE - 1;

  Handle = NULL;
  Status = gBS->InstallMultipleProtocolInterfaces (
                  &Handle,
                  &gEfiDevicePathProtocolGuid,
                  &mDevicePath,
                  &gEfiBlockIoProtocolGuid,
                  &mBlockIo,
                  NULL
                  );
  DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: initrd block device 0x%lx size 0x%lx %r\n", Start, End - Start, Status));
}

EFI_STATUS
EFIAPI
UniXNURamDiskDxeEntry (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  )
{
  EFI_HOB_GUID_TYPE  *Hob;
  UINT64             Dtb;

  Hob = GetFirstGuidHob (&mEntryArgHobGuid);
  if (Hob == NULL) {
    DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: no entry argument HOB\n"));
    return EFI_SUCCESS;
  }

  if (GET_GUID_HOB_DATA_SIZE (Hob) < sizeof (UINT64)) {
    return EFI_COMPROMISED_DATA;
  }

  Dtb = ReadUnaligned64 ((CONST UINT64 *)GET_GUID_HOB_DATA (Hob));
  if ((Dtb == 0) || ((Dtb & 3) != 0) || (FdtCheckHeader ((VOID *)(UINTN)Dtb) != 0)) {
    DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: x0 0x%lx is not a device tree\n", Dtb));
    return EFI_SUCCESS;
  }

  DEBUG ((DEBUG_ERROR, "UNIXNURAMDISK: device tree at 0x%lx, %u bytes\n", Dtb, (UINT32)FdtTotalSize ((VOID *)(UINTN)Dtb)));

  PublishInitrd ((VOID *)(UINTN)Dtb);
  return EFI_SUCCESS;
}
