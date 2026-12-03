# Remote Dev Terminal for HarmonyOS

This is the native HarmonyOS Stage/ArkTS client, separate from the Android Gradle application. It targets phones and tablets. The current toolchain uses SDK package 26.0.1.130 (API 26.0.1), targets API 26.0.1, and retains API 26.0.0 (HarmonyOS 7.0) as its compatible floor.

## Toolchain

Install DevEco Studio 26.0.1.450 and its HarmonyOS SDK from the Huawei Developer Download Center. Do not substitute third-party SDK mirrors.

## Build a developer HAP

From this directory, set `DEVECO_STUDIO_HOME` to the DevEco Studio installation directory. `DEVECO_SDK_HOME` must point to its `sdk` directory, one level above `sdk\default`:

```powershell
$env:DEVECO_STUDIO_HOME = 'C:\Huawei\DevEco Studio'
$env:DEVECO_SDK_HOME = Join-Path $env:DEVECO_STUDIO_HOME 'sdk'
$env:Path = "$env:DEVECO_STUDIO_HOME\tools\ohpm\bin;$env:Path"
ohpm install
& "$env:DEVECO_STUDIO_HOME\tools\hvigor\bin\hvigorw.bat" assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon
```

The build output is under `entry/build/default/outputs/default/`. Without a local DevEco signing profile, the CLI emits `entry-default-unsigned.hap`; configure debug signing locally in DevEco Studio to produce an installable test HAP. Keep certificates and passwords out of source control. AppGallery publishing and production signing are not part of this project.

## Device support

The entry module declares `phone` and `tablet` device types. Responsive layouts and session-preserving workspace behavior are implemented by the corresponding features documented in the parity matrix.
