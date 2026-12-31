<p align="center">
  <img src="docs/assets/icon.png" width="96" height="96" alt="Rolyn app icon" />
</p>

<h1 align="center">Rolyn</h1>

<p align="center">
  <img src="docs/assets/hero.png" width="620" alt="Two iPhones with Rolyn: Home in light, Plan in dark" />
</p>

Rolyn is an open-source finance app for iPhone, iPad and Mac. It shows how much you can spend until payday, and your data stays on your device and in your own iCloud. [Get Rolyn](https://rolyn.ostinos.com)

## App preview

<p align="center">
  <img src="docs/assets/1.png" height="300" alt="Home" />
  <img src="docs/assets/2.png" height="300" alt="Plan" />
  <img src="docs/assets/3.png" height="300" alt="Statistics" />
  <img src="docs/assets/4.png" height="300" alt="New operation" />
</p>
<p align="center">
  <img src="docs/assets/5.png" height="300" alt="Olyn, the assistant" />
  <img src="docs/assets/6.png" height="300" alt="Operations" />
  <img src="docs/assets/7.png" height="300" alt="Goals" />
</p>

## Why you'll love Rolyn

- Home opens with what is free to spend until payday, after the payments still to come.
- An expense takes seconds: type it, say it, scan the receipt, or let Shortcuts log Apple Pay and bank messages.
- One screen plans the month: budgets that can carry money over, subscriptions, goals and a loan calculator.
- Ask Olyn, the assistant, what you spent on food this month. It answers on your device, or through your own API key for Claude, OpenAI, Gemini, OpenRouter or a server at home.
- Share a workspace and run a budget together through iCloud.
- Keep accounts in different currencies. Totals use the daily rates of the National Bank of Poland.
- Nine widgets, a button in Control Center and a menu bar item on the Mac.
- Light and dark, six themes, eleven fonts and four app icons.
- Import CSV, Excel, JSON, OFX and QIF. Export to CSV, PDF or an encrypted file.
- Face ID keeps the app closed to others.

## Free and Pro

The free version covers 2 workspaces, 5 accounts, 2 recurring payments, 3 card rules, 5 receipt scans, 5 voice entries and statistics for the last 30 days. Pro removes these limits; unlimited voice needs the monthly or yearly plan.

All the code is here, Pro included. A build of your own has no purchases, so it keeps the free limits.

## Privacy

There is no Rolyn account, no bank login and no ads. Your records stay on your device and in your own iCloud. This is all that Rolyn asks the network for:

- Daily exchange rates. The request has only currency codes and dates.
- The logo of a shop, by its name, when the app has none. You can turn this off.
- A speech model from GitHub, once, if you use voice on iOS 18 to 25. What you say is recognised on the device.
- An answer from the AI service you connected with your own key. It gets your question and the figures it needs.
- Your purchase of Rolyn Pro. RevenueCat checks it under the ID that iCloud gives you in this app, without your name or email.

[ios/ASK.md](ios/ASK.md) describes the assistant and [ios/SHARING.md](ios/SHARING.md) the shared workspaces.

## How to build

You need a Mac with Apple silicon, Xcode and the iOS 27 SDK. The app runs on iOS 18, macOS 15 and later; AI answers and bank messages need iOS 27, invite links need iOS 26.

```sh
git clone https://github.com/og-response/Rolyn.git
cd Rolyn
ios/Tools/install-xcodegen.sh        # downloads XcodeGen into ios/build
cp ios/.env.example ios/.env.local   # your team and bundle ID, needed only for a real device
ios/Tools/generate-project.sh
open ios/Rolyn.xcodeproj
```

Choose the **Rolyn** scheme and a simulator. To see the app with invented data, add `--demo-data` to the launch arguments of the scheme.

| Folder | What is in it |
| --- | --- |
| `ios/Rolyn/Domain` | Money, periods, budgets, forecasts and import, without UI |
| `ios/Rolyn/Data` | The store, iCloud sharing, exchange rates, voice and receipts |
| `ios/Rolyn/Features` | One folder per screen |
| `ios/Rolyn/DesignSystem` | Colours, type and shared controls |
| `ios/RolynWidget`, `ios/RolynMenuBar` | Widgets and the Mac menu bar item |
| `ios/Vendor` | Libraries kept in the repository |
| `ios/RolynTests`, `ios/RolynUITests` | Unit and UI tests |

The first commits are a map of the code: each adds one part with its tests. `git log --reverse --oneline` lists them.

A build of your own differs from the App Store one in two things: it has no brand logos, and the ready-made shortcuts need your bundle ID. [ios/BRAND_CATALOG.md](ios/BRAND_CATALOG.md) says why.

## How to help

- Found a bug or have an idea? Open an [issue](https://github.com/og-response/Rolyn/issues).
- Want to change something? Read [CONTRIBUTING.md](CONTRIBUTING.md) and open a pull request.
- Found a security problem? Report it [privately](SECURITY.md).

## Licence

Rolyn is released under the [GNU GPL 3.0](LICENSE). Fonts, Unicode data and the names of other companies have their own terms, see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
