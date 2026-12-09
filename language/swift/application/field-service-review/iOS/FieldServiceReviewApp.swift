import SwiftUI
import PraxoFieldServiceReview

struct FieldServiceReviewApp: App {
    var body: some Scene {
        WindowGroup {
            FieldReviewView()
        }
    }
}

struct FieldReviewView: View {
    @State private var answer = "Ask the copilot for a review."
    private let copilot = FieldServiceCopilot(store: FixtureInspectionStore())

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Field service review").font(.title)
            Text(answer).font(.body)
            Button("Draft review") {
                do {
                    let result = try copilot.review(
                        tenant: "tenant-acme",
                        inspectionID: "inspection-100",
                        prompt: "Draft a review for this inspection.",
                        user: "technician-7"
                    )
                    answer = result.output
                } catch {
                    answer = "Review failed: \(error)"
                }
            }
            Text("Dispatch and work-order execution stay outside this agent path.")
                .font(.footnote)
        }
        .padding()
    }
}
