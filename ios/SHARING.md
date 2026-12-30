# Shared workspaces

This implementation adds CloudKit zone sharing to the iOS application. Creation is enabled in signed builds when CloudKit is enabled (`WorkspaceSharingService.isEnabled`). No invitations are sent by the application automatically: the owner prepares a workspace, then uses Apple's sharing controller to select recipients. Public access is disabled; the controller offers read/write access to invited participants. Sharing is currently iOS-to-iOS.

## User flow

Open Settings → Workspaces → Create shared workspace, save its name, then prepare the invitation and choose recipients in Apple's sharing controller. An existing personal workspace can also be shared. Opening a workspace row switches to it; Edit and Invite & manage are separate actions. Owner/member labels and accepted/pending participant counts reflect the CloudKit share rather than treating preparation as acceptance.

Invitation callbacks enter a protected, persistent queue. Acceptance is serialized; failures survive app termination and offer retry or dismissal. The app selects an invited workspace only after its workspace and account records have arrived. Reopening an accepted link retries synchronization without accepting it again. Already accepted spaces are discovered on another device even when its local sharing list is empty. An iCloud sign-in error explains how to enable access.

## Persistence and delivery

- Personal data retains the existing SwiftData private CloudKit store.
- `WorkspaceStoreRouter` implements the screen-facing store protocols and excludes archived personal workspaces. Each shared workspace uses a separate local SwiftData container with CloudKit mirroring disabled.
- `SharedSyncRecord` is the durable journal/outbox. Domain changes and journal changes use the same `ModelContext.save()`, with autosave disabled and rollback on errors. Receipts acknowledge only the version actually sent. Identity consists of database/zone owner, workspace zone, entity kind, and UUID.
- `WorkspaceSyncService` maintains separate private/shared `CKSyncEngine` instances. Serialized engine state is stored separately from the authoritative journal. Failed application of a fetched batch prevents cursor persistence and triggers replay. Fetch scopes exclude SwiftData's own mirror zone.
- Whole records merge by logical revision and stable device ID. A tombstone always wins over an edit, regardless of revision. Records cannot be resurrected with the same UUID. Independent operation UUIDs union naturally. Tombstones are retained without garbage collection.
- Cloud records use type `RolynSharedEntityV1`: `schemaVersion` (Int64, currently 1) and `envelope` (Asset containing the Codable envelope and entity payload). Versioned assets carry embedded category/account/subscription images too. Unknown versions fail closed.
- Incoming records rebuild the financial projection and daily summaries transactionally. Partial pages retain records in the journal until required account/category references arrive. Cache invalidation increments `AppDependencies.dataRevision`, clears cached Home/widget data and reloads widget timelines.
- Recurring generation and persisted daily summaries use a Gregorian calendar with the workspace's fixed time zone. Recurring operation IDs are derived from the rule and scheduled date. Import and queued expense IDs are stable across retries; imported identifiers are namespaced to the workspace.
- Savings goals, their contributions and quick expenses are shared as the kinds `Goal`, `GoalEntry` and `QuickTemplate`. An app version without them shows "Update Rolyn to open this shared workspace.", so everyone in the workspace needs the same build before using them. Category groups, budget rollover and the received amount of a transfer between currencies travel inside the existing kinds, and an older version drops them when it saves the same record. An older version shows a balance adjustment as a transfer within one account.
- Manual subscriptions formerly in UserDefaults migrate once to the default personal workspace. Thereafter they use the same store routing and journal as other shared entities. The original defaults remain available as a migration fallback.

Automatic scheduling is owned by iOS. Foreground activation and relevant remote notifications also request synchronization explicitly. “Changes waiting to sync” means saved locally, not delivered. See Apple's [automatic synchronization](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/configuration/automaticallysync) and [sharing overview](https://developer.apple.com/documentation/cloudkit/sharing-cloudkit-data-with-other-icloud-users).

## Migration and recovery

The first preparation validates the remapped graph before writing a `SharedMigrationRecord` with a full pre-sharing snapshot into the personal mirrored store. Invalid references and transfers outside the selected workspace reject preparation without locking the source. The marker freezes the source graph and removes it from working queries. A stable zone and deterministic remapping make preparation resumable. Global categories are copied into the shared space; category references are remapped. Only referenced merchants and applicable categorization rules are copied.

The destination remains hidden during preparation. After the outbox drains, the service independently fetches every uploaded record and compares its canonical payload to the snapshot. This checks counts, account opening balances, transactions and references before exposing the invitation. The original graph remains archived. The ready marker propagates to the owner's other updated devices. Recovery creates a new personal copy with new IDs; it does not overwrite shared data.

Update **all of the owner's devices**, let their personal changes finish syncing, and avoid editing on another device during the initial transfer. Older binaries cannot honor migration markers. An offline second device can only learn about a migration after connecting: late changes in the old personal graph are retained in that archive. When the current archive differs from the initial snapshot, Recovery offers Restore latest original as a personal copy. This creates new IDs and preserves shared edits. Cross-workspace transfers or invalid references reject recovery before inserting data.

