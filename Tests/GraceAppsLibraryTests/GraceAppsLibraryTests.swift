import XCTest
import SwiftUI
@testable import GraceAppsLibrary

final class GraceAppsLibraryTests: XCTestCase {
    func testGetAllApps() {
        let apps = GraceAppsManager.getAllApps()
        XCTAssertEqual(apps.count, 12, "Should return all 12 apps")
        
        // Test first app
        let tallyCoin = apps.first { $0.appId == "id1633932632" }
        XCTAssertNotNil(tallyCoin)
        XCTAssertEqual(tallyCoin?.iconName, "TallyCoinIcon")
        XCTAssertEqual(tallyCoin?.appStoreUrl.absoluteString, "https://apps.apple.com/app/id1633932632")
        
        // Test last app
        let chartyBee = apps.first { $0.appId == "id6740661428" }
        XCTAssertNotNil(chartyBee)
        XCTAssertEqual(chartyBee?.iconName, "ChartYBeeIcon")
        XCTAssertEqual(chartyBee?.appStoreUrl.absoluteString, "https://apps.apple.com/app/id6740661428")
    }
    
    func testGetAllAppsWithExclusion() {
        let apps = GraceAppsManager.getAllApps(excluding: "id1633932632")
        XCTAssertEqual(apps.count, 11, "Should return 11 apps when excluding one")
        XCTAssertNil(apps.first { $0.appId == "id1633932632" }, "Excluded app should not be present")
    }
    
    func testGetAppStoreUrl() {
        // Test existing app
        let tallyUrl = GraceAppsManager.getAppStoreUrl(for: "id1633932632")
        XCTAssertNotNil(tallyUrl)
        XCTAssertEqual(tallyUrl?.absoluteString, "https://apps.apple.com/app/id1633932632")
        
        // Test non-existing app
        let nonExistingUrl = GraceAppsManager.getAppStoreUrl(for: "nonexisting")
        XCTAssertNil(nonExistingUrl)
    }
    
