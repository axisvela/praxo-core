using System.Net;
using System.Text.Json.Nodes;
using Kelivela;
using Praxo.Core.Adapters;

var handler = new FakeHandler();
using var client = new Client(
    "http://127.0.0.1:18080",
    "demo-token",
    new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(5) });
var sandbox = new Sandbox(
    "sbx-demo", "ready", 1, "dotnet", "8", "", null, null,
    new[] { "files.read", "files.write", "commands.execute" }, null, null);
using var session = new KelivelaSession(client, sandbox, "destroy");

await session.WriteAsync("notes.txt", "hello from KELIVELA"u8.ToArray());
var data = await session.ReadAsync("notes.txt");
if ("hello from KELIVELA"u8.ToArray().SequenceEqual(data) is false)
    throw new Exception("file round trip");

var operation = await session.ExecuteAsync(new[] { "sh", "-c", "printf ok" });
if (operation.Stdout != "ok\n") throw new Exception("command output");

var tools = session.Tools().ToDictionary(tool => tool.Name);
if (!tools.Keys.OrderBy(value => value).SequenceEqual(new[]
    {
        "fs.delete", "fs.execute", "fs.list", "fs.read", "fs.write",
    }))
    throw new Exception("tool surface");

var read = tools["fs.read"].Invoke(new JsonObject { ["path"] = "notes.txt" });
if (read!["content"]!.GetValue<string>() != "hello from KELIVELA")
    throw new Exception("tool read");

var listing = tools["fs.list"].Invoke(new JsonObject());
if (listing!["entries"]!.AsArray().Count != 1) throw new Exception("tool list");

await session.CloseAsync();
Console.WriteLine("kelivela example: ok");

sealed class FakeHandler : HttpMessageHandler
{
    public Dictionary<string, byte[]> Files { get; } = new();
    private bool _closed;

    protected override async Task<HttpResponseMessage> SendAsync(
        HttpRequestMessage request, CancellationToken ct)
    {
        var path = request.RequestUri!.AbsolutePath;
        var query = request.RequestUri.Query;
        if (path.EndsWith("/files"))
        {
            var target = Uri.UnescapeDataString(
                query.Replace("?path=", "").Split('&')[0]);
            if (request.Method == HttpMethod.Put)
            {
                var body = JsonNode.Parse(
                    await request.Content!.ReadAsStringAsync(ct))!;
                Files[target] = Convert.FromBase64String(
                    body["contentBase64"]!.GetValue<string>());
                return Json(200, new JsonObject
                {
                    ["path"] = target,
                    ["name"] = target,
                    ["size"] = Files[target].Length,
                });
            }
            if (request.Method == HttpMethod.Delete)
            {
                Files.Remove(target);
                return new HttpResponseMessage(HttpStatusCode.NoContent);
            }
            var data = Files[target];
            return Json(200, new JsonObject
            {
                ["path"] = target,
                ["name"] = target,
                ["size"] = data.Length,
                ["contentBase64"] = Convert.ToBase64String(data),
            });
        }
        if (path.EndsWith("/sandboxes/sbx-demo"))
            return Json(200, new JsonObject
            {
                ["id"] = "sbx-demo",
                ["state"] = _closed ? "closed" : "ready",
            });
        if (path.EndsWith("/entries"))
        {
            var items = new JsonArray();
            foreach (var item in Files)
                items.Add(new JsonObject
                {
                    ["path"] = item.Key,
                    ["name"] = item.Key,
                    ["size"] = item.Value.Length,
                });
            return Json(200, new JsonObject { ["entries"] = items });
        }
        if (path.EndsWith("/operations"))
            return Json(202, new JsonObject
            {
                ["id"] = "op-demo",
                ["sandboxId"] = "sbx-demo",
                ["kind"] = "command",
                ["state"] = "queued",
            });
        if (path.StartsWith("/sandbox/v1/operations/"))
            return Json(200, new JsonObject
            {
                ["id"] = "op-demo",
                ["sandboxId"] = "sbx-demo",
                ["kind"] = "command",
                ["state"] = "succeeded",
                ["exitCode"] = 0,
                ["stdout"] = "ok\n",
            });
        if (path.EndsWith("/close"))
        {
            _closed = true;
            return Json(200, new JsonObject
            {
                ["id"] = "sbx-demo",
                ["state"] = "closed",
            });
        }
        return Json(404, new JsonObject
        {
            ["error"] = new JsonObject { ["code"] = "NOT_FOUND" },
        });
    }

    private static HttpResponseMessage Json(int status, JsonObject body) =>
        new((HttpStatusCode)status)
        {
            Content = new StringContent(
                body.ToJsonString(), System.Text.Encoding.UTF8,
                "application/json"),
        };
}
