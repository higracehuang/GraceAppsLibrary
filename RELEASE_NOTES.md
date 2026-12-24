# GAL Release Notes

Release notes for GraceAppsLibrary, newest first. One section per release,
each change listed with the feature name first.

## 1.44.6 — Dec 24, 2026

- Subscription: `UniversalSubscriptionSection` no longer presents a default RevenueCat `CustomerCenterView` or shows a Manage button on its own; the Manage button now appears only when the app passes a `manageAction`.

### Migration

Apps that relied on the default Manage button must now pass `manageAction` to `UniversalSubscriptionSection` (for example, presenting their own customer center) to keep subscription management available.

## 1.44.5 — Dec 18, 2026

- AdMob: New canonical SKAdNetworkItems list with a `sync_skadnetwork.py` script to sync it into an app's Info.plist, and `GALValidatorPlugin` now fails the build when required SKAdNetwork identifiers are missing.
- AdMob: An in-flight preload is now checked before pacing, so a duplicate preload request is skipped without evaluating pacing or starting another load.
- UX Flow: Delayed `requestActions(_:after:)` no longer fires `onRequest` hooks a second time when the delayed flow runs.
- Validator: `GALValidatorPlugin` now requires an executable `ci_scripts/ci_post_clone.sh` that sets `IDESkipPackagePluginFingerprintValidatation`, so Xcode Cloud can run the plugin.

## 1.44.4 — Dec 17, 2026

- iCloud: `CloudKitSyncSectionView` and `iCloudSyncView` now accept an optional `onClearAllData` handler, shown in DEBUG builds only as a destructive Clear All App Data button with confirmation.
- Validator: When Fastlane store sync is configured without an export script, build-time validation now requires `fastlane/metadata/` to exist.
- Fastlane: Reusable sync-appstore and sync-iaps workflows now use Ruby 3.4.

## 1.44.3 — Dec 14, 2026

- Localization: `LocalizedStringKey.localized` now formats interpolated arguments, including formatted values and nested localized keys, into the localized string instead of returning the raw format template.

## 1.44.2 — Dec 12, 2026

- AdMob: Ads now preload just in time instead of eagerly at launch, on foreground, or after dismissal, and rewarded ads load on demand, to improve show rate and avoid wasted requests; preloads also respect the safety debounce, trigger cooldown, and first-run exemption.
- AdMob: New declarative `preloadPoint(_:when:)` and `UXAction.adPoint` APIs, with `requestActions(_:after:)` firing preload hooks before its delay and completion flows skipping ad preload when a review prompt is eligible.
- Validator: `GALValidatorPlugin` now rejects eager ad preload calls and preloads in launch, foreground, scenePhase, `.onAppear`, or `.task`, and requires a display point and a preload mechanism when `UniversalAdCoordinator` is configured.

### Migration

`preloadJIT`, `preloadAll`, `refreshAllRegisteredTriggers`, `loadAd`, `preloadAllRewardedIfNeeded`, and `loadRewardedAd` in UniversalAdCoordinator.swift are internal now. Preload interstitials with `UniversalAdCoordinator.shared.preloadPoint(_:when:)` at a user-committed action, or use `UXAction.adPoint` with `requestCompletionFlow` / `requestActions(_:after:)`; load rewarded ads on demand via `watchRewardedAd(for:onUnlocked:)`.

## 1.44.0 — Dec 11, 2026

- Export: Added shared CSV and PDF export helpers (`GraceCSVExporter`, `GracePDFDocumentRenderer`, `GraceExportFormatters`), table report rendering, `GraceExportView`, `GraceNavigationSheetContainer`, export sheet modifier, and settings link.
- Ads: Added rewarded timed-pass orchestration, `GraceRewardedUnlockPrompt` UI, `-MockAdUnavailable` debug flag, and `MockRewardedAdViewController` completion fix.
- Testing & Validator: Added centralized test speed helpers, `GraceUITestCase`, and `GALValidatorPlugin` test checks.

## 1.43.0 — Dec 10, 2026

- Release Notes: Support live localized SwiftUI `heroView` builders on `ReleaseNote` alongside image-based `heroImageName` previews in `ReleaseNotesView`.
- Validator & Scripts: `GALValidatorPlugin` enforces hero view cleanup on pruned release notes, and `prune_release_notes.py` prunes old `heroView` references while preserving Xcode `.xcstrings` formatting.
- Fastlane: IAP and subscription localizations are now managed through editable versions, with a draft version created when needed, and update failures are collected and reported after all products are processed.

## 1.42.3 — Dec 9, 2026

- Review Prompt: Default thresholds relaxed (30 days between prompts, 2 active days, 2 milestone events), returning to the foreground now counts as an active day, and milestones are recorded even when the prompt itself is suppressed.
- Review Prompt: New milestoneTriggers in ReviewPromptConfig, enforced at runtime so unregistered milestones are rejected, with type-safe enum overloads for the config, recordMilestoneEvent, and UXAction.ratingPrompt.
- Validator: Build-time checks now require milestoneTriggers to be configured and non-empty when .ratingPrompt or recordMilestoneEvent is used (and used when configured), and require typed enum milestones instead of raw string literals.
- Debug: DebugReviewPromptSection live-refreshes and shows configured triggers, thresholds, and recorded milestone history, with milestoneHistory kept DEBUG-only.
- Install Script: Prefers workspaces over projects, auto-detects the iOS app scheme, falls back to any app bundle in DerivedData, and skips package plugin validation during installation builds.

## 1.42.2 — Dec 4, 2026

- Sharing: New 3-layer result and image-card sharing toolkit (GraceShareRenderer, GraceSharePreviewSheet, GraceShareCardContainer with Bento/pill primitives and card header/footer, plus an iPad-safe share/pasteboard presenter), localized in 8 languages.
- Platform: Minimum iOS version raised from 15 to 16.
- Validator: Build-time checks now enforce standard GitHub Actions workflows, requiring trigger-xcode-cloud.yml and, when Fastlane or IAPs are configured, sync-appstore.yml and sync-iaps.yml delegating to GAL's reusable workflows.
- Validator: Build-time validation that the Fastfile imports GAL's Fastfile or defines the upload_marketing and update_iap_names lanes required by the GitHub Actions workflows.
- Fastlane: Uploading marketing metadata no longer fails on first-time app versions without an AppStoreReviewDetail; the review attachment step is skipped when no attachment is configured.

## 1.42.1 — Dec 1, 2026

- Fastlane: Fastlane is now managed centrally by GAL workflows, with a new reusable sync-iaps workflow for syncing IAP and subscription names to App Store Connect, and workflows install Fastlane directly when an app has no Gemfile.
- Validator: New build-time warning when an app repo still has a Gemfile or Gemfile.lock, since Fastlane and Ruby dependencies are now managed centrally by GraceAppsLibrary workflows.

<!-- gal-notes-sha: 8f4872795f31ba3e0e4cdcd1e66bfdbe8622a9e9 -->