    func testLocalizations() throws {
        let apps = GraceAppsManager.getAllApps()
        let tallyCoin = try XCTUnwrap(apps.first { $0.appId == "id1633932632" })
        let chartyBee = try XCTUnwrap(apps.first { $0.appId == "id6740661428" })
        
        // Test English
        XCTAssertEqual(tallyCoin.localizedName, "TallyCoin")
        XCTAssertTrue(tallyCoin.localizedDescription.contains("tracking chores and rewards"))
        XCTAssertEqual(chartyBee.localizedName, "ChartyBee")
        XCTAssertTrue(chartyBee.localizedDescription.contains("track many little things in life"))
        
        // Test StitchTally name
        let stitchTally = try XCTUnwrap(apps.first { $0.appId == "id6738016114" })
        XCTAssertEqual(stitchTally.localizedName, "StitchTally")
        
        // Test Japanese
        let jaLocale = Locale(identifier: "ja")
        XCTAssertEqual(tallyCoin.localizedName(for: jaLocale), "TallyCoin タリーコイン")
        XCTAssertTrue(tallyCoin.localizedDescription(for: jaLocale).contains("家事や報酬を追跡"))
        XCTAssertEqual(chartyBee.localizedName(for: jaLocale), "ChartyBee チャーティービー")
        XCTAssertTrue(chartyBee.localizedDescription(for: jaLocale).contains("小さなトラッキングアプリ"))
        
        // Test Chinese
        let zhLocale = Locale(identifier: "zh-Hans")
        XCTAssertEqual(tallyCoin.localizedName(for: zhLocale), "TallyCoin 劳动就打赏")
        XCTAssertTrue(tallyCoin.localizedDescription(for: zhLocale).contains("追踪家务和奖励"))
        XCTAssertEqual(chartyBee.localizedName(for: zhLocale), "ChartyBee 图表小蜜蜂")
        XCTAssertTrue(chartyBee.localizedDescription(for: zhLocale).contains("点点滴滴"))
        
        // Test German
        let deLocale = Locale(identifier: "de")
        XCTAssertEqual(tallyCoin.localizedName(for: deLocale), "TallyCoin")
        XCTAssertTrue(tallyCoin.localizedDescription(for: deLocale).contains("Verfolgung von Aufgaben und Belohnungen"))
        XCTAssertEqual(chartyBee.localizedName(for: deLocale), "ChartyBee")
        XCTAssertTrue(chartyBee.localizedDescription(for: deLocale).contains("Kleine Tracking-App"))
        
        // Test Spanish
        let esLocale = Locale(identifier: "es")
        XCTAssertEqual(tallyCoin.localizedName(for: esLocale), "TallyCoin")
        XCTAssertTrue(tallyCoin.localizedDescription(for: esLocale).contains("registro de las tareas del hogar y las recompensas"))
        XCTAssertEqual(chartyBee.localizedName(for: esLocale), "ChartyBee")
        XCTAssertTrue(chartyBee.localizedDescription(for: esLocale).contains("pequeña app para llevar un registro"))

        // Test French
        let frLocale = Locale(identifier: "fr")
        XCTAssertEqual(tallyCoin.localizedName(for: frLocale), "TallyCoin")
        XCTAssertTrue(tallyCoin.localizedDescription(for: frLocale).contains("suivre les corvées et les récompenses"))
        XCTAssertEqual(chartyBee.localizedName(for: frLocale), "ChartyBee")
        XCTAssertTrue(chartyBee.localizedDescription(for: frLocale).contains("petits riens du quotidien"))
        
        // Test Dial In Espresso
        let dialInEspresso = try XCTUnwrap(apps.first { $0.appId == "id6752831404" })
        XCTAssertEqual(dialInEspresso.localizedName(for: deLocale), "Dial In Espresso")
        XCTAssertTrue(dialInEspresso.localizedDescription(for: deLocale).contains("Einfache App"))
        XCTAssertEqual(dialInEspresso.localizedName(for: esLocale), "Dial In Espresso")
        XCTAssertTrue(dialInEspresso.localizedDescription(for: esLocale).contains("granos y extracciones"))
        XCTAssertEqual(dialInEspresso.localizedName(for: frLocale), "Dial In Espresso")
        XCTAssertTrue(dialInEspresso.localizedDescription(for: frLocale).contains("grains et vos expressos"))
        
        // Test Dial In Pourovers
        let dialInPourOver = try XCTUnwrap(apps.first { $0.appId == "id6812539084" })
        XCTAssertEqual(dialInPourOver.localizedName(for: deLocale), "Dial In Pourovers")
        XCTAssertTrue(dialInPourOver.localizedDescription(for: deLocale).contains("Brühjournal"))
        XCTAssertEqual(dialInPourOver.localizedName(for: esLocale), "Dial In Pourovers")
        XCTAssertTrue(dialInPourOver.localizedDescription(for: esLocale).contains("Diario privado"))
        XCTAssertEqual(dialInPourOver.localizedName(for: frLocale), "Dial In Pourovers")
        XCTAssertTrue(dialInPourOver.localizedDescription(for: frLocale).contains("Carnet d'infusion privé"))
    }
    
    func testAllAppsHaveAllLocalizations() {
        let apps = GraceAppsManager.getAllApps()
        let locales = ["en", "de", "ja", "zh-Hans", "es", "fr"]
        
        let sharedKeys = [
            Constants.StringKeys.feedbackMessage,
            Constants.StringKeys.feedbackAppreciation,
            Constants.StringKeys.feedbackSignature,
            Constants.StringKeys.feedbackTitle,
            Constants.StringKeys.otherAppsByGrace,
            Constants.StringKeys.otherAppsBuiltByGrace,
            Constants.StringKeys.appsIntroduction,
            Constants.StringKeys.labelNew,
            Constants.StringKeys.labelGet
        ]
        
        for localeId in locales {
            let bundlePath = Bundle.module.path(forResource: localeId, ofType: "lproj")
            let bundle = bundlePath.flatMap { Bundle(path: $0) }
            XCTAssertNotNil(bundle, "Bundle for locale \(localeId) should exist")
            
            guard let langBundle = bundle else { continue }
            
            // Check apps
            for app in apps {
                let name = langBundle.localizedString(forKey: app.name, value: nil, table: nil)
                let description = langBundle.localizedString(forKey: app.shortDescription, value: nil, table: nil)
                
                XCTAssertNotEqual(name, app.name, "Missing name translation for \(app.appId) in \(localeId)")
                XCTAssertNotEqual(description, app.shortDescription, "Missing description translation for \(app.appId) in \(localeId)")
            }
            
            // Check shared keys
            for key in sharedKeys {
                let localized = langBundle.localizedString(forKey: key, value: nil, table: nil)
                XCTAssertNotEqual(localized, key, "Missing shared translation for key '\(key)' in \(localeId)")
            }
        }
    }

