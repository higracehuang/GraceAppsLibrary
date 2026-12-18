import Foundation
import PackagePlugin

@main
struct GALValidatorPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        guard let sourceTarget = target as? SourceModuleTarget else {
            return []
        }
        let swiftFiles = sourceTarget.sourceFiles(withSuffix: "swift")
            .map { URL(fileURLWithPath: $0.path.string) }
        validateSwiftSources(swiftFiles, projectRoot: nil, allInputFiles: swiftFiles, targetName: sourceTarget.name)
        return []
    }
}

#if canImport(XcodeProjectPlugin)
import XcodeProjectPlugin

extension GALValidatorPlugin: XcodeBuildToolPlugin {
    func createBuildCommands(context: XcodePluginContext, target: XcodeTarget) throws -> [Command] {
        let allFiles = target.inputFiles.map { URL(fileURLWithPath: $0.path.string) }
        let swiftFiles = target.inputFiles
            .filter { $0.type == .source && $0.path.extension == "swift" }
            .map { URL(fileURLWithPath: $0.path.string) }
        let projectRoot = URL(fileURLWithPath: context.xcodeProject.directory.string)
        validateSwiftSources(swiftFiles, projectRoot: projectRoot, allInputFiles: allFiles, targetName: target.displayName)
        return []
    }
}
#endif

// MARK: - Validation Pipeline

private func validateSwiftSources(
    _ swiftFiles: [URL],
    projectRoot: URL?,
    allInputFiles: [URL],
    targetName: String
) {
    validateReleaseNotes(in: swiftFiles, projectRoot: projectRoot, targetName: targetName)
    validateLegacyAPIBypasses(in: swiftFiles, targetName: targetName)
    validateCloudKitEntitlements(in: swiftFiles, allInputFiles: allInputFiles, projectRoot: projectRoot)
    validateAdMobPlist(in: swiftFiles, allInputFiles: allInputFiles, projectRoot: projectRoot)
    validateRequiredSettingsSections(in: swiftFiles, targetName: targetName)
    validateUXOrchestration(in: swiftFiles, targetName: targetName)
    validateLoggerUsage(in: swiftFiles, targetName: targetName)
    validateLaunchFlags(in: swiftFiles, targetName: targetName)
    validateScreenshotEngine(in: swiftFiles, projectRoot: projectRoot, targetName: targetName)

    if let projectRoot = projectRoot {
        validateUXMoments(in: projectRoot)
        validateFastlaneIAPs(in: swiftFiles, allInputFiles: allInputFiles, projectRoot: projectRoot)
        validateSmokeTest(in: projectRoot)
        validateWatchTranslations(in: projectRoot, allInputFiles: allInputFiles)
        validateAppNameConsistency(in: projectRoot, allInputFiles: allInputFiles)
        validateScreenshotScripts(in: projectRoot, targetName: targetName, swiftFiles: swiftFiles)
        validateMockAssetExclusions(in: projectRoot, targetName: targetName, swiftFiles: swiftFiles)
        validateNoAppGemfile(in: projectRoot, targetName: targetName, swiftFiles: swiftFiles)
        validateGitHubWorkflows(in: projectRoot, targetName: targetName, swiftFiles: swiftFiles)
        validateXcodeCloudPluginTrust(in: projectRoot, targetName: targetName, swiftFiles: swiftFiles)
        validateTestConfiguration(in: projectRoot, targetName: targetName, swiftFiles: swiftFiles)
    }
}

// MARK: - 1. Release Notes

private func validateReleaseNotes(in swiftFiles: [URL], projectRoot: URL?, targetName: String) {
    let maxCount = 5
    var releaseNotesFiles: [URL] = []
    var releaseNotesFileContents: [String] = []
    var declaredHeroViews: [(name: String, fileURL: URL)] = []
    var hasConfigureCall = false

    for fileURL in swiftFiles {
        guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
        let stripped = stripComments(from: contents)

        if stripped.contains("ReleaseNotesManager.shared.configure(") ||
           stripped.contains("ReleaseNotesManager.shared.configureWithPaywall(") {
            hasConfigureCall = true
        }

        guard fileURL.lastPathComponent.localizedCaseInsensitiveContains("ReleaseNote") else { continue }

        let heroStructNames = captureMatches(
            pattern: #"\bstruct\s+(ReleaseNote[A-Za-z0-9_]*HeroView)\s*:\s*View\b"#,
            in: stripped
        )
        for heroName in heroStructNames {
            declaredHeroViews.append((name: heroName, fileURL: fileURL))
        }

        guard fileURL.lastPathComponent.localizedCaseInsensitiveContains("ReleaseNotes") else { continue }
        let count = countOccurrences(of: "ReleaseNote(", in: stripped)
        if count > 0 {
            releaseNotesFiles.append(fileURL)
            releaseNotesFileContents.append(stripped)
        }
        if count > maxCount {
            Diagnostics.error(
                "\(fileURL.path):1: In-app release notes has \(count) entries, exceeding the display limit of \(maxCount). Run GraceAppsLibrary/scripts/prune_release_notes.py to prune older entries."
            )
        }

        let versions = captureMatches(pattern: #"ReleaseNote\s*\(\s*version\s*:\s*"([^"]+)""#, in: stripped)
        var seen = Set<String>()
        for version in versions where !seen.insert(version).inserted {
            Diagnostics.error("\(fileURL.path):1: Duplicate ReleaseNote version '\(version)'.")
        }

        if stripped.range(of: #"notes\s*:\s*\[\s*\]"#, options: .regularExpression) != nil {
            Diagnostics.error("\(fileURL.path):1: ReleaseNote entry has an empty 'notes: []' array.")
        }
    }

    if let firstReleaseNotesFile = releaseNotesFiles.first, !hasConfigureCall {
        Diagnostics.error(
            "\(firstReleaseNotesFile.path):1: ReleaseNotes are defined, but neither ReleaseNotesManager.shared.configure(...) nor configureWithPaywall(...) is called at launch."
        )
    }

    if !isTestTarget(in: swiftFiles, targetName: targetName) {
        let activeReleaseNotesText = releaseNotesFileContents.joined(separator: "\n")
        for hero in declaredHeroViews {
            let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: hero.name) + #"\b"#
            if activeReleaseNotesText.range(of: pattern, options: .regularExpression) == nil {
                Diagnostics.error(
                    "\(hero.fileURL.path):1: Orphaned release note hero view '\(hero.name)' is not referenced by any active ReleaseNote entry. Remove it or run GraceAppsLibrary/scripts/prune_release_notes.py."
                )
            }
        }
    }

    if let projectRoot = projectRoot,
       !isTestTarget(in: swiftFiles, targetName: targetName),
       !isWatchOrExtensionTarget(in: swiftFiles, targetName: targetName) {
        validateOrphanedReleaseNoteHeroImages(in: projectRoot, swiftFiles: swiftFiles)
    }
}

private func validateOrphanedReleaseNoteHeroImages(in projectRoot: URL, swiftFiles: [URL]) {
    let fm = FileManager.default
    let excludedDirs: Set<String> = [".git", ".build", "DerivedData", "Marketing", "fastlane", "Scripts", "scripts"]
    guard let enumerator = fm.enumerator(
        at: projectRoot,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
    ) else {
        return
    }

    var heroImagesets: [(name: String, url: URL)] = []
    for case let url as URL in enumerator {
        let name = url.lastPathComponent
        if excludedDirs.contains(name) || name.hasSuffix("Tests") || name.hasSuffix("UITests") {
            enumerator.skipDescendants()
            continue
        }
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        guard isDir else { continue }
        if name.hasPrefix("ReleaseNoteHero") && name.hasSuffix(".imageset") && url.path.contains(".xcassets/") {
            let assetName = String(name.dropLast(".imageset".count))
            heroImagesets.append((name: assetName, url: url))
            enumerator.skipDescendants()
        }
    }

    guard !heroImagesets.isEmpty else { return }

    let allSwiftContent = swiftFiles.compactMap { url -> String? in
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return stripComments(from: raw)
    }.joined(separator: "\n")

    for asset in heroImagesets {
        if !allSwiftContent.contains("\"\(asset.name)\"") {
            Diagnostics.error(
                "\(asset.url.path):1: Orphaned release note hero asset '\(asset.name)' is not referenced in Swift code. Delete \(asset.url.lastPathComponent) to keep Assets.xcassets clean."
            )
        }
    }
}

// MARK: - 2. Legacy / Bypassed GAL API Guardrails

