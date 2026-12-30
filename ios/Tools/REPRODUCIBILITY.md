# Reproducible release inputs

## Unicode CLDR emoji annotations

The keyword table is generated from the CLDR emoji annotations for the European
national languages (`LOCALES` in `build_emoji_keywords.py`; 37 locales). Each
source file is pinned in `cldr-source.lock.json` by `unicode-org/cldr-json`
commit plus a per-file SHA-256. The files are not in git:
`fetch-cldr-sources.py` downloads them to `Tools/vendor/cldr-json/` and rejects a
file with another hash; the generated artifact is pinned by SHA-256 too. The generator reads
only the local, verified files and never follows a mutable network URL — every
locale in `LOCALES` must have a hashed file in `localeFiles`.
Multi-word CLDR phrases are dropped (a category name is matched word by word).

The generated table is redistributed under the Unicode License v3
(`Unicode-3.0`); its verbatim text is kept at
`Tools/vendor/cldr-json/LICENSE` and hashed in the lock file. Keep that file
whenever the data is updated.

```sh
python3 Tools/fetch-cldr-sources.py                   # download the pinned files
python3 Tools/build_emoji_keywords.py                 # regenerate
python3 Tools/build_emoji_keywords.py --verify-existing  # offline check
```

After a regeneration, update `generatedArtifact.sha256` in the lock to the new
file hash. To add a locale or bump the CLDR source, set `revision` and each
`localeFiles` entry's `sha256`, add the locale to `LOCALES`, download, then
regenerate.