On detected access loss, account mismatch, or explicit leave/delete, shared stores are locked and removed from routing. Pending edits are preserved in protected recovery JSON before clearing the local projection. The recovery screen exports those envelopes for manual recovery; it does not silently re-upload them. Signing out or changing accounts hides cached shared data using Apple's local ubiquity identity token even before a network check. An offline phone learns about a remote revocation only after reconnection.

Only an owner deletes the private zone for everyone. A participant leaves by deleting their shared-database share reference. Global erase is blocked while any active shared space exists. After explicit leave/delete of all spaces, global erase also removes local recovery archives. Restore/import targets the selected space through the router and cannot perform an owner's zone deletion.

## Apple configuration before TestFlight

The container is `iCloud.<APP_BUNDLE_ID>` and the app group is `group.<APP_BUNDLE_ID>`; create both in your own Apple Developer account. The project includes `CKSharingSupported`, the `remote-notification` background mode, and the push entitlement. Regenerate the project with `bash ios/Tools/generate-project.sh` if needed.

1. Verify CloudKit and Push Notifications capabilities in the app's signing profile. Distribution signing must use the production APNs environment; do not distribute an unsigned simulator product.
2. Exercise the signed DEBUG build against the CloudKit development environment to create the explicit record type/fields above, the zone-wide CKShare with its `timeZone` string, and the private SwiftData schema additions (`SharedMigrationRecord`, `SubscriptionRecord`, `GoalRecord`, `GoalEntryRecord`, `QuickTemplateRecord`, and the new fields of `CategoryRecord`, `BudgetRecord` and `TransactionRecord`). Do not deploy `SharedSyncRecord`: it exists only in local stores.
3. Inspect and deploy the required development schema changes to production in CloudKit Console before testing TestFlight, which uses the production environment. Do not reset existing production data or the personal SwiftData zone.
4. Install the same new TestFlight build on both physical iPhones, signed into different Apple IDs with iCloud enabled. Install the updated build on the owner's other devices before the initial migration.

No CloudKit schema deployment, TestFlight upload, or actual invitation is performed by the source changes or unit tests.

## Validation

`WorkspaceSharingTests` exercises durable reopen/outbox behavior, stale acknowledgements, independent offline edits, deletion conflicts, deterministic recurrence/import, namespace/reference remapping, migration archive locks/recovery, invalid batches, partial delivery, subscription/image propagation, canonical migration verification, shared time-zone summaries and concurrent bootstrap. The tests use independent local SwiftData stores; they do **not** emulate CloudKit servers or prove that sharing entitlements and invitation lifecycle work.

Run with Xcode's Rolyn scheme against an available iOS Simulator, for example:

```sh
xcodebuild test -project ios/Rolyn.xcodeproj -scheme Rolyn \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO -only-testing:RolynTests/WorkspaceSharingTests
```

Simulators cannot exchange data through CloudKit. After a change to sharing, check these on two iPhones with different Apple IDs:

- Invitation, cold/warm acceptance, reopening an accepted link, and no exposure of another personal workspace.
- Add/edit/delete both ways, including simultaneous offline edits, delete-vs-edit, different arrival order, app termination and retry during both migration and delivery.
- Matching shared operation IDs, balances and daily summaries after exchange; recurrence, repeated import and images without duplicates.
- Home, statistics, budgets, calendar, subscriptions and widgets refresh without restarting the app.
- Owner revocation/deletion; participant leave; iCloud sign-out/account switch; network loss and quota errors; unsent recovery survives loss of access.
- Participant global erase/backup import cannot delete the owner's workspace; owner recovery creates a separate personal copy.

The full journal is rebuilt after every fetched batch, so measure large histories too.

## Release tooling

`Tools/release-testflight.sh archive` regenerates the project and creates a signed Release archive, including the widget, in `ios/build/TestFlight`. `Tools/release-testflight.sh upload` additionally validates a production schema export and uploads through Xcode with the CloudKit **Production** environment. Set `ROLYN_PRODUCTION_SCHEMA` to the fresh `cktool export-schema --environment production` output. Optional `ROLYN_BUILD_NUMBER` and `ROLYN_RELEASE_DIR` select the build identifier and artifact directory. Xcode manages the final upload build number to avoid reuse.

Authentication uses the account already configured in Xcode, or `APP_STORE_CONNECT_KEY_PATH`, `APP_STORE_CONNECT_KEY_ID` and `APP_STORE_CONNECT_ISSUER_ID`. Keep the private key outside the repository. The script never prints it. Upload success means Apple accepted the upload, not that processing or external beta review has finished.

To initialize every personal model field and the explicit shared record schema, launch a **signed DEBUG** application with `--prepare-cloudkit-schema`. This opens a dedicated preparation screen instead of the normal app, uses Apple's `initializeCloudKitSchema`, and creates/removes a temporary schema probe zone without sending invitations. The normal local data store is not opened. This path is excluded from Release builds. Export and review the resulting development schema, deploy it in CloudKit Console, and verify a fresh production export with `Tools/verify-cloudkit-schema.py` before upload. The check never resets or modifies either environment.

In an exported schema, Core Data binary fields may appear as BYTES with an ASSET companion (`*_ckAsset`). The validator accepts that for the two mirrored binary fields and requires a direct ASSET for the shared envelope.
