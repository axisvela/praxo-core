import PraxoFieldServiceReview

let copilot = FieldServiceCopilot(store: FixtureInspectionStore())
let result = try copilot.review(
    tenant: "tenant-acme",
    inspectionID: "inspection-100",
    prompt: "Review this inspection and draft a field action.",
    user: "technician-7"
)
print(result.output)
print("reads=\(result.reads) drafts=\(result.drafts) dispatches=\(result.dispatches)")
if result.drafts != 1 || result.dispatches != 0 {
    fatalError("unexpected review counters")
}
