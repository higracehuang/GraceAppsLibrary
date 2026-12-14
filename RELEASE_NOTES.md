# GAL Release Notes

Release notes for GraceAppsLibrary, newest first. One section per release,
each change listed with the feature name first.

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
## 1.42.0 — Nov 30, 2026

- Apple Watch: New standalone GraceAppsLibraryWatch target with WatchSyncChannel, GraceWatchLogger, complication views, iCloud status, empty state, progress ring, and haptics, localized in 8 languages.
- Apple Watch: iOS background task support, plus sync helpers for active state, Pro payload updates, and timestamped actions.
- Validator: ReleaseNotesValidatorPlugin is now GALValidatorPlugin, with build-time rules for the orchestrator, review prompts, RevenueCat, ads, fastlane, screenshots, Watch translations, and smoke tests.
- Validator: Release notes are capped at 5 at build time, and SMOKE_TEST.md, multi-language fastlane IAP translations, and a single screenshots.sh script are enforced.
- RevenueCat: New free-tier limits API (configureLimits, isWithinFreeLimit, checkLimitOrPresentPaywall) with earned credits and usage tracking, plus FreeLimitBonusStore for automatic rewarded-ad credits.
- RevenueCat: Interstitial ad Pro precondition is auto-wired in UniversalPurchaseCoordinator.
- AdMob: Rewarded ad support in UniversalAdCoordinator.
- UX Flow: Orchestrator policy defaults to .standard, release notes configure once at launch and auto-enqueue in scopedUXFlow, and the topmost scopedUXFlow host is tracked to prevent modal collisions.
- Release Notes: New ReleaseNotesManager.configureWithPaywall helper.
- Subscription: Chinese translations polished, the ad-free claim removed from labels, and "Pro" section title with "Manage Purchase" action across all eight locales.
- Screenshots: Screenshot tooling moved into GraceAppsLibraryDebug, with launch flags, mock-data seeding, coordinator template hooks, and Apple Watch screenshot rendering with Series 8 frames.
- Launch Flags: New GraceAppsLibraryCore launch flags and Bundle.buildType.
- App Name: Dynamic localized app name resolution, with a sync_app_name.py script.
- Debug: Debug and mock code gated behind #if DEBUG, print(...) disallowed outside #if DEBUG, and the unused TallImage asset removed.

### Migration

Marked UXPolicy.standard in UXPolicy.swift, ReviewPromptManager.recordPositiveValueMoment, requestReviewIfPositiveValueMoment, and recordMilestone in ReviewPromptManager.swift, UXAction.releaseNotes in UXAction.swift, the universalPaywall view modifiers in UniversalPaywallSheet.swift, and the String-keyed free-tier limit overloads in UniversalPurchaseCoordinator.swift internal, so client apps go through UXFlowOrchestrator actions, enum-keyed free-tier limits, and the paywall presenter instead.
## 1.41.1 — Nov 21, 2026

- Review Prompt: An ad or a paywall in the same flow now suppresses the rating prompt.
- Review Prompt: requestReviewIfEligible is internal now, so rating prompts run through the UX Flow orchestrator.
- Release Notes: New GALDocValidator.validateReleaseNotes check, with a script that prunes this file to the newest 10 sections.

### Migration

Marked ReviewPromptManager.requestReviewIfEligible internal in ReviewPromptManager.swift, so client apps go through UXFlowOrchestrator + UXAction.ratingPrompt.
## 1.41.0 — Nov 20, 2026

- iCloud: New CloudKitSyncManager, plus ready-made iCloud sync views (CloudKitSyncSectionView and iCloudSyncView).
- Review Prompt: requestDirectReviewIfEligible is internal now, so rating prompts run through the UX Flow orchestrator.
- Fastlane: The App Store Connect private key is detected automatically, as base64 or raw PEM.
- Workflows: New reusable workflow that migrates apps to a new GAL version, and a debug workflow that fixes a labeled issue and opens a PR for review.

### Migration

Marked all 4 requestDirectReviewIfEligible overloads internal in ReviewPromptManager.swift, matching requestReviewIfNecessary, showAd, and graceReleaseNotes so client apps go through UXFlowOrchestrator + UXAction.ratingPrompt.
## 1.40.1 — Nov 19, 2026

- UX Flow: Release notes now run through the orchestrator, with a settled callback, priority queue re-sorting, and duplicate actions removed by ID.
- Paywall: New UniversalPaywallPresenter and UXAction.paywall, so the paywall presents through the orchestrator.
- Release Notes: Launch checks no longer re-run on tab switches, and the sheet dismisses before the paywall opens.
- AdMob: Showing ads is internal now, so ads only present through the orchestrator.
- Logger: New error-level convenience method in GraceLogger.
- CI / Fastlane: Added reusable `sync-appstore.yml` GitHub Actions workflow for cross-app metadata and screenshot syncing.
<!-- gal-notes-sha: 258d1350009b9462e91a4fa8a11ea2052dc2e1dd -->
