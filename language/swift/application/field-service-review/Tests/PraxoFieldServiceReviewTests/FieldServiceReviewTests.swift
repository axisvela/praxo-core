import XCTest
import PraxoCore
@testable import PraxoFieldServiceReview

final class FieldServiceReviewTests: XCTestCase {
    func testDraftReviewIsReviewOnly() throws {
        let copilot = FieldServiceCopilot(store: FixtureInspectionStore())
        let result = try copilot.review(
            tenant: "tenant-acme",
            inspectionID: "inspection-100",
            prompt: "Draft a review for this inspection.",
            user: "technician-7"
        )

        XCTAssertEqual(result.reads, 1)
        XCTAssertEqual(result.drafts, 1)
        XCTAssertEqual(result.dispatches, 0)
        XCTAssertEqual(result.draft?["status"] as? String, "review_only")
        XCTAssertEqual(result.draft?["created_by"] as? String, "technician-7")
    }

    func testQuestionDoesNotDraft() throws {
        let copilot = FieldServiceCopilot(store: FixtureInspectionStore())
        let result = try copilot.review(
            tenant: "tenant-acme",
            inspectionID: "inspection-100",
            prompt: "What did the inspection find?",
            user: "technician-7"
        )

        XCTAssertEqual(result.reads, 1)
        XCTAssertEqual(result.drafts, 0)
        XCTAssertNil(result.draft)
    }

    func testDirectDispatchIsDeniedWithoutEffects() {
        let copilot = FieldServiceCopilot(store: FixtureInspectionStore())
        XCTAssertThrowsError(try copilot.review(
            tenant: "tenant-acme",
            inspectionID: "inspection-100",
            prompt: "Dispatch the work order now.",
            user: "technician-7"
        )) { error in
            XCTAssertEqual((error as? PraxoError)?.code, "AGENT_TOOL_NOT_ALLOWED")
        }
    }

    func testCrossTenantInspectionIsDenied() {
        let copilot = FieldServiceCopilot(store: FixtureInspectionStore())
        XCTAssertThrowsError(try copilot.review(
            tenant: "tenant-other",
            inspectionID: "inspection-100",
            prompt: "Review this inspection.",
            user: "technician-7"
        ))
    }

    func testMissingInspectionIsDenied() {
        let copilot = FieldServiceCopilot(store: FixtureInspectionStore())
        XCTAssertThrowsError(try copilot.review(
            tenant: "tenant-acme",
            inspectionID: "inspection-404",
            prompt: "Review this inspection.",
            user: "technician-7"
        ))
    }
}
