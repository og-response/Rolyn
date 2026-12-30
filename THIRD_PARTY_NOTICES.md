# Third-party notices

The [GNU GPL 3.0](LICENSE) of Rolyn does not cover the material on this page.

## Names and trademarks of other companies

`ios/Rolyn/Resources/BrandRegistry.json` lists names and web addresses of shops, banks and services, so that Rolyn can recognise them in a person's own records. All names and trademarks belong to their owners. Rolyn is not affiliated with these companies, and they do not sponsor or endorse it.

The logos of these companies are not in this repository. See [ios/BRAND_CATALOG.md](ios/BRAND_CATALOG.md).

## Swift packages

| Package | Licence |
|---|---|
| [RevenueCat](https://github.com/RevenueCat/purchases-ios-spm) | MIT |

## Fonts

The fonts in `ios/Rolyn/Resources/Fonts/` are under the SIL Open Font License 1.1. The license text of each font is in the same folder.

| Font | Copyright | License text |
|---|---|---|
| Geologica | 2020 The Geologisk Project Authors | `Geologica-OFL.txt` |
| Golos Text | 2019 The Golos Text Project Authors | `GolosText-OFL.txt` |
| IBM Plex Sans | 2017 IBM Corp., Reserved Font Name "Plex" | `IBMPlexSans-OFL.txt` |
| Inter | 2020 The Inter Project Authors | `Inter-OFL.txt` |
| JetBrains Mono | 2020 The JetBrains Mono Project Authors | `JetBrainsMono-OFL.txt` |
| Manrope | 2018 The Manrope Project Authors | `OFL.txt` |
| Nunito | 2014 The Nunito Project Authors | `Nunito-OFL.txt` |
| Onest | 2021 The Onest Project Authors | `Onest-OFL.txt` |
| Rubik | 2015 The Rubik Project Authors | `Rubik-OFL.txt` |
| Source Serif 4 | 2014 The Source Serif 4 Project Authors | `SourceSerif4-OFL.txt` |

## Unicode data

`ios/Rolyn/Domain/EmojiKeywords.generated.swift` is generated from the Unicode CLDR emoji annotations, Copyright © 2015-2024 Unicode, Inc., under the Unicode License V3. The license text is in `ios/Tools/vendor/cldr-json/LICENSE`.

## ClaudeForFoundationModels

`ios/Vendor/ClaudeForFoundationModels/` is a changed copy of [ClaudeForFoundationModels](https://github.com/anthropics/ClaudeForFoundationModels) 0.2.3, Copyright 2026 Anthropic PBC, under the Apache License 2.0. Its declarations are marked as iOS 27 only. The license text is in the same folder.

## tinyASR

`ios/Vendor/TinyASR.xcframework` is built from [tinyasr](https://github.com/dkaraush/tinyasr) under the Apache License 2.0. Rolyn changes the speech detector and leaves out the language detector, see `ios/Tools/tinyasr/own-speech-detector.patch`. The license text is in `ios/Vendor/TinyASR.xcframework/LICENSE`.

On iOS 18 to 25 the app downloads speech models from the same repository. They are under the Apache License 2.0 too, and were trained mainly on [YODAS v3](https://huggingface.co/datasets/espnet/yodas3) (CC BY 3.0).