private func validateLegacyAPIBypasses(in swiftFiles: [URL], targetName: String) {
    let rules: [(needle: String, message: String)] = [
        ("Purchases.configure(", "Use UniversalPurchaseCoordinator.shared.configure(...) instead of Purchases.configure(...)."),
        ("Purchases.shared", "Use UniversalPurchaseCoordinator.shared instead of Purchases.shared."),
        ("PurchasesDelegate", "Use UniversalPurchaseCoordinator.shared instead of implementing PurchasesDelegate."),
        ("customerInfo.entitlements[", "Use UniversalPurchaseCoordinator.shared.isPro instead of reading customerInfo.entitlements directly."),
        ("PaywallView(", "Use .universalPaywall(...) or UniversalPaywallPresenter instead of PaywallView(...) directly."),
        ("CustomerCenterView(", "Use UniversalSubscriptionSection or UniversalDebugMenu instead of CustomerCenterView(...) directly."),
        ("SKStoreReviewController.requestReview", "Use UXFlowOrchestrator.shared.requestAction(.ratingPrompt(...)) instead of SKStoreReviewController.requestReview."),
        ("@Environment(\\.requestReview)", "Use UXFlowOrchestrator.shared.requestAction(.ratingPrompt(...)) instead of @Environment(\\.requestReview)."),
        ("requestDirectNativeReview(", "Use UXFlowOrchestrator.shared.requestAction(.ratingPrompt(...)) instead of requestDirectNativeReview()."),
        ("SolicitReviewLibrary(", "Use GraceAppsLibrary (ReviewPromptManager / UXFlowOrchestrator) instead of SolicitReviewLibrary(...)."),
        ("SolicitReviewLibrary.", "Use GraceAppsLibrary (ReviewPromptManager / UXFlowOrchestrator) instead of SolicitReviewLibrary."),
        ("enableAds", "Remove 'enableAds' toggle flag; ads are always enabled for non-Pro users via UniversalAdCoordinator."),
        ("enableInterstitialAd", "Remove 'enableInterstitialAd' toggle flag; ads are always enabled for non-Pro users via UniversalAdCoordinator."),
        ("enableBannerAd", "Remove 'enableBannerAd' toggle flag; ads are always enabled for non-Pro users via UniversalAdCoordinator."),
        ("adsEnabled", "Remove 'adsEnabled' toggle flag; ads are always enabled for non-Pro users via UniversalAdCoordinator."),
        ("InterstitialAd.load(", "Use UniversalAdCoordinator.shared from GraceAppsLibraryAdMob instead of InterstitialAd.load(...)."),
        ("RewardedAd.load(", "Use UniversalAdCoordinator.shared from GraceAppsLibraryAdMob instead of RewardedAd.load(...)."),
        ("RateAppLinkView(", "Use AboutAppSectionView(appStoreId:) instead of RateAppLinkView(...) directly."),
        ("FeedbackToGraceNavigationView(", "Use AboutAppSectionView(appStoreId:) instead of FeedbackToGraceNavigationView(...) directly."),
        ("setPrecondition(actionId: .interstitialAd", "Remove manual .interstitialAd precondition; UniversalPurchaseCoordinator.shared.configure(...) wires it automatically."),
        ("setPrecondition(actionId: \"interstitial_ad\"", "Remove manual \"interstitial_ad\" precondition; UniversalPurchaseCoordinator.shared.configure(...) wires it automatically.")
    ]

    let eagerAdPreloadRules: [(needle: String, message: String)] = [
        ("preloadAll(", "Remove preloadAll(...); use UniversalAdCoordinator.shared.preloadPoint(_:when:) or UXFlowOrchestrator completion/delayed flows."),
        ("preloadAllRewardedIfNeeded(", "Remove preloadAllRewardedIfNeeded(); rewarded ads load on-demand via watchRewardedAd(for:onUnlocked:)."),
        ("refreshAllRegisteredTriggers(", "Remove refreshAllRegisteredTriggers(); use UniversalAdCoordinator.shared.preloadPoint(_:when:) when entering a flow."),
        (".loadAd()", "Remove legacy loadAd(); use UniversalAdCoordinator.shared.preloadPoint(_:when:)."),
        ("preloadJIT(", "preloadJIT is internal; use UniversalAdCoordinator.shared.preloadPoint(_:when:) or UXFlowOrchestrator completion/delayed flows.")
    ]

    let isWatchTarget = targetName.localizedCaseInsensitiveContains("watch") || swiftFiles.contains { url in
        (try? String(contentsOf: url, encoding: .utf8))?.contains("import WatchKit") == true
    }
    let isTestTarget = targetName.hasSuffix("Tests") || targetName.hasSuffix("UITests")

    var hasPurchaseCoordinatorConfigure = false
    var firstRevenueCatFile: URL? = nil
    var firstLimitsConfigureFile: URL? = nil
    var firstLimitUsageFile: URL? = nil
    var hasAdCoordinatorConfigure = false
    var firstAdConfigureFile: URL? = nil
    var hasAdDisplayPoint = false
    var hasAdPreloadMechanism = false
    var firstAdMobFile: URL? = nil
    var hasScopedUXFlow = false
    var firstUXFlowCallerFile: URL? = nil
    var firstMilestoneTriggersConfigureFile: URL? = nil
    var firstRatingPromptUsageFile: URL? = nil

    for fileURL in swiftFiles {
        guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
        let lines = contents.components(separatedBy: .newlines)
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*") {
                continue
            }
            for rule in rules where trimmed.contains(rule.needle) {
                Diagnostics.error("\(fileURL.path):\(index + 1): \(rule.message)")
            }
            if !isWatchTarget && !isTestTarget {
                for rule in eagerAdPreloadRules where trimmed.contains(rule.needle) {
                    Diagnostics.error("\(fileURL.path):\(index + 1): \(rule.message)")
                }
            }
            if !isWatchTarget, (trimmed == "import RevenueCat" || trimmed == "import RevenueCatUI") {
                Diagnostics.error("\(fileURL.path):\(index + 1): Remove direct '\(trimmed)'; use GraceAppsLibraryRevenueCat instead.")
            }
            if !isWatchTarget, trimmed == "import SolicitReviewLibrary" {
                Diagnostics.error("\(fileURL.path):\(index + 1): Remove direct '\(trimmed)'; use GraceAppsLibrary (ReviewPromptManager / UXFlowOrchestrator) instead.")
            }
            if !isWatchTarget, trimmed == "import MonetizationToolkit" {
                Diagnostics.error("\(fileURL.path):\(index + 1): Remove direct '\(trimmed)'; use GraceAppsLibrary (PaywallPacingEngine / UXFlowOrchestrator) instead.")
            }
        }

        let stripped = stripComments(from: contents)
        if !isWatchTarget && !isTestTarget,
           stripped.range(
               of: #"(?:onChange\s*\(\s*of:\s*scenePhase\s*\)|didBecomeActiveNotification|willEnterForegroundNotification|\.onAppear\s*\{|\.task\s*\{|didFinishLaunchingWithOptions[\s\S]{0,600}?\binit\s*\(\s*\))[\s\S]{0,600}?(?:preloadPoint|preloadJIT|loadRewardedAd)\s*\("#,
               options: .regularExpression
           ) != nil {
            Diagnostics.error(
                "\(fileURL.path):1: Do not preload ads in app launch, foreground, scenePhase, .onAppear, or .task; place preloadPoint(_:when:) at a user-committed action or use requestCompletionFlow / requestActions(_:after:)."
            )
        }
        if stripped.contains("UXAction.adPoint(") || stripped.contains(".adPoint(") || stripped.contains("UXAction.universalAd(") || stripped.contains(".universalAd(") {
            hasAdDisplayPoint = true
        }
        if stripped.contains("preloadPoint(") || stripped.contains("requestCompletionFlow(") || stripped.range(of: #"requestActions\s*\([^)]*after\s*:"#, options: .regularExpression) != nil {
            hasAdPreloadMechanism = true
        }
        if stripped.contains("UniversalPurchaseCoordinator.shared.configure(") {
            hasPurchaseCoordinatorConfigure = true
        }
        if firstLimitsConfigureFile == nil,
           stripped.contains("UniversalPurchaseCoordinator.shared.configureLimits(") {
            firstLimitsConfigureFile = fileURL
        }
        if firstLimitUsageFile == nil,
           stripped.contains("isWithinFreeLimit(") || stripped.contains("checkLimitOrPresentPaywall(") {
            firstLimitUsageFile = fileURL
        }
        if firstRevenueCatFile == nil,
           stripped.contains("import GraceAppsLibraryRevenueCat") || stripped.contains("UniversalSubscriptionSection(") {
            firstRevenueCatFile = fileURL
        }
        if stripped.contains("UniversalAdCoordinator.shared.configure(") {
            hasAdCoordinatorConfigure = true
            if firstAdConfigureFile == nil {
                firstAdConfigureFile = fileURL
            }
        }
        if firstAdMobFile == nil, stripped.contains("import GraceAppsLibraryAdMob") {
            firstAdMobFile = fileURL
        }
        if !isWatchTarget,
           stripped.range(of: #"(?:>=|<=|>|<)\s*[A-Za-z0-9_.]*reviewPromptThreshold\b"#, options: .regularExpression) != nil {
            Diagnostics.error(
                "\(fileURL.path):1: Use ReviewPromptManager.shared.configure(minMilestoneEvents:) and recordMilestoneEvent(...) instead of manual reviewPromptThreshold gating."
            )
        }
        if !isWatchTarget,
           stripped.range(of: #"(?:class|struct|enum)\s+PaywallPromptManager\b"#, options: .regularExpression) != nil {
            Diagnostics.error(
                "\(fileURL.path):1: Remove custom PaywallPromptManager; use PaywallPacingEngine / UXFlowOrchestrator from GraceAppsLibrary instead."
            )
        }
        if !isWatchTarget,
           stripped.range(of: #"@AppStorage\s*\([^)]*(?:hasPurchased|hasUnlimitedAccess)|UserDefaults\.standard\.bool\s*\(\s*forKey:\s*[^)]*(?:hasPurchased|hasUnlimitedAccess)"#, options: .regularExpression) != nil {
            Diagnostics.error(
                "\(fileURL.path):1: Use UniversalPurchaseCoordinator.shared.isPro instead of reading hasPurchased*/hasUnlimitedAccess from UserDefaults/@AppStorage."
            )
        }
        if !isWatchTarget,
           stripped.range(of: #"(?:struct|enum|class)\s+FreeTierConstants\b|(?:<|<=|>|>=)\s*[A-Za-z0-9_.]*(?:freeNumberOf|numberOfFree|freeNum|maxFree|maxPhoto)[A-Za-z0-9_]*"#, options: .regularExpression) != nil {
            Diagnostics.error(
                "\(fileURL.path):1: Use UniversalPurchaseCoordinator.shared.configureLimits(...) and isWithinFreeLimit/checkLimitOrPresentPaywall instead of manual free-tier limit gating."
            )
        }
        if stripped.contains(".scopedUXFlow(") {
            hasScopedUXFlow = true
        }
        if firstUXFlowCallerFile == nil,
           stripped.contains("UXFlowOrchestrator.shared.requestAction(") ||
           stripped.contains("UXFlowOrchestrator.shared.requestActions(") ||
           stripped.contains("UniversalPaywallPresenter.present(") {
            firstUXFlowCallerFile = fileURL
        }
        if !isWatchTarget,
           stripped.range(of: #"ReleaseNotesManager\.shared\.configure\s*\([^)]*paywallAction\s*:"#, options: .regularExpression) != nil {
            Diagnostics.error(
                "\(fileURL.path):1: Use ReleaseNotesManager.shared.configureWithPaywall(...) instead of passing paywallAction: to ReleaseNotesManager.shared.configure(...)."
            )
        }
        if stripped.range(of: #"AboutAppSectionView\s*\([^)]*(releaseNotes|isPaidUser|tierName|paywallAction)\s*:"#, options: .regularExpression) != nil {
            Diagnostics.error(
                "\(fileURL.path):1: Omit releaseNotes/isPaidUser/tierName/paywallAction in AboutAppSectionView(...); it reads ReleaseNotesManager.shared configuration automatically."
            )
        }
        if !isWatchTarget && !isTestTarget {
            if stripped.contains("ReviewPromptConfig") && stripped.contains("milestoneTriggers:") {
                if firstMilestoneTriggersConfigureFile == nil {
                    firstMilestoneTriggersConfigureFile = fileURL
                }
                if stripped.range(of: #"milestoneTriggers\s*:\s*\[\s*\]"#, options: .regularExpression) != nil {
                    Diagnostics.error(
                        "\(fileURL.path):1: ReviewPromptConfig(milestoneTriggers:) must not be empty; pass a CaseIterable RawRepresentable enum (e.g. ReviewMilestone.self) or non-empty trigger list."
                    )
                }
            }
            if firstRatingPromptUsageFile == nil,
               stripped.range(of: #"\.ratingPrompt\b|recordMilestoneEvent\s*\("#, options: .regularExpression) != nil {
                firstRatingPromptUsageFile = fileURL
            }
            if stripped.range(of: #"\.ratingPrompt\s*\([^)]*milestone\s*:\s*""#, options: .regularExpression) != nil ||
               stripped.range(of: #"recordMilestoneEvent\s*\(\s*""#, options: .regularExpression) != nil {
                Diagnostics.error(
                    "\(fileURL.path):1: Use a typed RawRepresentable enum (e.g. ReviewMilestone) instead of raw string literals in .ratingPrompt(milestone:) / recordMilestoneEvent(...)."
                )
            }
        }
    }

    if let targetFile = firstRevenueCatFile, !hasPurchaseCoordinatorConfigure {
        Diagnostics.error(
            "\(targetFile.path):1: GraceAppsLibraryRevenueCat / UniversalSubscriptionSection is used, but UniversalPurchaseCoordinator.shared.configure(...) is not called at launch."
        )
    }

    if !isWatchTarget, let limitFile = firstLimitUsageFile, firstLimitsConfigureFile == nil {
        Diagnostics.error(
            "\(limitFile.path):1: isWithinFreeLimit / checkLimitOrPresentPaywall is used, but UniversalPurchaseCoordinator.shared.configureLimits(...) is not called at launch."
        )
    }

    if !isWatchTarget, let configureFile = firstLimitsConfigureFile, firstLimitUsageFile == nil {
        Diagnostics.error(
            "\(configureFile.path):1: UniversalPurchaseCoordinator.shared.configureLimits(...) is called, but neither isWithinFreeLimit(...) nor checkLimitOrPresentPaywall(...) is used."
        )
    }

    if let targetFile = firstAdMobFile, !hasAdCoordinatorConfigure {
        Diagnostics.error(
            "\(targetFile.path):1: GraceAppsLibraryAdMob is used, but UniversalAdCoordinator.shared.configure(...) is not called at launch."
        )
    }

    if !isWatchTarget && !isTestTarget, let configFile = firstAdConfigureFile {
        if !hasAdDisplayPoint {
            Diagnostics.error(
                "\(configFile.path):1: UniversalAdCoordinator.shared.configure(...) is called, but no display point (UXAction.adPoint(_:)) was found."
            )
        }
        if !hasAdPreloadMechanism {
            Diagnostics.error(
                "\(configFile.path):1: UniversalAdCoordinator.shared.configure(...) is called, but no preload point (preloadPoint(_:when:), requestCompletionFlow, or requestActions(_:after:)) was found."
            )
        }
    }

    if let callerFile = firstUXFlowCallerFile, !hasScopedUXFlow {
        Diagnostics.error(
            "\(callerFile.path):1: UXFlowOrchestrator / UniversalPaywallPresenter is used, but .scopedUXFlow() is not mounted on a root view."
        )
    }

    if !isWatchTarget && !isTestTarget {
        if let usageFile = firstRatingPromptUsageFile, firstMilestoneTriggersConfigureFile == nil {
            Diagnostics.error(
                "\(usageFile.path):1: .ratingPrompt / recordMilestoneEvent is used, but ReviewPromptManager.shared.configure(ReviewPromptConfig(..., milestoneTriggers:)) is not configured at launch."
            )
        }
        if let configureFile = firstMilestoneTriggersConfigureFile, firstRatingPromptUsageFile == nil {
            Diagnostics.error(
                "\(configureFile.path):1: ReviewPromptConfig(milestoneTriggers:) is configured, but neither .ratingPrompt(...) nor recordMilestoneEvent(...) is used."
            )
        }
    }
}

