// Tests for AppFilter, the decision behind muting key and mouse sounds per app (#66).
// See Thock/Services/AppFilterService.swift.

import Foundation
import Testing
@testable import Thock

struct AppFilterTests {
    private let chosen: Set<String> = ["com.apple.Terminal", "com.microsoft.teams2"]

    // MARK: - allowsSound

    @Test func offPlaysEverywhere() {
        #expect(AppFilter.allowsSound(mode: .off, chosenBundleIDs: chosen, frontmostBundleID: "com.apple.Terminal"))
        #expect(AppFilter.allowsSound(mode: .off, chosenBundleIDs: chosen, frontmostBundleID: "com.apple.Safari"))
    }

    @Test func exceptChosenMutesOnlyChosenApps() {
        #expect(!AppFilter.allowsSound(mode: .exceptChosen, chosenBundleIDs: chosen, frontmostBundleID: "com.apple.Terminal"))
        #expect(!AppFilter.allowsSound(mode: .exceptChosen, chosenBundleIDs: chosen, frontmostBundleID: "com.microsoft.teams2"))
        #expect(AppFilter.allowsSound(mode: .exceptChosen, chosenBundleIDs: chosen, frontmostBundleID: "com.apple.Safari"))
    }

    @Test func onlyChosenPlaysOnlyInChosenApps() {
        #expect(AppFilter.allowsSound(mode: .onlyChosen, chosenBundleIDs: chosen, frontmostBundleID: "com.apple.Terminal"))
        #expect(!AppFilter.allowsSound(mode: .onlyChosen, chosenBundleIDs: chosen, frontmostBundleID: "com.apple.Safari"))
    }

    @Test func emptyListNeverMutes() {
        for mode in AppFilterMode.allCases {
            #expect(AppFilter.allowsSound(mode: mode, chosenBundleIDs: [], frontmostBundleID: "com.apple.Safari"))
        }
    }

    @Test func unknownFrontmostAppPlays() {
        for mode in AppFilterMode.allCases {
            #expect(AppFilter.allowsSound(mode: mode, chosenBundleIDs: chosen, frontmostBundleID: nil))
        }
    }

    @Test func bundleIDsMatchExactly() {
        #expect(AppFilter.allowsSound(mode: .exceptChosen, chosenBundleIDs: chosen, frontmostBundleID: "com.apple.terminal"))
        #expect(!AppFilter.allowsSound(mode: .onlyChosen, chosenBundleIDs: chosen, frontmostBundleID: "com.apple.Terminal.helper"))
    }

    // MARK: - frontmost

    @Test func activatingAnotherAppMakesItFrontmost() {
        let result = AppFilter.frontmost(afterActivating: "com.apple.Safari", previous: "com.apple.Terminal", ownBundleID: "dev.thock")
        #expect(result == "com.apple.Safari")
    }

    @Test func activatingThockKeepsThePreviousApp() {
        let result = AppFilter.frontmost(afterActivating: "dev.thock", previous: "com.apple.Terminal", ownBundleID: "dev.thock")
        #expect(result == "com.apple.Terminal")
    }

    @Test func activatingAnAppWithoutBundleIDClearsFrontmost() {
        #expect(AppFilter.frontmost(afterActivating: nil, previous: "com.apple.Terminal", ownBundleID: "dev.thock") == nil)
    }

    // MARK: - adding

    @Test func addingAppendsInOrder() {
        let list = AppFilter.adding("com.apple.Safari", to: ["com.apple.Terminal"], ownBundleID: "dev.thock")
        #expect(list == ["com.apple.Terminal", "com.apple.Safari"])
    }

    @Test func addingSkipsDuplicatesThockAndEmptyIDs() {
        let list = ["com.apple.Terminal"]
        #expect(AppFilter.adding("com.apple.Terminal", to: list, ownBundleID: "dev.thock") == list)
        #expect(AppFilter.adding("dev.thock", to: list, ownBundleID: "dev.thock") == list)
        #expect(AppFilter.adding("", to: list, ownBundleID: "dev.thock") == list)
    }

    // MARK: - Persistence format

    @Test func modeRawValuesAreStable() {
        #expect(AppFilterMode(rawValue: "off") == .off)
        #expect(AppFilterMode(rawValue: "exceptChosen") == .exceptChosen)
        #expect(AppFilterMode(rawValue: "onlyChosen") == .onlyChosen)
        #expect(AppFilterMode(rawValue: "unknown") == nil)
    }
}
