# Sherpa ONNX HarmonyOS 2.0.2

This HAR is built from the upstream `k2-fsa/sherpa-onnx` release tag `v2.0.2`
(tag commit `5d2bd37de78b223a2e8e00e25483d12c5b164299`). The native
HarmonyOS arm64-v8a and x86_64 runtime libraries came from the matching
upstream release archives. Their verified SHA-256 digests are:

- `sherpa-onnx-v2.0.2-ohos-arm64-v8a.tar.bz2`: `87a5996fd9bf541fa9ba454fdcf12199d0016d0fea817db2be65b1ded22482a2`
- `sherpa-onnx-v2.0.2-ohos-x86_64.tar.bz2`: `3b5bf9c62683be201fa708cef627e892aa3f40b7b4f7f7e0cf2e5e2bd0a0b8a5`

The HAR contains the upstream ArkTS/NAPI wrappers and the two device architectures.
On Windows, Git materializes the upstream `include/sherpa-onnx` symlink as a text
pointer. The HAR build therefore used the identical public headers included in
the checksum-verified upstream OHOS runtime archives. No inference code was
modified. The upstream Apache-2.0 license is included beside the HAR.

The optional Paraformer Chinese/English model is downloaded on demand from
`csukuangfj/sherpa-onnx-paraformer-zh-small-2024-03-09`, pinned to revision
`63ddc3cd0f2810b68289a7b3876e62ef5d53d6df`. The app verifies the published
LFS SHA-256 and the pinned `tokens.txt` SHA-256 before enabling offline ASR.
Model weights are not bundled into the application package.