// MARK: - 3. CloudKit Container ID vs Entitlements

private func validateCloudKitEntitlements(
    in swiftFiles: [URL],
    allInputFiles: [URL],
    projectRoot: URL?
) {
    var configuredContainers: [(file: URL, containerId: String)] = []
    for fileURL in swiftFiles {
        guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
        let stripped = stripComments(from: contents)
        guard stripped.contains("CloudKitSyncManager.shared.configure(") else { continue }
        let ids = captureMatches(
            pattern: #"CloudKitSyncManager\.shared\.configure\([^)]*containerIdentifier\s*:\s*"([^"]+)""#,
            in: stripped
        )
        for id in ids {
            configuredContainers.append((fileURL, id))
        }
    }
    guard !configuredContainers.isEmpty else { return }

    let entitlementFiles = findFiles(withExtension: "entitlements", in: allInputFiles, projectRoot: projectRoot)
    guard !entitlementFiles.isEmpty else { return }

    let combinedEntitlements = entitlementFiles
        .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        .joined(separator: "\n")

    for (fileURL, containerId) in configuredContainers where !combinedEntitlements.contains(containerId) {
        Diagnostics.error(
            "\(fileURL.path):1: CloudKit container '\(containerId)' configured in CloudKitSyncManager is missing from *.entitlements."
        )
    }
}

// MARK: - 4. AdMob Info.plist Check

private func validateAdMobPlist(
    in swiftFiles: [URL],
    allInputFiles: [URL],
    projectRoot: URL?
) {
    let usesAdMob = swiftFiles.contains { fileURL in
        guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { return false }
        return contents.contains("import GraceAppsLibraryAdMob")
    }
    guard usesAdMob else { return }

    let plistFiles = findFiles(named: "Info.plist", in: allInputFiles, projectRoot: projectRoot)
    guard !plistFiles.isEmpty else { return }

    let hasGADAppId = plistFiles.contains { url in
        (try? String(contentsOf: url, encoding: .utf8))?.contains("GADApplicationIdentifier") == true
    }
    if !hasGADAppId {
        Diagnostics.error("Info.plist is missing 'GADApplicationIdentifier' required by GraceAppsLibraryAdMob.")
    }

    let requiredSKAdIds = loadCanonicalSKAdNetworkIdentifiers()
    guard !requiredSKAdIds.isEmpty else { return }

    for plistURL in plistFiles {
        guard let plistData = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              plist["GADApplicationIdentifier"] != nil else {
            continue
        }
        let items = plist["SKAdNetworkItems"] as? [[String: Any]] ?? []
        let presentIds = Set(items.compactMap { $0["SKAdNetworkIdentifier"] as? String })
        let missingIds = requiredSKAdIds.filter { !presentIds.contains($0) }
        if !missingIds.isEmpty {
            Diagnostics.error(
                "\(plistURL.path):1: Info.plist is missing \(missingIds.count) required SKAdNetwork identifier(s): \(missingIds.joined(separator: ", ")). Run python3 ../GraceAppsLibrary/scripts/sync_skadnetwork.py --root ."
            )
        }
    }
}

private func loadCanonicalSKAdNetworkIdentifiers() -> [String] {
    let assetsURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("scripts/assets/skadnetwork_items.json")
    guard let data = try? Data(contentsOf: assetsURL),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let ids = json["skadnetwork_identifiers"] as? [String] else {
        return []
    }
    return ids
}

// MARK: - 5. UX_MOMENTS.md & UXMomentsUITests.swift

private func validateUXMoments(in projectRoot: URL) {
    let candidates = [
        projectRoot.appendingPathComponent("UX_MOMENTS.md"),
        projectRoot.appendingPathComponent("AppInfo/UX_MOMENTS.md"),
        projectRoot.appendingPathComponent("ProjectInfo/UX_MOMENTS.md")
    ]
    guard let docURL = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
        Diagnostics.error("UX_MOMENTS.md not found at project root, AppInfo/, or ProjectInfo/.")
        return
    }
    guard let docContent = try? String(contentsOf: docURL, encoding: .utf8),
          !docContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        Diagnostics.error("\(docURL.path):1: UX_MOMENTS.md is empty.")
        return
    }

    let requiredSections = ["Architectural Overview", "Paywall", "Rating", "Ad", "Matrix", "QA"]
    let lowerDoc = docContent.lowercased()
    for section in requiredSections where !lowerDoc.contains(section.lowercased()) {
        Diagnostics.error("\(docURL.path):1: UX_MOMENTS.md is missing required section '\(section)'.")
    }

    let testCases = captureMatches(pattern: #"`(test[A-Za-z0-9_]+)`"#, in: docContent)
    guard !testCases.isEmpty else { return }

    if let uiTestURL = findFiles(named: "UXMomentsUITests.swift", in: [], projectRoot: projectRoot).first,
       let uiTestContent = try? String(contentsOf: uiTestURL, encoding: .utf8) {
        for testCase in testCases where !uiTestContent.contains("func \(testCase)(") {
            Diagnostics.error("\(uiTestURL.path):1: UI test '\(testCase)' documented in UX_MOMENTS.md is missing.")
        }
    } else {
        Diagnostics.error("UXMomentsUITests.swift not found in project to verify tests documented in UX_MOMENTS.md.")
    }
}

// MARK: - 6. Fastlane IAP Configs

private func validateFastlaneIAPs(in swiftFiles: [URL], allInputFiles: [URL], projectRoot: URL) {
    var firstPurchaseCoordinatorFile: URL?
    for fileURL in swiftFiles {
        guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
        let stripped = stripComments(from: contents)
        if stripped.contains("UniversalPurchaseCoordinator") {
            firstPurchaseCoordinatorFile = fileURL
            break
        }
    }
    guard let triggerFile = firstPurchaseCoordinatorFile else { return }

    let iapsDir = projectRoot.appendingPathComponent("fastlane/iaps")
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: iapsDir.path, isDirectory: &isDir), isDir.boolValue else {
        Diagnostics.error(
            "\(triggerFile.path):1: UniversalPurchaseCoordinator is used, but fastlane/iaps/ directory is missing at \(iapsDir.path). Add fastlane/iaps/<product_id>.json configs for update_iap_names."
        )
        return
    }

    let entries = (try? FileManager.default.contentsOfDirectory(at: iapsDir, includingPropertiesForKeys: nil)) ?? []
    let jsonFiles = entries.filter { $0.pathExtension.lowercased() == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    guard !jsonFiles.isEmpty else {
        Diagnostics.error(
            "\(triggerFile.path):1: UniversalPurchaseCoordinator is used, but fastlane/iaps/ contains no *.json product ID files."
        )
        return
    }

    let metadataLocales = discoverFastlaneMetadataLocales(in: projectRoot)
    let xcstringsLanguages = discoverXCStringsLanguages(in: allInputFiles, projectRoot: projectRoot)

    for jsonFile in jsonFiles {
        validateIAPJSONFile(jsonFile, metadataLocales: metadataLocales, xcstringsLanguages: xcstringsLanguages)
    }
}

