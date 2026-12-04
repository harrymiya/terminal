# Native SSH dependencies

The HarmonyOS SSH bridge links static OpenSSL and libssh2 libraries for both
`arm64-v8a` and `x86_64`. The source archives in `dist/` are pinned so builds do
not fetch changing dependency versions.

| Package | Version | SHA-256 | License / source |
| --- | --- | --- | --- |
| OpenSSL | 3.5.10 | `809C73022DFBDA5DC7C6C6908CB838D59CBBACE61C02F4E6B5CBF0B3C456CA03` | Apache-2.0; [OpenSSL release](https://github.com/openssl/openssl/releases/tag/openssl-3.5.10) |
| libssh2 | 1.11.1 | `D9EC76CBE34DB98EEC3539FE2C899D26B0C837CB3EB466A56B0F109CABF658F7` | BSD-style; [libssh2 releases](https://github.com/libssh2/libssh2/releases) |

The OpenSSL build on Windows also needs these build-time-only Perl modules. They
are extracted under the CMake build directory and are not linked into or shipped
inside the application:

| Perl distribution | Version | SHA-256 | License / source |
| --- | --- | --- | --- |
| Locale-Maketext-Simple | 0.21 | `B009FF51F4FB108D19961A523E99B4373CCF958D37CA35BF1583215908DCA9A9` | Perl; [MetaCPAN](https://metacpan.org/release/Locale-Maketext-Simple-0.21) |
| Locale-Maketext | 1.33 | `6CEFC5D38907CDDFE50A4939176FD36567596CDE0AA4D499B97A8B57FCD93995` | Perl; [MetaCPAN](https://metacpan.org/release/Locale-Maketext-1.33) |
| ExtUtils-MakeMaker | 7.70 | `F108BD46420D2F00D242825F865B0F68851084924924F92261D684C49E3E7A74` | Perl; [MetaCPAN](https://metacpan.org/release/BINGOS/ExtUtils-MakeMaker-7.70) |

The Windows build expects DevEco's HarmonyOS SDK, Git for Windows (Perl, `sh`,
and `cygpath`), and GNU Make 4.4 or newer on `PATH`. OpenSSL's upstream
`configdata.pm` imports `Pod::Usage` only for its interactive command-line help;
the CMake configure step removes that help-only import from the extracted build
template because Git for Windows' Perl omits that optional module. The app does
not use or ship this Perl environment.

The OpenSSL and libssh2 license texts are also included in the app's
`resources/rawfile/licenses/` directory.
