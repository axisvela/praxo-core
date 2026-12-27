open System
open System.Text.Json.Nodes
open Praxo.Core

type EchoModel() =
    interface IModel with
        member _.Generate(request: Request) =
            if request.Messages |> Seq.exists (fun message -> message.Role = Roles.Tool) then
                Response(Message = Message.Assistant("hello from F#"))
            else
                let call = ToolCall(Id = "echo-1", Name = "echo", Arguments = JsonObject())
                Response(Message = Message.Assistant("", ResizeArray [ call ]))

type SamplePolicy(allow: bool) =
    interface IPolicyHook with
        member _.Authorize(action: Action) =
            if action.Kind = "model.generate" then
                Decision.Allow("sample model")
            elif action.Kind = "tool.invoke" && action.ToolName = "echo" then
                if allow then Decision.Allow("sample echo") else Decision.Deny("sample deny")
            else
                Decision.Deny("unsupported action")

let options(allow: bool) (effects: int ref) =
    let registry = ToolRegistry()
    let tool = FuncTool("echo", "Echo arguments", Func<JsonObject, JsonNode>(fun _ ->
        effects := !effects + 1
        JsonObject()))
    registry.Register(tool)
    let options = AgentOptions(EchoModel())
    options.Tools <- registry
    options.Policy <- SamplePolicy(allow)
    options.Scope <- ToolScope.Named("echo")
    options.RequirePolicy <- true
    options.RequireToolScope <- true
    options.MaxSteps <- 4
    options

[<EntryPoint>]
let main _ =
    let effects = ref 0
    let result = Agent(options true effects).Run(Session("allowed"), "hello")
    if result.Output <> "hello from F#" || !effects <> 1 then
        invalidOp (sprintf "unexpected allowed result: %s, effects=%d" result.Output !effects)
    let denied = ref false
    try
        Agent(options false effects).Run(Session("denied"), "hello") |> ignore
    with :? PraxoException as error ->
        denied := error.Code = "AGENT_POLICY_DENIED"
    if not !denied || !effects <> 1 then
        invalidOp "deny path did not preserve zero additional effects"
    printfn "F# sample passed: %s" result.Output
    0
