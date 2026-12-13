// Tests for AppLanguage: which app language a system language list maps to, and
// that every language can be listed in the picker. See Thock/Helpers/Localization.swift.

import Foundation
import Testing
@testable import Thock

struct AppLanguageTests {
    @Test func polishSystemLanguagePicksPolish() {
        #expect(AppLanguage.fromPreferredLanguages(["pl-PL"]) == .polish)
        #expect(AppLanguage.fromPreferredLanguages(["pl"]) == .polish)
    }

    @Test func everyLanguageIsPickedFromItsOwnCode() {
        for language in AppLanguage.allCases {
            #expect(AppLanguage.fromPreferredLanguages([language.rawValue]) == language)
            #expect(AppLanguage.fromPreferredLanguages(["\(language.rawValue)-XX"]) == language)
        }
    }

    @Test func regionAndScriptVariantsMapToTheirLanguage() {
        #expect(AppLanguage.fromPreferredLanguages(["zh-Hans-CN"]) == .chinese)
        #expect(AppLanguage.fromPreferredLanguages(["pt-BR"]) == .portuguese)
        #expect(AppLanguage.fromPreferredLanguages(["PL-pl"]) == .polish)
    }

    @Test func onlyTheFirstPreferredLanguageCounts() {
        #expect(AppLanguage.fromPreferredLanguages(["nl-NL", "pl-PL"]) == .english)
        #expect(AppLanguage.fromPreferredLanguages(["pl-PL", "de-DE"]) == .polish)
    }

    @Test func unsupportedOrMissingLanguageFallsBackToEnglish() {
        #expect(AppLanguage.fromPreferredLanguages([]) == .english)
        #expect(AppLanguage.fromPreferredLanguages(["sv-SE"]) == .english)
    }

    @Test func polishIsListedWithItsOwnName() {
        #expect(AppLanguage.allCases.contains(.polish))
        #expect(AppLanguage.polish.displayName == "Polski")
        let names = AppLanguage.allCases.map(\.displayName)
        #expect(Set(names).count == names.count)
    }
}
