open System
open System.Collections.Generic
open System.Net
open System.Net.Http
open System.Text
open System.Text.Json.Nodes
open System.Threading
open System.Threading.Tasks
open Kelivela
open Praxo.Core.Adapters

type FakeHandler() =
    inherit HttpMessageHandler()
    let files = Dictionary<string, byte[]>()
    let mutable closed = false

    override _.SendAsync(request: HttpRequestMessage, _ct: CancellationToken) =
        task {
            let path = request.RequestUri.AbsolutePath
            let query = request.RequestUri.Query
            let target =
                if query.Contains("path=") then
                    Uri.UnescapeDataString(query.Replace("?path=", "").Split('&')[0])
                else
                    ""
            let json (body: JsonObject) =
                new HttpResponseMessage(
                    HttpStatusCode.OK,
                    Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json"))
            if path.EndsWith("/files") then
                match request.Method.Method with
                | "PUT" ->
                    let payload = JsonNode.Parse(request.Content.ReadAsStringAsync().Result)
                    files[target] <- Convert.FromBase64String(payload["contentBase64"].GetValue<string>())
                    return json (JsonObject(dict [ "path", JsonValue.Create(target) ]))
                | "DELETE" ->
                    files.Remove(target) |> ignore
                    return new HttpResponseMessage(HttpStatusCode.NoContent)
                | _ ->
                    let data = if files.ContainsKey(target) then files[target] else Array.empty<byte>
                    let body = JsonObject()
                    body["path"] <- JsonValue.Create(target)
                    body["contentBase64"] <- JsonValue.Create(Convert.ToBase64String(data))
                    return json body
            elif path.EndsWith("/operations") then
                let body = JsonObject()
                body["id"] <- JsonValue.Create("op-demo")
                body["state"] <- JsonValue.Create("queued")
                return json body
            elif path.Contains("/operations/") then
                let body = JsonObject()
                body["id"] <- JsonValue.Create("op-demo")
                body["state"] <- JsonValue.Create("succeeded")
                body["exitCode"] <- JsonValue.Create(0)
                body["stdout"] <- JsonValue.Create("ok\n")
                body["stderr"] <- JsonValue.Create("")
                return json body
            elif path.EndsWith("/close") then
                closed <- true
                let body = JsonObject()
                body["id"] <- JsonValue.Create("sbx-demo")
                body["state"] <- JsonValue.Create("closed")
                return json body
            else
                return new HttpResponseMessage(HttpStatusCode.NotFound)
        }

[<EntryPoint>]
let main _ =
    let handler = new FakeHandler()
    let http = new HttpClient(handler)
    http.Timeout <- TimeSpan.FromSeconds(5)
    let client = new Client("http://127.0.0.1:18080", "demo-token", http)
    let capabilities = [| "files.read"; "files.write"; "commands.execute" |]
    let sandbox = new Sandbox("sbx-demo", "ready", 1L, "fsharp", "8", "", null, null, capabilities, null, null)
    use session = new KelivelaSession(client, sandbox, "destroy")
    session.WriteAsync("notes.txt", Encoding.UTF8.GetBytes("hello from KELIVELA")).Result |> ignore
    let data = session.ReadAsync("notes.txt").Result
    if Encoding.UTF8.GetString(data) <> "hello from KELIVELA" then failwith "read"
    let tools = session.Tools()
    if tools.Count <> 5 then failwith "tool surface"
    printfn "kelivela example: ok"
    0
