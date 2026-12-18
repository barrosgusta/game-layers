import Foundation
import Testing

@testable import GameLayersCore

@Test func graphicsSummarySeparatesConfigurationFromObservations() throws {
    let fixture = try Fixture()
    let game = try fixture.one()
    #expect(game.renderer == .d3dMetal)
    #expect(RuntimeSummary(game: game, report: nil).status == .checking)
    for (state, expected) in [
        (LiveReport.State.idle, RuntimeSummary.Status.idle),
        (.unavailable, .unavailable), (.ambiguous, .ambiguous),
    ] {
        let summary = RuntimeSummary(game: game, report: LiveReport(state: state))
        #expect(summary.status == expected)
        #expect(!summary.value.contains(game.renderer.rawValue))
    }
}

@Test func graphicsSummaryFlagsMismatchedOrMixedLayers() throws {
    let fixture = try Fixture()
    let game = try fixture.one()
    func loaded(_ layers: [Renderer]) -> RuntimeSummary {
        RuntimeSummary(game: game, report: LiveReport(state: .matched(417), layers: layers))
    }
    #expect(loaded([]).status == .unknown)
    #expect(loaded([.d3dMetal]).status == .detected)
    #expect(loaded([.dxmt]).status == .mismatch)
    #expect(loaded([.dxmt]).warning)
    let mixed = loaded([.dxvk, .d3dMetal])
    #expect(mixed.status == .mixed)
    #expect(mixed.warning)
    #expect(mixed.value == "DXVK + D3DMetal")
}

@Test func automaticBottleDoesNotClaimAMismatch() throws {
    let fixture = try Fixture()
    try fixture.write(fixture.bottle.appending(path: "cxbottle.conf"), "")
    let game = try fixture.one()
    #expect(game.renderer == .auto)
    let report = LiveReport(state: .matched(101), layers: [.d3dMetal])
    let summary = RuntimeSummary(game: game, report: report)
    #expect(summary.value == "D3DMetal")
    #expect(!summary.warning)
}
