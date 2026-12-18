#ifndef RAMDISK_DIAG_H_
#define RAMDISK_DIAG_H_
// Experimental runtime-only diagnostics. No hardware or boot policy changes.
#define RAMDISK_DIAG_PROTOCOL_GUID { 0x3f6d8c52, 0x19a4, 0x4ad7, { 0x8b, 0x63, 0xe1, 0x27, 0x51, 0xb0, 0x4c, 0x9a } }
#define RAMDISK_DIAG_SIGNATURE 0x31474452u
#define RAMDISK_DIAG_VERSION   3u
#pragma pack(1)
typedef struct {
  UINT32 Signature; UINT32 Version; UINT32 EntryCalls; UINT32 Stage;
  UINT32 Status; UINT32 HobSize; UINT64 Dtb;
  UINT32 FdtMagic; UINT32 FdtTotal; UINT32 FdtCheck; INT32 Chosen;
  UINT32 StartLength; UINT32 EndLength; UINT32 PropFlags;
  UINT64 StartValue; UINT64 EndValue; UINT32 SourceBytes; UINT32 LogicalBytes; UINT32 LastBlock;
  UINT32 PublishCalls; UINT32 BlockProtocolInstalled; UINT32 BlockInstallStatus; UINT32 DiagInstallStatus;
  UINT32 ReadCalls; UINT32 ReadBad; UINT32 BytesRequested;
  UINT32 ReadSuccess; UINT32 FirstReadLba; UINT32 FirstReadBlocks; UINT32 LastReadLba; UINT32 LastReadBlocks;
  UINT32 RuntimeHead[8];
} RAMDISK_DIAG_DATA;
#pragma pack()
typedef EFI_STATUS (EFIAPI *RAMDISK_DIAG_GET)(OUT RAMDISK_DIAG_DATA *Data);
typedef struct { UINT32 Version; UINT32 StructSize; RAMDISK_DIAG_GET Get; } RAMDISK_DIAG_PROTOCOL;
extern EFI_GUID gRamDiskDiagProtocolGuid;
#endif