private func discoverFastlaneMetadataLocales(in projectRoot: URL) -> [String] {
    let metadataDir = projectRoot.appendingPathComponent("fastlane/metadata")
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: metadataDir.path, isDirectory: &isDir), isDir.boolValue else {
        return []
    }
    let ignoredDirs: Set<String> = ["review_information", "trade_representative_contact_information", "default"]
    let entries = (try? FileManager.default.contentsOfDirectory(at: metadataDir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
    return entries.compactMap { url in
        let name = url.lastPathComponent
        guard !name.hasPrefix("."), !ignoredDirs.contains(name) else { return nil }
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
        guard values?.isDirectory == true else { return nil }
        return name
    }.sorted()
}

private func discoverXCStringsLanguages(in allInputFiles: [URL], projectRoot: URL) -> Set<String> {
    var xcstringsFiles = allInputFiles.filter { $0.lastPathComponent == "Localizable.xcstrings" }
    if xcstringsFiles.isEmpty {
        let rootCatalog = projectRoot.appendingPathComponent("Localizable.xcstrings")
        if FileManager.default.fileExists(atPath: rootCatalog.path) {
            xcstringsFiles = [rootCatalog]
        }
    }

    var languages = Set<String>()
    for url in xcstringsFiles {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
        if let source = root["sourceLanguage"] as? String, !source.isEmpty {
            languages.insert(source)
        }
        if let strings = root["strings"] as? [String: Any] {
            for (_, entryAny) in strings {
                guard let entry = entryAny as? [String: Any],
                      let locs = entry["localizations"] as? [String: Any] else { continue }
                for lang in locs.keys where !lang.isEmpty {
                    languages.insert(lang)
                }
            }
        }
    }
    return languages
}

private func validateIAPJSONFile(
    _ jsonFile: URL,
    metadataLocales: [String],
    xcstringsLanguages: Set<String>
) {
    guard let data = try? Data(contentsOf: jsonFile),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        Diagnostics.error("\(jsonFile.path):1: Invalid JSON in fastlane IAP config \(jsonFile.lastPathComponent).")
        return
    }

    let refName = (root["reference_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if refName.isEmpty {
        Diagnostics.error("\(jsonFile.path):1: Missing or empty 'reference_name' in \(jsonFile.lastPathComponent).")
    }

    guard let localizations = root["localizations"] as? [String: [String: Any]], !localizations.isEmpty else {
        Diagnostics.error("\(jsonFile.path):1: Missing or empty 'localizations' dictionary in \(jsonFile.lastPathComponent).")
        return
    }

    for (locale, entry) in localizations.sorted(by: { $0.key < $1.key }) {
        let name = (entry["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let desc = (entry["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty {
            Diagnostics.error("\(jsonFile.path):1: Empty 'name' for locale '\(locale)' in \(jsonFile.lastPathComponent).")
        }
        if desc.isEmpty {
            Diagnostics.error("\(jsonFile.path):1: Empty 'description' for locale '\(locale)' in \(jsonFile.lastPathComponent).")
        }
    }

    for expectedLocale in metadataLocales where localizations[expectedLocale] == nil {
        Diagnostics.error(
            "\(jsonFile.path):1: Missing '\(expectedLocale)' localization in \(jsonFile.lastPathComponent) (required by fastlane/metadata/\(expectedLocale))."
        )
    }

    if xcstringsLanguages.count > 1 {
        let iapLocales = Set(localizations.keys)
        for lang in xcstringsLanguages.sorted() {
            let isCovered = iapLocales.contains { loc in
                loc == lang || (!lang.contains("-") && loc.hasPrefix("\(lang)-"))
            }
            if !isCovered {
                Diagnostics.error(
                    "\(jsonFile.path):1: Missing localization for '\(lang)' in \(jsonFile.lastPathComponent) (app supports '\(lang)' in Localizable.xcstrings)."
                )
            }
        }
    }
}

// MARK: - 7. Required Settings Sections (iOS App Targets Only)

private func validateRequiredSettingsSections(in swiftFiles: [URL], targetName: String) {
    if targetName.localizedCaseInsensitiveContains("watch") {
        return
    }
    let isWatchTarget = swiftFiles.contains { url in
        (try? String(contentsOf: url, encoding: .utf8))?.contains("import WatchKit") == true
    }
    if isWatchTarget {
        return
    }

    var hasAboutApp = false
    var hasLegal = false
    var hasAboutDeveloper = false
    var usesRevenueCat = false
    var hasUniversalDebug = false
    var hasCoreDebug = false

    for fileURL in swiftFiles {
        guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
        let stripped = stripComments(from: contents)
        if stripped.contains("AboutAppSectionView(") { hasAboutApp = true }
        if stripped.contains("LegalSectionView(") { hasLegal = true }
        if stripped.contains("AboutDeveloperSectionView(") { hasAboutDeveloper = true }
        if stripped.contains("import GraceAppsLibraryRevenueCat") || stripped.contains("UniversalPurchaseCoordinator") {
            usesRevenueCat = true
        }
        if stripped.contains("UniversalDeveloperSection(") ||
           stripped.contains("UniversalDebugLink(") ||
           stripped.contains("UniversalDebugMenu(") {
            hasUniversalDebug = true
        }
        if stripped.contains("DebugNavigationView(") || stripped.contains("DebugMenuView(") {
            hasCoreDebug = true
        }
    }

    if !hasAboutApp {
        Diagnostics.error("Missing AboutAppSectionView(...) in iOS app target '\(targetName)'. Add AboutAppSectionView(appStoreId:) to Settings.")
    }
    if !hasLegal {
        Diagnostics.error("Missing LegalSectionView(...) in iOS app target '\(targetName)'. Add LegalSectionView(privacyPolicyURL:) to Settings.")
    }
    if !hasAboutDeveloper {
        Diagnostics.error("Missing AboutDeveloperSectionView(...) in iOS app target '\(targetName)'. Add AboutDeveloperSectionView(excludingAppId:) to Settings.")
    }
    if usesRevenueCat && !hasUniversalDebug {
        Diagnostics.error("Missing UniversalDeveloperSection(...) / UniversalDebugLink(...) in iOS app target '\(targetName)'. Add GAL's debug menu under #if DEBUG in Settings.")
    } else if !usesRevenueCat && !hasUniversalDebug && !hasCoreDebug {
        Diagnostics.error("Missing DebugNavigationView(...) / DebugMenuView(...) in iOS app target '\(targetName)'. Add GAL's debug menu under #if DEBUG in Settings.")
    }
}

// MARK: - 7b. UX Orchestration Enforcement (iOS App Targets Only)

private func validateUXOrchestration(in swiftFiles: [URL], targetName: String) {
    if targetName.localizedCaseInsensitiveContains("watch") {
        return
    }
    let isWatchTarget = swiftFiles.contains { url in
        (try? String(contentsOf: url, encoding: .utf8))?.contains("import WatchKit") == true
    }
    if isWatchTarget {
        return
    }

    var hasScopedUXFlow = false
    var hasOrchestratorAction = false

    for fileURL in swiftFiles {
        guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
        let stripped = stripComments(from: contents)
        if stripped.contains(".scopedUXFlow(") {
            hasScopedUXFlow = true
        }
        if stripped.contains("UXFlowOrchestrator.shared.requestAction(") ||
           stripped.contains("UXFlowOrchestrator.shared.requestActions(") {
            hasOrchestratorAction = true
        }
    }

    if !hasScopedUXFlow {
        Diagnostics.error("Missing .scopedUXFlow() in iOS app target '\(targetName)'. Mount .scopedUXFlow() on a root view.")
    }
    if !hasOrchestratorAction {
        Diagnostics.error("Missing UXFlowOrchestrator.shared.requestAction(...) / requestActions(...) in iOS app target '\(targetName)'.")
    }
}

// MARK: - 8. GraceLogger Enforcement (iOS App Targets Only)

private func validateLoggerUsage(in swiftFiles: [URL], targetName: String) {
    if targetName.localizedCaseInsensitiveContains("watch") {
        return
    }
    let isWatchTarget = swiftFiles.contains { url in
        (try? String(contentsOf: url, encoding: .utf8))?.contains("import WatchKit") == true
    }
    if isWatchTarget {
        return
    }

    let customLoggerPattern = #"(?:^|\n)[ \t]*(?:(?:public|private|internal|fileprivate|final)[ \t]+)*(?:class|struct|enum)[ \t]+(?!GraceLogger\b)[A-Za-z0-9_]*Logger\b"#

    for fileURL in swiftFiles {
        guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
        let stripped = stripComments(from: contents)

        // Allow target-safe GraceLogger bridges guarded for non-main-app targets (e.g. watch/widget).
        if stripped.contains("enum GraceLogger") {
            continue
        }

        if stripped.range(of: customLoggerPattern, options: .regularExpression) != nil {
            Diagnostics.error(
                "\(fileURL.path):1: Custom Logger type is disallowed in iOS app targets. Use GraceLogger from GraceAppsLibrary instead."
            )
        }

        if stripped.contains("import OSLog") || stripped.contains("os.Logger(") || stripped.contains("Logger(subsystem:") {
            Diagnostics.error(
                "\(fileURL.path):1: Direct OSLog / os.Logger usage is disallowed in iOS app targets. Use GraceLogger from GraceAppsLibrary instead."
            )
        }

        for lineNumber in findUnconditionalPrintLines(in: contents) {
            Diagnostics.error(
                "\(fileURL.path):\(lineNumber): Direct print(...) outside #if DEBUG is disallowed in iOS app targets. Use GraceLogger from GraceAppsLibrary instead."
            )
        }
    }
}

private func findUnconditionalPrintLines(in source: String) -> [Int] {
    var violations: [Int] = []
    var conditionStack: [(isDebug: Bool, inElseBranch: Bool)] = []
    var inBlockComment = false
    let printRegex = try? NSRegularExpression(pattern: #"(?:^|[^A-Za-z0-9_.])print\s*\("#, options: [])

    let lines = source.components(separatedBy: .newlines)
    for (index, rawLine) in lines.enumerated() {
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

        if inBlockComment {
            if trimmed.contains("*/") {
                inBlockComment = false
            }
            continue
        }
        if trimmed.hasPrefix("/*") {
            if !trimmed.contains("*/") {
                inBlockComment = true
            }
            continue
        }
        if trimmed.hasPrefix("//") || trimmed.hasPrefix("*") {
            continue
        }

        if trimmed.hasPrefix("#if") {
            let expr = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            let isDebug = isDebugCondition(expr)
            conditionStack.append((isDebug: isDebug, inElseBranch: false))
            continue
        } else if trimmed.hasPrefix("#elseif") {
            if !conditionStack.isEmpty {
                let expr = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                let prevWasDebug = conditionStack[conditionStack.count - 1].isDebug
                conditionStack[conditionStack.count - 1] = (
                    isDebug: !prevWasDebug && isDebugCondition(expr),
                    inElseBranch: false
                )
            }
            continue
        } else if trimmed.hasPrefix("#else") {
            if !conditionStack.isEmpty {
                conditionStack[conditionStack.count - 1].inElseBranch = true
            }
            continue
        } else if trimmed.hasPrefix("#endif") {
            if !conditionStack.isEmpty {
                conditionStack.removeLast()
            }
            continue
        }

        let insideDebugBlock = conditionStack.contains { $0.isDebug && !$0.inElseBranch }
        if insideDebugBlock {
            continue
        }

        let codeWithoutStrings = stripDoubleQuotedStrings(from: rawLine)
        let codeBeforeInlineComment = codeWithoutStrings.components(separatedBy: "//").first ?? codeWithoutStrings
        if let regex = printRegex {
            let nsRange = NSRange(location: 0, length: codeBeforeInlineComment.utf16.count)
            if regex.firstMatch(in: codeBeforeInlineComment, options: [], range: nsRange) != nil {
                violations.append(index + 1)
            }
        }
    }
    return violations
}

private func isDebugCondition(_ expr: String) -> Bool {
    guard !expr.contains("!DEBUG") else { return false }
    return expr.range(of: #"\bDEBUG\b"#, options: .regularExpression) != nil
}

private func stripDoubleQuotedStrings(from line: String) -> String {
    var result = ""
    var inString = false
    var escaped = false
    for ch in line {
        if escaped {
            escaped = false
            continue
        }
        if ch == "\\" && inString {
            escaped = true
            continue
        }
        if ch == "\"" {
            inString.toggle()
            result.append(ch)
            continue
        }
        if !inString {
            result.append(ch)
        }
    }
    return result
}

// MARK: - 10. Pre-Release Smoke Test Doc

private func validateSmokeTest(in projectRoot: URL) {
    let docURL = projectRoot.appendingPathComponent("AppInfo/SMOKE_TEST.md")
    guard FileManager.default.fileExists(atPath: docURL.path) else {
        Diagnostics.error(
            "AppInfo/SMOKE_TEST.md not found. Ask an agent to summarize commits since the last release tag into AppInfo/SMOKE_TEST.md (see GraceAppsLibrary/Skills/PRE_RELEASE_SMOKE_TEST.md)."
        )
        return
    }
    guard let content = try? String(contentsOf: docURL, encoding: .utf8),
          !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        Diagnostics.error("\(docURL.path):1: SMOKE_TEST.md is empty.")
        return
    }

    let lower = content.lowercased()
    if !lower.contains("since tag:") {
        Diagnostics.error(
            "\(docURL.path):1: SMOKE_TEST.md must include a 'Since Tag: <tag-or-none>' line identifying the last release tag used to summarize commits."
        )
    }

    let hasChecklistItem = content.contains("- [ ]") || content.contains("- [x]") || content.contains("- [X]")
    if !hasChecklistItem {
        Diagnostics.error(
            "\(docURL.path):1: SMOKE_TEST.md must contain at least one markdown checklist item ('- [ ] ...') summarizing pre-release smoke tests."
        )
    }
}

// MARK: - 11. Watch App & Widget Translations

private func validateWatchTranslations(in projectRoot: URL, allInputFiles: [URL]) {
    let appLanguages = discoverXCStringsLanguages(in: allInputFiles, projectRoot: projectRoot)
    guard appLanguages.count > 1 else { return }

    let fm = FileManager.default
    let topEntries = (try? fm.contentsOfDirectory(
        at: projectRoot,
        includingPropertiesForKeys: [.isDirectoryKey]
    )) ?? []

    let watchDirs = topEntries.filter { url in
        let name = url.lastPathComponent
        guard !name.hasPrefix("."),
              name.localizedCaseInsensitiveContains("watch"),
              !name.localizedCaseInsensitiveContains("test"),
              !name.localizedCaseInsensitiveContains("screenshot") else {
            return false
        }
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        guard isDir else { return false }
        let children = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        return children.contains { $0.pathExtension.lowercased() == "swift" }
    }.sorted { $0.lastPathComponent < $1.lastPathComponent }

    for watchDir in watchDirs {
        let xcstringsURL = watchDir.appendingPathComponent("Localizable.xcstrings")
        guard fm.fileExists(atPath: xcstringsURL.path) else {
            Diagnostics.error(
                "\(watchDir.path):1: Watch target '\(watchDir.lastPathComponent)' is missing Localizable.xcstrings (app supports \(appLanguages.sorted().joined(separator: ", ")))."
            )
            continue
        }

        guard let data = try? Data(contentsOf: xcstringsURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = root["strings"] as? [String: Any] else {
            Diagnostics.error("\(xcstringsURL.path):1: Invalid Localizable.xcstrings JSON in \(watchDir.lastPathComponent).")
            continue
        }

        let sourceLanguage = (root["sourceLanguage"] as? String) ?? "en"
        let requiredLanguages = appLanguages.filter { $0 != sourceLanguage }.sorted()

        for (key, valueAny) in strings.sorted(by: { $0.key < $1.key }) {
            guard let entry = valueAny as? [String: Any] else { continue }
            if let shouldTranslate = entry["shouldTranslate"] as? Bool, !shouldTranslate {
                continue
            }
            let locs = entry["localizations"] as? [String: Any] ?? [:]
            let missing = requiredLanguages.filter { lang in
                guard let langEntry = locs[lang] as? [String: Any],
                      let unit = langEntry["stringUnit"] as? [String: Any],
                      let value = unit["value"] as? String else {
                    return true
                }
                return value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if !missing.isEmpty {
                Diagnostics.error(
                    "\(xcstringsURL.path):1: Key '\(key)' in \(watchDir.lastPathComponent)/Localizable.xcstrings is missing translations for: \(missing.joined(separator: ", "))."
                )
            }
        }
    }
}

// MARK: - 11b. App Brand Name Consistency (InfoPlist.xcstrings vs Watch & Localizable.xcstrings)

private func validateAppNameConsistency(in projectRoot: URL, allInputFiles: [URL]) {
    let infoPlistCatalogs = findFiles(named: "InfoPlist.xcstrings", in: allInputFiles, projectRoot: projectRoot)
        .filter { !$0.path.localizedCaseInsensitiveContains("watch") }
    guard let infoPlistURL = infoPlistCatalogs.first,
          let infoData = try? Data(contentsOf: infoPlistURL),
          let infoRoot = try? JSONSerialization.jsonObject(with: infoData) as? [String: Any],
          let infoStrings = infoRoot["strings"] as? [String: Any] else {
        return
    }

    let displayNameEntry = (infoStrings["CFBundleDisplayName"] as? [String: Any])
        ?? (infoStrings["CFBundleName"] as? [String: Any])
    guard let entry = displayNameEntry,
          let locs = entry["localizations"] as? [String: Any] else {
        return
    }

    var brandNamesByLocale: [String: String] = [:]
    for (loc, locAny) in locs {
        guard let locDict = locAny as? [String: Any],
              let unit = locDict["stringUnit"] as? [String: Any],
              let val = unit["value"] as? String else { continue }
        let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            brandNamesByLocale[loc] = trimmed
        }
    }

    let sourceLang = (infoRoot["sourceLanguage"] as? String) ?? "en"
    guard let canonicalName = brandNamesByLocale[sourceLang] ?? brandNamesByLocale["en"],
          !canonicalName.isEmpty else {
        return
    }

    let localizedLocales = brandNamesByLocale.filter { $0.value != canonicalName }
    guard !localizedLocales.isEmpty else { return }

    let catalogs = findFiles(named: "Localizable.xcstrings", in: allInputFiles, projectRoot: projectRoot)
    for catalogURL in catalogs {
        guard let data = try? Data(contentsOf: catalogURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = root["strings"] as? [String: Any],
              let brandEntry = strings[canonicalName] as? [String: Any] else {
            continue
        }
        if let shouldTranslate = brandEntry["shouldTranslate"] as? Bool, !shouldTranslate {
            Diagnostics.error(
                "\(catalogURL.path):1: Key '\(canonicalName)' has shouldTranslate=false, but InfoPlist.xcstrings localizes the app name for \(localizedLocales.keys.sorted().joined(separator: ", ")). Run GraceAppsLibrary/scripts/sync_app_name.py."
            )
            continue
        }
        let brandLocs = brandEntry["localizations"] as? [String: Any] ?? [:]
        for (loc, expectedName) in localizedLocales.sorted(by: { $0.key < $1.key }) {
            let actual = ((brandLocs[loc] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
            if actual != expectedName {
                Diagnostics.error(
                    "\(catalogURL.path):1: Key '\(canonicalName)' in locale '\(loc)' is '\(actual ?? "missing")', expected '\(expectedName)' from InfoPlist.xcstrings. Run GraceAppsLibrary/scripts/sync_app_name.py."
                )
            }
        }
    }
}

// MARK: - Helpers

private func stripComments(from source: String) -> String {
    source
        .components(separatedBy: .newlines)
        .filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return !trimmed.hasPrefix("//") && !trimmed.hasPrefix("/*") && !trimmed.hasPrefix("*")
        }
        .joined(separator: "\n")
}

private func countOccurrences(of needle: String, in text: String) -> Int {
    var count = 0
    var searchRange = text.startIndex..<text.endIndex
    while let range = text.range(of: needle, range: searchRange) {
        count += 1
        searchRange = range.upperBound..<text.endIndex
    }
    return count
}

private func captureMatches(pattern: String, in text: String) -> [String] {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return [] }
    let range = NSRange(location: 0, length: text.utf16.count)
    return regex.matches(in: text, options: [], range: range).compactMap { match in
        guard match.numberOfRanges > 1,
              let swiftRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[swiftRange])
    }
}

private func findFiles(named fileName: String? = nil, withExtension ext: String? = nil, in inputFiles: [URL], projectRoot: URL?) -> [URL] {
    var results = inputFiles.filter { url in
        if let fileName = fileName, url.lastPathComponent != fileName { return false }
        if let ext = ext, url.pathExtension != ext { return false }
        return true
    }
    if results.isEmpty, let root = projectRoot,
       let enumerator = FileManager.default.enumerator(
           at: root,
           includingPropertiesForKeys: [.isRegularFileKey],
           options: [.skipsHiddenFiles, .skipsPackageDescendants]
       ) {
        for case let url as URL in enumerator {
            if url.path.contains("/.build/") || url.path.contains("/DerivedData/") { continue }
            if let fileName = fileName, url.lastPathComponent != fileName { continue }
            if let ext = ext, url.pathExtension != ext { continue }
            results.append(url)
        }
    }
    return results
}

// MARK: - 12. GraceLaunchFlags, ScreenshotEngine & Screenshot Scripts

private func isWatchOrExtensionTarget(in swiftFiles: [URL], targetName: String) -> Bool {
    if targetName.localizedCaseInsensitiveContains("watch") ||
        targetName.localizedCaseInsensitiveContains("widget") {
        return true
    }
    return swiftFiles.contains { url in
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else { return false }
        return contents.contains("import WatchKit") || contents.contains("import WidgetKit")
    }
}

private func isTestTarget(in swiftFiles: [URL], targetName: String) -> Bool {
    targetName.hasSuffix("Tests") ||
        targetName.hasSuffix("UITests") ||
        swiftFiles.contains { $0.path.contains("/Tests/") }
}

private func hasScreenshotsConfigFile(in projectRoot: URL?) -> Bool {
    guard let root = projectRoot else { return false }
    let fm = FileManager.default
    return fm.fileExists(atPath: root.appendingPathComponent("Marketing/screenshots.json").path) ||
        fm.fileExists(atPath: root.appendingPathComponent("screenshots.json").path)
}

private func validateLaunchFlags(in swiftFiles: [URL], targetName: String) {
    guard !isTestTarget(in: swiftFiles, targetName: targetName) else { return }
    guard targetName != "GraceAppsLibrary" &&
        targetName != "GraceAppsLibraryCore" &&
        targetName != "GraceAppsLibraryDebug" &&
        targetName != "GraceAppsLibraryWatch" else {
        return
    }

    let argPattern = #"(?:ProcessInfo\.processInfo\.arguments|CommandLine\.arguments|\barguments|\bargs)\s*\.contains\s*\(\s*"([^"]+)"\s*\)"#
    let envPattern = #"(?:ProcessInfo\.processInfo\.environment|\benvironment|\benv)\s*\[\s*"([^"]+)"\s*\]"#
    let mockFlagFamilyPattern = #"(?i)^-?(?:use_?mock_?data|enable_?mock_?data|enable_?screenshot_?mock_?data|mock_?data|screenshot_?preset|screenshot_?capture|is_?screenshot_?active|live_?screenshot_?mode|.*_use_?mock_?data)$"#
    let uiTestFlagPattern = #"(?i)ui_?test"#

    for fileURL in swiftFiles {
        guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
        let stripped = stripComments(from: contents)
        let lines = stripped.components(separatedBy: .newlines)

        for (index, line) in lines.enumerated() {
            for flag in regexCaptures(pattern: argPattern, in: line) + regexCaptures(pattern: envPattern, in: line) {
                if flag.range(of: mockFlagFamilyPattern, options: .regularExpression) != nil {
                    Diagnostics.error(
                        "\(fileURL.path):\(index + 1): Use GraceLaunchFlags.isMockDataModeActive() / isScreenshotCaptureActive() instead of checking launch flag '\(flag)' directly."
                    )
                }
            }
        }

        validateUseMockDataBodies(in: stripped, fileURL: fileURL, uiTestFlagPattern: uiTestFlagPattern)
    }
}

private func regexCaptures(pattern: String, in text: String) -> [String] {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
    return regex.matches(in: text, range: nsRange).compactMap { match in
        guard match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }
}

private func validateUseMockDataBodies(in stripped: String, fileURL: URL, uiTestFlagPattern: String) {
    let declPattern = #"\b(?:static|class|public|internal|private|fileprivate|\s)*(?:var\s+useMockData\b|func\s+shouldUseMockData\b)"#
    guard let declRegex = try? NSRegularExpression(pattern: declPattern) else { return }
    let nsRange = NSRange(stripped.startIndex..<stripped.endIndex, in: stripped)

    for match in declRegex.matches(in: stripped, range: nsRange) {
        guard let declStart = Range(match.range, in: stripped)?.lowerBound else { continue }
        let afterDecl = stripped[declStart...]
        guard let braceStart = afterDecl.firstIndex(of: "{") else { continue }

        var depth = 0
        var braceEnd: String.Index?
        var idx = braceStart
        while idx < stripped.endIndex {
            let ch = stripped[idx]
            if ch == "{" { depth += 1 }
            else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    braceEnd = stripped.index(after: idx)
                    break
                }
            }
            idx = stripped.index(after: idx)
        }
        guard let endIndex = braceEnd else { continue }
        let body = String(stripped[braceStart..<endIndex])

        // Stored/constant fallback `= false` has no `{`, so every block here is a getter or helper body.
        let lineNumber = stripped[..<declStart].components(separatedBy: .newlines).count
        if !body.contains("GraceLaunchFlags.isMockDataModeActive") {
            Diagnostics.error(
                "\(fileURL.path):\(lineNumber): Delegate useMockData / shouldUseMockData directly to GraceLaunchFlags.isMockDataModeActive(...)."
            )
        } else if body.contains("||") ||
            body.range(of: #""[^"]+""#, options: .regularExpression) != nil ||
            body.range(of: uiTestFlagPattern, options: .regularExpression) != nil {
            Diagnostics.error(
                "\(fileURL.path):\(lineNumber): Do not add custom flag literals or '||' fallbacks in useMockData / shouldUseMockData; delegate solely to GraceLaunchFlags.isMockDataModeActive(...)."
            )
        }
    }
}

private func validateScreenshotEngine(
    in swiftFiles: [URL],
    projectRoot: URL?,
    targetName: String
) {
    guard !isTestTarget(in: swiftFiles, targetName: targetName),
          !isWatchOrExtensionTarget(in: swiftFiles, targetName: targetName) else {
        return
    }

    let hasConfig = hasScreenshotsConfigFile(in: projectRoot)
    var usesDebugModule = false
    var hasEngineSubclass = false
    var hasCoordinationModifier = false
    var firstScreenshotFile: URL? = nil

    for fileURL in swiftFiles {
        guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
        let stripped = stripComments(from: contents)

        if stripped.contains("import GraceAppsLibraryDebug") {
            usesDebugModule = true
        }
        if stripped.contains(": ScreenshotEngine<") {
            hasEngineSubclass = true
            firstScreenshotFile = firstScreenshotFile ?? fileURL
        }
        if stripped.contains(".screenshotTabCoordination(") || stripped.contains(".screenshotDestination(") {
            hasCoordinationModifier = true
        }

        if stripped.contains("ScreenshotDemoManager") ||
            stripped.contains("ScreenshotMockDataManager") ||
            stripped.contains("ScreenshotPresetProvider") {
            firstScreenshotFile = firstScreenshotFile ?? fileURL
        }

        if stripped.range(of: #"\bScreenshotMockDataManager\b"#, options: .regularExpression) != nil {
            Diagnostics.error(
                "\(fileURL.path):1: Merge ScreenshotMockDataManager into ScreenshotDemoManager using ScreenshotMockDataSeeding from GraceAppsLibraryDebug."
            )
        }

        if countOccurrences(of: "class ScreenshotDemoManager", in: contents) > 1 {
            Diagnostics.error(
                "\(fileURL.path):1: Remove duplicate #else Release stub for ScreenshotDemoManager; ScreenshotEngine and .screenshotTabCoordination are already Release no-ops in GraceAppsLibraryDebug."
            )
        }

        if stripped.contains("ScreenshotPresetProvider"),
           stripped.range(of: #"static\s+func\s+from\s*\(\s*token\s*:"#, options: .regularExpression) != nil {
            Diagnostics.error(
                "\(fileURL.path):1: Remove custom static func from(token:); define var aliases: [String] on your ScreenshotPresetProvider instead."
            )
        }

        if stripped.contains(": ScreenshotEngine<") {
            if stripped.contains("UniversalPurchaseCoordinator.shared.setStoreStatus(") {
                Diagnostics.error(
                    "\(fileURL.path):1: Use makeEntitlementOverrideBinding() bound to UniversalPurchaseCoordinator.shared.debugOverride instead of calling setStoreStatus(...) in ScreenshotEngine subclasses."
                )
            }
            let touchesStoreContext = stripped.contains("ModelContext") ||
                stripped.contains("NSManagedObjectContext") ||
                stripped.contains("FetchDescriptor") ||
                stripped.contains("NSFetchRequest")
            if touchesStoreContext && !stripped.contains("override func makeStoreSafety(") {
                Diagnostics.error(
                    "\(fileURL.path):1: Override makeStoreSafety() returning .swiftData(...) or .coreData(...) on your ScreenshotEngine subclass to protect persistent stores."
                )
            }
        }
    }

    guard hasConfig || firstScreenshotFile != nil else { return }

    let anchorPath = (firstScreenshotFile?.path) ?? projectRoot?.appendingPathComponent("Marketing/screenshots.json").path ?? targetName
    if !usesDebugModule {
        Diagnostics.error(
            "\(anchorPath):1: App uses screenshots/ScreenshotDemoManager but does not import GraceAppsLibraryDebug. Link GraceAppsLibraryDebug and migrate to ScreenshotEngine."
        )
    }
    if !hasEngineSubclass {
        Diagnostics.error(
            "\(anchorPath):1: App uses screenshots/ScreenshotDemoManager but does not subclass ScreenshotEngine<Preset> from GraceAppsLibraryDebug."
        )
    }
    if hasEngineSubclass && !hasCoordinationModifier {
        Diagnostics.error(
            "\(anchorPath):1: Subclasses ScreenshotEngine<...> without mounting .screenshotTabCoordination(...) or .screenshotDestination(...) in SwiftUI."
        )
    }
}

private func validateScreenshotScripts(in projectRoot: URL, targetName: String, swiftFiles: [URL]) {
    guard !isTestTarget(in: swiftFiles, targetName: targetName),
          !isWatchOrExtensionTarget(in: swiftFiles, targetName: targetName),
          hasScreenshotsConfigFile(in: projectRoot) else {
        return
    }

    let fm = FileManager.default
    let scriptDirs = ["Scripts", "scripts"].map { projectRoot.appendingPathComponent($0) }
        .filter { dir in
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: dir.path, isDirectory: &isDir) && isDir.boolValue
        }

    let runnerCandidates = scriptDirs.map { $0.appendingPathComponent("screenshots.sh") }
        .filter { fm.fileExists(atPath: $0.path) }

    guard let mainRunner = runnerCandidates.first else {
        Diagnostics.error(
            "\(projectRoot.path):1: Found screenshots.json, but Scripts/screenshots.sh (or scripts/screenshots.sh) delegating to GraceAppsLibrary/scripts/screenshots.sh is missing."
        )
        return
    }

    if let content = try? String(contentsOf: mainRunner, encoding: .utf8),
       !content.contains("GraceAppsLibrary") {
        Diagnostics.error(
            "\(mainRunner.path):1: screenshots.sh must delegate to GraceAppsLibrary/scripts/screenshots.sh rather than reimplementing capture/render locally."
        )
    }

    for dir in scriptDirs {
        for redundantName in [
            "capture_screenshots.sh",
            "generate_screenshots.sh",
            "build_screenshots_html.py",
            "generate_watch_screenshots.py",
            "render_from_html.py"
        ] {
            let scriptFile = dir.appendingPathComponent(redundantName)
            if fm.fileExists(atPath: scriptFile.path) {
                Diagnostics.error(
                    "\(scriptFile.path):1: Remove redundant \(redundantName); use a single Scripts/screenshots.sh (or scripts/screenshots.sh) delegating to GraceAppsLibrary/scripts/screenshots.sh."
                )
            }
        }
    }
}

private func validateMockAssetExclusions(in projectRoot: URL, targetName: String, swiftFiles: [URL]) {
    guard !isTestTarget(in: swiftFiles, targetName: targetName),
          !isWatchOrExtensionTarget(in: swiftFiles, targetName: targetName) else {
        return
    }

    let fm = FileManager.default
    guard let rootContents = try? fm.contentsOfDirectory(at: projectRoot, includingPropertiesForKeys: nil) else {
        return
    }

    let pbxprojURL = rootContents
        .filter { $0.pathExtension == "xcodeproj" }
        .map { $0.appendingPathComponent("project.pbxproj") }
        .first { fm.fileExists(atPath: $0.path) }

    guard let pbxprojURL,
          let pbxprojContent = try? String(contentsOf: pbxprojURL, encoding: .utf8) else {
        return
    }

    let excludedDirs: Set<String> = [".git", ".build", "DerivedData", "Marketing", "fastlane", "Scripts", "scripts"]
    guard let enumerator = fm.enumerator(
        at: projectRoot,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
    ) else {
        return
    }

    let hasExclusionSetting = pbxprojContent.contains("EXCLUDED_SOURCE_FILE_NAMES[arch=*]")

    for case let url as URL in enumerator {
        let name = url.lastPathComponent
        if excludedDirs.contains(name) || name.hasSuffix("Tests") || name.hasSuffix("UITests") {
            enumerator.skipDescendants()
            continue
        }

        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        guard isDir else { continue }

        let isDebugCatalog = name.hasSuffix(".xcassets") && name.localizedCaseInsensitiveContains("Debug")
        let isMockImagesDir = name == "MockImages" && url.path.contains(".xcassets/")
        let isDemoPhotoSet = name.hasPrefix("DemoPhoto") && name.hasSuffix(".imageset") && url.path.contains(".xcassets/")

        if isDebugCatalog {
            if !hasExclusionSetting || !pbxprojContent.contains(name) {
                Diagnostics.warning(
                    "\(url.path):1: Debug asset catalog '\(name)' is not excluded from Release builds via EXCLUDED_SOURCE_FILE_NAMES[arch=*] in \(pbxprojURL.lastPathComponent)."
                )
            }
            enumerator.skipDescendants()
        } else if (isMockImagesDir || isDemoPhotoSet) && !url.path.localizedCaseInsensitiveContains("Debug.xcassets") {
            Diagnostics.warning(
                "\(url.path):1: Mock asset '\(name)' is inside a non-Debug asset catalog; move it to AssetsDebug.xcassets and exclude AssetsDebug.xcassets via EXCLUDED_SOURCE_FILE_NAMES[arch=*] in \(pbxprojURL.lastPathComponent)."
            )
            enumerator.skipDescendants()
        }
    }
}

private func validateNoAppGemfile(in projectRoot: URL, targetName: String, swiftFiles: [URL]) {
    guard !isTestTarget(in: swiftFiles, targetName: targetName),
          !isWatchOrExtensionTarget(in: swiftFiles, targetName: targetName) else {
        return
    }

    let fm = FileManager.default
    for name in ["Gemfile", "Gemfile.lock"] {
        let fileURL = projectRoot.appendingPathComponent(name)
        if fm.fileExists(atPath: fileURL.path) {
            Diagnostics.warning(
                "\(fileURL.path):1: Remove '\(name)' from app repo; Fastlane and Ruby dependencies are managed centrally by GraceAppsLibrary workflows."
            )
        }
    }
}

// MARK: - 13. GitHub Actions Workflows

private func validateXcodeCloudPluginTrust(in projectRoot: URL, targetName: String, swiftFiles: [URL]) {
    guard !isTestTarget(in: swiftFiles, targetName: targetName),
          !isWatchOrExtensionTarget(in: swiftFiles, targetName: targetName) else {
        return
    }

    let fm = FileManager.default
    let postCloneScript = projectRoot.appendingPathComponent("ci_scripts/ci_post_clone.sh")
    guard fm.fileExists(atPath: postCloneScript.path) else {
        Diagnostics.error(
            "\(projectRoot.path):1: Missing ci_scripts/ci_post_clone.sh. Xcode Cloud requires 'defaults write com.apple.dt.Xcode IDESkipPackagePluginFingerprintValidatation -bool YES' so GALValidatorPlugin can run."
        )
        return
    }

    if !fm.isExecutableFile(atPath: postCloneScript.path) {
        Diagnostics.error(
            "\(postCloneScript.path):1: ci_scripts/ci_post_clone.sh is not executable. Run 'chmod +x ci_scripts/ci_post_clone.sh'."
        )
    }

    let content = (try? String(contentsOf: postCloneScript, encoding: .utf8)) ?? ""
    if !content.contains("IDESkipPackagePluginFingerprintValidatation") {
        Diagnostics.error(
            "\(postCloneScript.path):1: ci_scripts/ci_post_clone.sh must set 'defaults write com.apple.dt.Xcode IDESkipPackagePluginFingerprintValidatation -bool YES' so Xcode Cloud enables GALValidatorPlugin."
        )
    }
}

private func validateGitHubWorkflows(in projectRoot: URL, targetName: String, swiftFiles: [URL]) {
    guard !isTestTarget(in: swiftFiles, targetName: targetName),
          !isWatchOrExtensionTarget(in: swiftFiles, targetName: targetName) else {
        return
    }

    let fm = FileManager.default
    let workflowsDir = projectRoot.appendingPathComponent(".github/workflows")
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: workflowsDir.path, isDirectory: &isDir), isDir.boolValue else {
        Diagnostics.error(
            "\(projectRoot.path):1: Missing .github/workflows directory. Add GraceAppsLibrary GitHub Actions workflows (trigger-xcode-cloud.yml, and sync-appstore.yml / sync-iaps.yml when Fastlane is configured)."
        )
        return
    }

    validateWorkflowFile(
        candidates: ["trigger-xcode-cloud.yml"],
        reusableWorkflow: "GraceAppsLibrary/.github/workflows/trigger-xcode-cloud.yml",
        missingMessage: "\(workflowsDir.path):1: Missing .github/workflows/trigger-xcode-cloud.yml delegating to higracehuang/GraceAppsLibrary/.github/workflows/trigger-xcode-cloud.yml@main.",
        in: workflowsDir
    )

    let hasFastlaneStoreSync = fm.fileExists(atPath: projectRoot.appendingPathComponent("fastlane/Fastfile").path) ||
        fm.fileExists(atPath: projectRoot.appendingPathComponent("fastlane/metadata").path) ||
        hasScreenshotsConfigFile(in: projectRoot)
    if hasFastlaneStoreSync {
        validateWorkflowFile(
            candidates: ["sync-appstore.yml", "sync_app_store_connect.yml"],
            reusableWorkflow: "GraceAppsLibrary/.github/workflows/sync-appstore.yml",
            missingMessage: "\(workflowsDir.path):1: Fastlane / screenshots are configured, but .github/workflows/sync-appstore.yml is missing.",
            skipReferenceFor: ["sync_app_store_connect.yml"],
            in: workflowsDir
        )
        validateFastfileLane(
            laneName: "upload_marketing",
            in: projectRoot
        )

        let hasExportScript = fm.fileExists(atPath: projectRoot.appendingPathComponent("scripts/export_to_fastlane.py").path) ||
            fm.fileExists(atPath: projectRoot.appendingPathComponent("Scripts/export_to_fastlane.py").path)
        let hasFastlaneMetadata = fm.fileExists(atPath: projectRoot.appendingPathComponent("fastlane/metadata").path)
        if !hasExportScript && !hasFastlaneMetadata {
            Diagnostics.error(
                "\(projectRoot.path):1: Fastlane store sync is configured without Scripts/export_to_fastlane.py, so fastlane/metadata/ must exist (run ./Scripts/screenshots.sh fastlane)."
            )
        }
    }

    let usesPurchaseCoordinator = swiftFiles.contains { fileURL in
        guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { return false }
        return stripComments(from: contents).contains("UniversalPurchaseCoordinator")
    }
    let hasIAPsDir = fm.fileExists(atPath: projectRoot.appendingPathComponent("fastlane/iaps").path)
    if usesPurchaseCoordinator || hasIAPsDir {
        validateWorkflowFile(
            candidates: ["sync-iaps.yml"],
            reusableWorkflow: "GraceAppsLibrary/.github/workflows/sync-iaps.yml",
            missingMessage: "\(workflowsDir.path):1: In-app purchases are configured, but .github/workflows/sync-iaps.yml is missing.",
            in: workflowsDir
        )
        validateFastfileLane(
            laneName: "update_iap_names",
            in: projectRoot
        )
    }
}

private func validateFastfileLane(laneName: String, in projectRoot: URL) {
    let fm = FileManager.default
    let fastfileURL = projectRoot.appendingPathComponent("fastlane/Fastfile")
    guard fm.fileExists(atPath: fastfileURL.path),
          let content = try? String(contentsOf: fastfileURL, encoding: .utf8) else {
        Diagnostics.error(
            "\(projectRoot.path):1: Missing fastlane/Fastfile importing GraceAppsLibrary/fastlane/Fastfile or defining 'lane :\(laneName)'."
        )
        return
    }
    let importsGALFastfile = content.contains("GraceAppsLibrary") && content.contains("fastlane/Fastfile")
    let definesLane = content.range(of: #"\blane\s+:"# + NSRegularExpression.escapedPattern(for: laneName) + #"\b"#, options: .regularExpression) != nil
    if !importsGALFastfile && !definesLane {
        Diagnostics.error(
            "\(fastfileURL.path):1: fastlane/Fastfile must import GraceAppsLibrary/fastlane/Fastfile or define 'lane :\(laneName)' for GitHub Actions workflows."
        )
    }
}

private func validateWorkflowFile(
    candidates: [String],
    reusableWorkflow: String,
    missingMessage: String,
    skipReferenceFor: Set<String> = [],
    in workflowsDir: URL
) {
    let fm = FileManager.default
    guard let matchedName = candidates.first(where: { fm.fileExists(atPath: workflowsDir.appendingPathComponent($0).path) }) else {
        Diagnostics.error(missingMessage)
        return
    }
    guard !skipReferenceFor.contains(matchedName) else { return }

    let workflowURL = workflowsDir.appendingPathComponent(matchedName)
    if let content = try? String(contentsOf: workflowURL, encoding: .utf8),
       !content.contains(reusableWorkflow) {
        Diagnostics.error(
            "\(workflowURL.path):1: \(matchedName) must delegate to higracehuang/\(reusableWorkflow)@main."
        )
    }
}

// MARK: - 14. Test Speed & Test Plan Setup

private func validateTestConfiguration(in projectRoot: URL, targetName: String, swiftFiles: [URL]) {
    guard !isTestTarget(in: swiftFiles, targetName: targetName),
          !isWatchOrExtensionTarget(in: swiftFiles, targetName: targetName) else {
        return
    }

    let fm = FileManager.default
    let topEntries = (try? fm.contentsOfDirectory(
        at: projectRoot,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
    )) ?? []

    let testDirs = topEntries.filter { url in
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let name = url.lastPathComponent
        return isDir && !name.hasSuffix("UITests") && (name.hasSuffix("Tests") || name == "Tests")
    }
    let uiTestDirs = topEntries.filter { url in
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        return isDir && url.lastPathComponent.hasSuffix("UITests")
    }

    guard !testDirs.isEmpty || !uiTestDirs.isEmpty else { return }

    // 1. Validate scheme TestAction settings (no inherited CoreData debug logging) and test plan split
    let schemesDirs = topEntries
        .filter { $0.pathExtension == "xcodeproj" || $0.pathExtension == "xcworkspace" }
        .map { $0.appendingPathComponent("xcshareddata/xcschemes") }

    let schemeURLs: [URL] = schemesDirs.flatMap { dir -> [URL] in
        let entries = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return entries.filter { $0.pathExtension == "xcscheme" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    let xctestplanURLs = findFiles(withExtension: "xctestplan", in: [], projectRoot: projectRoot)
    let xctestplansByName: [String: URL] = Dictionary(
        xctestplanURLs.map { ($0.lastPathComponent, $0) },
        uniquingKeysWith: { first, _ in first }
    )

    for schemeURL in schemeURLs {
        guard let xml = try? String(contentsOf: schemeURL, encoding: .utf8) else { continue }
        validateSchemeTestAction(
            xml: xml,
            schemeURL: schemeURL,
            hasUITests: !uiTestDirs.isEmpty,
            xctestplansByName: xctestplansByName
        )
    }

    if !uiTestDirs.isEmpty && xctestplanURLs.isEmpty {
        let names = uiTestDirs.map { $0.lastPathComponent }.sorted().joined(separator: ", ")
        Diagnostics.error(
            "\(projectRoot.path):1: Project has UI tests (\(names)), but no *.xctestplan files. Create a unit-only default .xctestplan (debuggerEnabled: false) and a separate all-tests .xctestplan."
        )
    }

    for planURL in xctestplanURLs {
        validateTestPlanOptions(planURL: planURL)
    }

    // 2. Require GraceLaunchFlags.isUnitTestingActive() guard on @main App when unit tests exist
    if !testDirs.isEmpty {
        var mainEntryFile: URL? = nil
        var hasUnitTestGuard = false
        for fileURL in swiftFiles {
            guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let stripped = stripComments(from: contents)
            if stripped.contains("@main") {
                mainEntryFile = fileURL
            }
            if stripped.contains("GraceLaunchFlags.isUnitTestingActive") ||
               stripped.contains("XCTestConfigurationFilePath") {
                hasUnitTestGuard = true
            }
        }
        if let entryFile = mainEntryFile, !hasUnitTestGuard {
            Diagnostics.error(
                "\(entryFile.path):1: Guard @main App / AppDelegate startup with GraceLaunchFlags.isUnitTestingActive() (skip SDK setup, return EmptyView(), and use in-memory persistence) so unit tests do not boot the full app."
            )
        }
    }

    // 3. Reject slow boilerplate launch tests in *UITests
    for uiDir in uiTestDirs {
        guard let enumerator = fm.enumerator(at: uiDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            continue
        }
        for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
            guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let stripped = stripComments(from: contents)
            if stripped.contains("XCTApplicationLaunchMetric") {
                Diagnostics.error(
                    "\(fileURL.path):1: Remove boilerplate XCTApplicationLaunchMetric() from UI tests; it launches the app 5 times per run."
                )
            }
            if stripped.range(
                of: #"runsForEachTargetApplicationUIConfiguration\s*:\s*Bool\s*\{\s*(?:return\s+)?true\s*\}"#,
                options: .regularExpression
            ) != nil {
                Diagnostics.error(
                    "\(fileURL.path):1: Remove boilerplate runsForEachTargetApplicationUIConfiguration = true from UI tests; it launches the app repeatedly per UI configuration."
                )
            }
        }
    }
}

private func validateSchemeTestAction(
    xml: String,
    schemeURL: URL,
    hasUITests: Bool,
    xctestplansByName: [String: URL]
) {
    // Check if TestAction inherits LaunchAction CoreData debug args
    if let testActionRange = xml.range(of: #"<TestAction\b[\s\S]*?</TestAction>"#, options: .regularExpression),
       let launchActionRange = xml.range(of: #"<LaunchAction\b[\s\S]*?</LaunchAction>"#, options: .regularExpression) {
        let testActionXML = String(xml[testActionRange])
        let launchActionXML = String(xml[launchActionRange])

        let inheritsLaunchArgs = testActionXML.contains(#"shouldUseLaunchSchemeArgsEnv = "YES""#)
        let hasCoreDataDebugArgs = launchActionXML.contains("-com.apple.CoreData.SQLDebug") ||
            launchActionXML.contains("-com.apple.CoreData.ConcurrencyDebug") ||
            launchActionXML.contains("-com.apple.CoreData.CloudKitDebug")
        if inheritsLaunchArgs && hasCoreDataDebugArgs {
            Diagnostics.error(
                "\(schemeURL.path):1: TestAction has shouldUseLaunchSchemeArgsEnv='YES' while LaunchAction enables CoreData debug logging. Set shouldUseLaunchSchemeArgsEnv='NO' on TestAction."
            )
        }

        // If this scheme tests UI tests, require <TestPlans> with a default plan that disables UITests
        let referencesUITests = testActionXML.contains("UITests")
        if hasUITests && referencesUITests {
            let planRefs = captureMatches(
                pattern: #"<TestPlanReference[^>]*reference\s*=\s*"container:([^"]+\.xctestplan)""#,
                in: testActionXML
            )
            if planRefs.isEmpty {
                Diagnostics.error(
                    "\(schemeURL.path):1: Scheme includes UI tests without <TestPlans>. Add a unit-only default .xctestplan and a separate all-tests .xctestplan."
                )
            } else {
                let defaultRef = findDefaultTestPlanReference(in: testActionXML) ?? planRefs[0]
                let planFileName = URL(fileURLWithPath: defaultRef).lastPathComponent
                if let planURL = xctestplansByName[planFileName] {
                    validateDefaultTestPlanDisablesUITests(planURL: planURL)
                }
            }
        }
    }
}

private func findDefaultTestPlanReference(in testActionXML: String) -> String? {
    let tagPattern = #"<TestPlanReference\b[^>]*>"#
    guard let regex = try? NSRegularExpression(pattern: tagPattern, options: []) else { return nil }
    let range = NSRange(location: 0, length: testActionXML.utf16.count)
    for match in regex.matches(in: testActionXML, options: [], range: range) {
        guard let swiftRange = Range(match.range, in: testActionXML) else { continue }
        let tag = String(testActionXML[swiftRange])
        if tag.contains(#"default = "YES""#) || tag.contains(#"default="YES""#) {
            if let ref = captureMatches(pattern: #"reference\s*=\s*"container:([^"]+\.xctestplan)""#, in: tag).first {
                return ref
            }
        }
    }
    return nil
}

private func validateTestPlanOptions(planURL: URL) {
    guard let data = try? Data(contentsOf: planURL),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        Diagnostics.error("\(planURL.path):1: Invalid JSON in test plan \(planURL.lastPathComponent).")
        return
    }
    let defaultOptions = root["defaultOptions"] as? [String: Any]
    let debuggerEnabled = defaultOptions?["debuggerEnabled"] as? Bool
    if debuggerEnabled != false {
        Diagnostics.error(
            "\(planURL.path):1: Set defaultOptions.debuggerEnabled to false in \(planURL.lastPathComponent) to skip LLDB attach overhead during test launches."
        )
    }
}

private func validateDefaultTestPlanDisablesUITests(planURL: URL) {
    guard let data = try? Data(contentsOf: planURL),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let targets = root["testTargets"] as? [[String: Any]] else {
        return
    }
    for entry in targets {
        let name = ((entry["target"] as? [String: Any])?["name"] as? String) ?? ""
        guard name.hasSuffix("UITests") else { continue }
        let enabled = (entry["enabled"] as? Bool) ?? true
        if enabled {
            Diagnostics.error(
                "\(planURL.path):1: Default test plan '\(planURL.lastPathComponent)' has UI test target '\(name)' enabled. Disable UI tests (\"enabled\": false) in the default unit-test plan."
            )
        }
    }
}
