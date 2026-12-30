# Release to TestFlight

You need a paid Apple Developer account. CloudKit sharing also needs the production CloudKit schema, see [SHARING.md](SHARING.md).

## Before the first build

1. Set `APP_BUNDLE_ID` and `DEVELOPMENT_TEAM` in `ios/.env.local` and sign in to Xcode with that team.
2. In App Store Connect, create the iOS app record with your bundle ID. Accept agreements and complete required beta app information, including contact details and a short test description.
3. Enable the app's App Groups, iCloud/CloudKit container `iCloud.<APP_BUNDLE_ID>`, Push Notifications and App Attest capabilities in the Apple Developer account. Confirm `group.<APP_BUNDLE_ID>` exists and is assigned to the app and widget IDs. Refresh profiles after the capabilities are active. Ask uses production App Attest and requires a matching Anthropic app integration; see [ASK.md](ASK.md).
4. On the Mac, install Xcode with the iOS 27 SDK and run `ios/Tools/install-xcodegen.sh`. Add `REVENUECAT_API_KEY` to `ios/.env.local` (the App Store key, `appl_...`; without it purchases stay off). Git ignores this file; keep private keys and service credentials out of git.
5. Complete the CloudKit development schema preparation and production deployment steps in [SHARING.md](SHARING.md). TestFlight runs against the production CloudKit environment.

## Publish a beta

Builds are made and uploaded from a Mac. For a new version, first change `MARKETING_VERSION` in `ios/project.yml`. From the root of the repository:

1. Generate the project and run the tests:

   ```sh
   ios/Tools/generate-project.sh
   xcodebuild test -project ios/Rolyn.xcodeproj -scheme Rolyn \
     -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
   ```

2. Export the Production CloudKit schema. The upload stops if it lacks a record type or field that sharing needs. The first time, run `xcrun cktool save-token --type management`; it opens CloudKit Console, where you create the token:

   ```sh
   xcrun cktool export-schema --team-id <TEAM_ID> \
     --container-id iCloud.<APP_BUNDLE_ID> \
     --environment production --output-file ~/rolyn-production.ckdb
   ```

3. Build, sign and upload:

   ```sh
   ROLYN_PRODUCTION_SCHEMA=~/rolyn-production.ckdb ios/Tools/release-testflight.sh upload
   ```

The script signs with the account in Xcode, or with an App Store Connect API key; [SHARING.md](SHARING.md) lists the variables. Wait for Apple to finish processing the build in App Store Connect, then complete beta app information and beta review if Apple requests it.

In App Store Connect → **TestFlight**:

1. Create an **Internal Testing** group (up to 100 App Store Connect users) or an **External Testing** group (up to 10,000 invited testers; the first build requires Beta App Review).
2. Add the processed build to that group and enable automatic distribution if desired.
3. For a shareable public link, open the external group, enable **Public Link**, set tester criteria/capacity, and copy the link Apple generates. Share that URL with testers. There is no stable public invite URL until the group is enabled in App Store Connect.

Testers install Apple's **TestFlight** app, open the invitation link on their iPhone or iPad, tap **Accept**, then **Install**. They can send feedback from TestFlight. Keep the link private if the build contains unreleased functionality.
