/**
  DO NOT EDIT
  FILE auto-generated
  Module name:
    AutoGen.h
  Abstract:       Auto-generated AutoGen.h for building module or library.
**/

#ifndef _AUTOGENH_29B950CF_586D_49EA_9D71_F88645CCDAF6
#define _AUTOGENH_29B950CF_586D_49EA_9D71_F88645CCDAF6

#ifdef __cplusplus
extern "C" {
#endif

#include <PiDxe.h>
#include <Library/PcdLib.h>

extern GUID  gEfiCallerIdGuid;
extern GUID  gEdkiiDscPlatformGuid;
extern CHAR8 *gEfiCallerBaseName;

#define EFI_CALLER_ID_GUID \
  {0x29B950CF, 0x586D, 0x49EA, {0x9D, 0x71, 0xF8, 0x86, 0x45, 0xCC, 0xDA, 0xF6}}
#define EDKII_DSC_PLATFORM_GUID \
  {0x1C1F7C2E, 0x7A84, 0x4F7B, {0x9C, 0x55, 0x2B, 0x7E, 0x4C, 0x0F, 0x5A, 0x31}}
#define STACK_COOKIE_VALUE 0x5A44F14AAD036A31ULL

// Guids
extern EFI_GUID gEfiGlobalVariableGuid;
extern EFI_GUID gUniXNUPkgTokenSpaceGuid;
extern EFI_GUID gEfiMdePkgTokenSpaceGuid;
extern EFI_GUID gEfiVTUTF8Guid;
extern EFI_GUID gEfiVT100Guid;
extern EFI_GUID gEfiVT100PlusGuid;
extern EFI_GUID gEfiPcAnsiGuid;
extern EFI_GUID gEfiUartDevicePathGuid;
extern EFI_GUID gEfiSasDevicePathGuid;
extern EFI_GUID gEfiVirtualDiskGuid;
extern EFI_GUID gEfiVirtualCdGuid;
extern EFI_GUID gEfiPersistentVirtualDiskGuid;
extern EFI_GUID gEfiPersistentVirtualCdGuid;
extern EFI_GUID gEfiEventReadyToBootGuid;
extern EFI_GUID gEfiEventAfterReadyToBootGuid;
extern EFI_GUID gEfiEventLegacyBootGuid;
extern EFI_GUID gEfiAcpi20TableGuid;
extern EFI_GUID gEfiAcpi10TableGuid;

// Protocols
extern EFI_GUID gEfiFirmwareVolume2ProtocolGuid;
extern EFI_GUID gEfiLoadedImageProtocolGuid;
extern EFI_GUID gEfiDevicePathProtocolGuid;
extern EFI_GUID gEfiDebugPortProtocolGuid;
extern EFI_GUID gEfiDriverBindingProtocolGuid;
extern EFI_GUID gEfiSimpleTextOutProtocolGuid;
extern EFI_GUID gEfiGraphicsOutputProtocolGuid;
extern EFI_GUID gEfiHiiFontProtocolGuid;
extern EFI_GUID gEfiSimpleFileSystemProtocolGuid;
extern EFI_GUID gEfiComponentNameProtocolGuid;
extern EFI_GUID gEfiComponentName2ProtocolGuid;
extern EFI_GUID gEfiDriverConfigurationProtocolGuid;
extern EFI_GUID gEfiDriverConfiguration2ProtocolGuid;
extern EFI_GUID gEfiDriverDiagnosticsProtocolGuid;
extern EFI_GUID gEfiDriverDiagnostics2ProtocolGuid;

// Definition of SkuId Array
extern UINT64 _gPcd_SkuId_Array[];

// Definition of PCDs used in this module

#define _PCD_TOKEN_PcdUniXNUApplicationFile  0U
#define _PCD_VALUE_PcdUniXNUApplicationFile  (VOID *)_gPcd_FixedAtBuild_PcdUniXNUApplicationFile
extern const UINT8 _gPcd_FixedAtBuild_PcdUniXNUApplicationFile[16];
#define _PCD_GET_MODE_PTR_PcdUniXNUApplicationFile  (VOID *)_gPcd_FixedAtBuild_PcdUniXNUApplicationFile
#define _PCD_SIZE_PcdUniXNUApplicationFile 16
#define _PCD_GET_MODE_SIZE_PcdUniXNUApplicationFile  _PCD_SIZE_PcdUniXNUApplicationFile 
//#define _PCD_SET_MODE_PTR_PcdUniXNUApplicationFile  ASSERT(FALSE)  // It is not allowed to set value for a FIXED_AT_BUILD PCD

// Definition of PCDs used in libraries is in AutoGen.c


EFI_STATUS
EFIAPI
UniXNUDxeEntry (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  );





#ifdef __cplusplus
}
#endif

#endif
