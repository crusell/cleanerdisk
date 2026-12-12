import AppKit
import Foundation
import Testing
@testable import DiskApp

@Suite struct OnboardingTests {
    private func defaults() -> UserDefaults {
        let name = "OnboardingTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func showsAtLaunchUntilTheWelcomeIsClosed() {
        let d = defaults()
        let model = Onboarding(defaults: d, probe: { false })
        #expect(model.shouldShowAtLaunch)
        model.showWelcome()
        #expect(model.window != nil)
        model.finish()
        #expect(model.window == nil)
        #expect(d.bool(forKey: Onboarding.seenKey))
        #expect(!Onboarding(defaults: d, probe: { false }).shouldShowAtLaunch)
    }

    @Test func closingTheGuideDoesNotCountAsSeen() {
        let d = defaults()
        let model = Onboarding(defaults: d, probe: { false })
        model.showGuide()
        #expect(model.page == Onboarding.accessPage)
        model.finish()
        #expect(!d.bool(forKey: Onboarding.seenKey))
        #expect(model.shouldShowAtLaunch)
    }

    @Test func pagesStayInRange() {
        let model = Onboarding(defaults: defaults(), probe: { true })
        model.back()
        #expect(model.page == 0)
        for _ in 0..<10 { model.next() }
        #expect(model.page == Onboarding.pageCount - 1)
    }

    @Test func accessTurnedOnWhileRunningOffersReopen() {
        var granted = false
        var changes = 0
        let model = Onboarding(defaults: defaults(), probe: { granted })
        model.onChange = { changes += 1 }
        model.refresh()
        #expect(!model.granted && !model.grantedNow && changes == 0)
        granted = true
        model.refresh()
        #expect(model.granted && model.grantedNow && changes == 1)
        granted = false
        model.refresh()
        #expect(!model.granted && changes == 2)
    }

    @Test func accessOnFromTheStartNeedsNoReopen() {
        let model = Onboarding(defaults: defaults(), probe: { true })
        model.refresh()
        #expect(model.granted && !model.grantedNow)
    }

    @Test func reopenedWelcomeGoesOnAfterTheAccessScreen() {
        let d = defaults()
        #expect(Onboarding(defaults: d, probe: { false }).launchPage == 0)
        d.set(Onboarding.accessPage + 1, forKey: Onboarding.pageKey)
        #expect(Onboarding(defaults: d, probe: { false }).launchPage == 3)
        d.set(99, forKey: Onboarding.pageKey)
        #expect(Onboarding(defaults: d, probe: { false }).launchPage == Onboarding.pageCount - 1)
    }

    @Test func updaterIsNotStartedWithoutAKey() {
        // Tests run outside a bundle, like a build whose SUPublicEDKey is empty.
        #expect(!Updater.isConfigured)
        #expect(Updater.shared == nil)
        #expect(Updater.menuItem().action == nil)
    }
}