    func testReplacingAppName() {
        let bundle = Bundle.main
        // When localizedName differs from canonicalName (e.g., zh-Hans "读书计时器" vs "ReadingClock")
        let replaced = bundle.replacingAppName(
            in: "Open ReadingClock on your Apple Watch or upgrade to ReadingClock Pro.",
            canonicalName: "ReadingClock",
            localizedName: "读书计时器"
        )
        XCTAssertEqual(replaced, "Open 读书计时器 on your Apple Watch or upgrade to 读书计时器 Pro.")

        // When {{APP_NAME}} token is used
        let tokenReplaced = bundle.replacingAppName(
            in: "Welcome to {{APP_NAME}}!",
            canonicalName: "ReadingClock",
            localizedName: "读书计时器"
        )
        XCTAssertEqual(tokenReplaced, "Welcome to 读书计时器!")

        // When canonicalName == localizedName (no-op)
        let unchanged = bundle.replacingAppName(
            in: "Welcome to ReadingClock!",
            canonicalName: "ReadingClock",
            localizedName: "ReadingClock"
        )
        XCTAssertEqual(unchanged, "Welcome to ReadingClock!")
    }

    func testLaunchFlagsUITestingAndUnitTestingDetection() {
        XCTAssertTrue(GraceLaunchFlags.isUITestingActive(arguments: ["app", "-UI_TESTING"]))
        XCTAssertTrue(GraceLaunchFlags.isUITestingActive(arguments: ["app", "-UITesting"]))
        XCTAssertTrue(GraceLaunchFlags.isUITestingActive(arguments: ["app", "--uitesting"]))
        XCTAssertFalse(GraceLaunchFlags.isUITestingActive(arguments: ["app"]))

        XCTAssertTrue(
            GraceLaunchFlags.isUnitTestingActive(
                arguments: ["app"],
                environment: ["XCTestConfigurationFilePath": "/tmp/Test.xctestconfiguration"]
            )
        )
        XCTAssertFalse(
            GraceLaunchFlags.isUnitTestingActive(
                arguments: ["app", "-UI_TESTING"],
                environment: ["XCTestConfigurationFilePath": "/tmp/Test.xctestconfiguration"]
            )
        )
        XCTAssertFalse(
            GraceLaunchFlags.isUnitTestingActive(arguments: ["app"], environment: [:])
        )
    }

    func testLocalizedStringKeyPlainAndInterpolated() {
        let plain: LocalizedStringKey = "Settings"
        XCTAssertEqual(plain.localized, "Settings")

        let screenName = "My Row Counters"
        let actionName = "Select Projects"
        let count = 3
        let interpolated: LocalizedStringKey = "On the \(screenName) screen, tap '\(actionName)' to delete \(count) items."
        XCTAssertEqual(
            interpolated.localized,
            "On the My Row Counters screen, tap 'Select Projects' to delete 3 items."
        )

        let appNameKey: LocalizedStringKey = "Use {{APP_NAME}} on \(count) devices"
        XCTAssertFalse(appNameKey.localizedWithAppName.contains("%lld"))
        XCTAssertTrue(appNameKey.localizedWithAppName.contains("3"))
    }
}
