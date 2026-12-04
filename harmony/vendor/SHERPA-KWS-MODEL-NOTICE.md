# Sherpa ONNX Keyword Spotting Model Notice

The bundled Chinese keyword spotting files under `entry/src/main/resources/rawfile/sherpa_kws/`
are the int8 Zipformer WenetSpeech model released for Sherpa ONNX. The model is trained
on the WenetSpeech L subset; its published ModelScope card declares Apache License 2.0.

Upstream model: `pkufool/sherpa-onnx-kws-zipformer-wenetspeech-3.3M-2024-01-01`

- ModelScope: <https://www.modelscope.cn/models/pkufool/sherpa-onnx-kws-zipformer-wenetspeech-3.3M-2024-01-01>
- Sherpa ONNX model documentation: <https://github.com/k2-fsa/sherpa/blob/master/docs/source/onnx/kws/pretrained_models/index.rst>
- Training code: <https://github.com/k2-fsa/icefall/tree/master/egs/wenetspeech/KWS>
- WenetSpeech dataset: <https://wenet-e2e.github.io/WenetSpeech/>

The published model card identifies Apache License 2.0 for the model. WenetSpeech is the
training-data source; its dataset terms are separate from the model's published license.
No training audio is included in this application.

The bundled int8 files were copied from the official Sherpa ONNX release archive:
<https://github.com/k2-fsa/sherpa-onnx/releases/download/kws-models/sherpa-onnx-kws-zipformer-wenetspeech-3.3M-2024-01-01.tar.bz2>

| File | Size (bytes) | SHA-256 |
| --- | ---: | --- |
| `encoder.onnx` | 4,777,666 | `DD784973FC9D2FABB3B800D6DCD20FC3B0CA84F8E2415AFE54B032878E447F4D` |
| `decoder.onnx` | 181,069 | `ED83454004D5BD16D831EAF00ADCD181ED7734886AAB6EF440F3FFA5AA3CFE3B` |
| `joiner.onnx` | 65,242 | `F79760052B87239E325F0567C752AD3130B30D92EFFB847D4307743C20C59A24` |
| `tokens.txt` | 1,627 | `72316508D9119696145ABC6F1F8CDC46287535C34E5CE7E595F845CB1499CF2E` |

The application-specific `keywords.txt` configures the built-in wake phrase 贾维斯 and is
not part of the upstream model.
