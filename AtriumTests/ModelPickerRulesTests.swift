import Testing
import Foundation
@testable import Atrium

/// Pure rules for the state-aware model picker (Task 7): oversized-load alert
/// suppression for resident models, and checkmark resolution against the
/// chat's resolved model id (nil = mock resolution).
struct ModelPickerRulesTests {
    // MARK: shouldConfirmOversized

    @Test func confirmOversizedForNotRecommendedOnlyWhenNonResident() {
        // Non-resident notRecommended → confirm (the "may not run" alert fires
        // as today: the load is likely to fail).
        #expect(ModelPickerSheet.shouldConfirmOversized(fit: .notRecommended("too big"),
                                                        isResident: false) == true)
        // Resident notRecommended → no alert: the model is already in memory,
        // so it demonstrably loaded on this device and the fit grade is stale.
        #expect(ModelPickerSheet.shouldConfirmOversized(fit: .notRecommended("too big"),
                                                        isResident: true) == false)
    }

    @Test func noConfirmForRecommendedFitsResidentOrNot() {
        // Runnable grades never ask for confirmation, resident or not.
        #expect(ModelPickerSheet.shouldConfirmOversized(fit: .great, isResident: false) == false)
        #expect(ModelPickerSheet.shouldConfirmOversized(fit: .usable, isResident: false) == false)
        #expect(ModelPickerSheet.shouldConfirmOversized(fit: .great, isResident: true) == false)
        #expect(ModelPickerSheet.shouldConfirmOversized(fit: .usable, isResident: true) == false)
    }

    // MARK: checkmarkMatches

    @Test func checkmarkMatchesEqualIDs() {
        #expect(ModelPickerSheet.checkmarkMatches(rowModelID: "m1", resolvedModelID: "m1") == true)
    }

    @Test func checkmarkMismatchesDifferentIDs() {
        #expect(ModelPickerSheet.checkmarkMatches(rowModelID: "m1", resolvedModelID: "m2") == false)
    }

    @Test func checkmarkNilRowMatchesNilResolved() {
        // nil == nil is the Mock row matching a mock-resolved chat.
        #expect(ModelPickerSheet.checkmarkMatches(rowModelID: nil, resolvedModelID: nil) == true)
    }

    @Test func checkmarkNilResolvedNeverMatchesModelRow() {
        // A mock-resolved chat checkmarks only the Mock row — no installed
        // model row carries the checkmark.
        #expect(ModelPickerSheet.checkmarkMatches(rowModelID: "m1", resolvedModelID: nil) == false)
        // …and symmetrically: a real chat's row never matches the Mock row.
        #expect(ModelPickerSheet.checkmarkMatches(rowModelID: nil, resolvedModelID: "m1") == false)
    }
}