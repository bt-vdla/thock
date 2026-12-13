// Tests for hiding the menu bar icon (#33): when the icon shows, and the command line
// arguments that bring it and settings back. See Thock/Helpers/MenuBarIconVisibility.swift
// and Thock/Services/PipeListenerService.swift.

import Foundation
import Testing
@testable import Thock

struct MenuBarIconTests {

    // MARK: - MenuBarIconVisibility

    @Test func iconFollowsTheSetting() {
        #expect(MenuBarIconVisibility.isVisible(hiddenByUser: false, needsAuthorization: false))
        #expect(!MenuBarIconVisibility.isVisible(hiddenByUser: true, needsAuthorization: false))
    }

    @Test func missingPermissionBringsTheIconBack() {
        #expect(MenuBarIconVisibility.isVisible(hiddenByUser: true, needsAuthorization: true))
        #expect(MenuBarIconVisibility.isVisible(hiddenByUser: false, needsAuthorization: true))
    }

    @Test func appKitVisibilityKeyMatchesItsSavedName() {
        #expect(MenuBarIconVisibility.appKitVisibilityKey(autosaveName: MenuBarIconVisibility.defaultAutosaveName)
                == "NSStatusItem Visible Item-0")
    }

    // MARK: - Pipe arguments

    @Test func parsesBooleans() {
        for value in ["true", "1", "yes", "on", "TRUE", "On"] {
            #expect(PipeListenerService.parseBool(value) == true)
        }
        for value in ["false", "0", "no", "off", "False", "OFF"] {
            #expect(PipeListenerService.parseBool(value) == false)
        }
        #expect(PipeListenerService.parseBool("maybe") == nil)
        #expect(PipeListenerService.parseBool("") == nil)
    }

    @Test func parsesMenuBarIconVisibility() {
        for value in ["visible", "show", "shown", "Visible", "true", "on"] {
            #expect(PipeListenerService.parseMenuBarIconVisibility(value) == true)
        }
        for value in ["hidden", "hide", "HIDDEN", "false", "off"] {
            #expect(PipeListenerService.parseMenuBarIconVisibility(value) == false)
        }
        #expect(PipeListenerService.parseMenuBarIconVisibility("sometimes") == nil)
    }
}
