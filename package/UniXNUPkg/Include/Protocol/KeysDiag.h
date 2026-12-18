#ifndef KEYS_DIAG_H_
#define KEYS_DIAG_H_

#include <Uefi.h>

// Experimental bring-up diagnostics shared by KeysDxe and the UniXNU Ui.
#define KEYS_DIAG_PROTOCOL_GUID \
  { 0x7e4b2d91, 0x5a3c, 0x4b8e, { 0x9f, 0x21, 0x3c, 0x6d, 0xe0, 0x14, 0x8a, 0x77 } }
#define KEYS_DIAG_VERSION 3u
#define KEYS_DIAG_SIGNATURE 0x4b534447u

extern EFI_GUID gKeysDiagProtocolGuid;

typedef struct {
  UINT32 Signature;
  UINT32 Version;
  UINT32 Tick;
  UINT32 PollCount;
  UINT32 ErrorCount;
  UINT32 WaitSignalCount;
  UINT32 ReadCalls;
  UINT32 ReadSuccess;
  UINT32 ArbVersion;
  UINT32 ApidCount;
  UINT32 ApidGpio6;
  UINT32 ApidGpio7;
  UINT32 ApidPon;
  UINT32 RawGpio6;
  UINT32 RawGpio7;
  UINT32 RawPon;
  UINT32 RawGpio6Sts1;
  UINT32 RawGpio7Sts1;
  UINT32 StatusGpio6;
  UINT32 StatusGpio7;
  UINT32 StatusPon;
  UINT32 MapGpio6;
  UINT32 MapGpio7;
  UINT32 MapPon;
  UINT32 OwnerGpio6;
  UINT32 OwnerGpio7;
  UINT32 OwnerPon;
  UINT32 ModeBefore6;
  UINT32 ModeAfter6;
  UINT32 Pull6;
  UINT32 En6;
  UINT32 ModeBefore7;
  UINT32 ModeAfter7;
  UINT32 Pull7;
  UINT32 En7;
  UINT32 QueueHead;
  UINT32 QueueTail;
  UINT64 TimerCreateStatus;
  UINT64 TimerSetStatus;
  UINT64 ProtocolInstallStatus;
  UINT64 DiagInstallStatus;
} KEYS_DIAG_DATA;

typedef EFI_STATUS (EFIAPI *KEYS_DIAG_GET)(OUT KEYS_DIAG_DATA *Data);

typedef struct {
  UINT32 Version;
  UINT32 StructSize;
  KEYS_DIAG_GET Get;
} KEYS_DIAG_PROTOCOL;

#endif
