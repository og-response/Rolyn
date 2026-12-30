# Brand catalog

Only public merchant names and aliases enter the catalog. Never add statement
rows, account identifiers, operation counts, or a shop only one person uses.

- `Resources/BrandRegistry.json`: 162 brands with a name, a domain and the
  aliases that bank descriptions use. Matching runs on the device.
- `Resources/BrandLogos/`: optional logos as PNG files named `BrandLogo-<key>.png`,
  where the key is `assetKey` of the brand. Git ignores them, because they belong to
  other companies. A brand without a file shows the category icon.
- Ambiguous local storefronts and personal recipients use category icons.

`Data/RemoteLogoProvider.swift` can ask a logo server for other shops. The server
is not part of this repository: without `LOGO_SERVER_HOST` and
`LOGO_SERVER_ANON_KEY` in `ios/.env.local` the lookup is off.
