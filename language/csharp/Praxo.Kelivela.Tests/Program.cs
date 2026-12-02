using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using Kelivela;
using Praxo.Core.Adapters;

var handler = new FakeHandler();
var client = new Client("http://127.0.0.1:18080", "test-token",
    new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(5) });
var sandbox = new Sandbox("sbx-1", "ready", 1, "reference", "1", "", null, null,
    new[] { "files.read", "files.write", "commands.execute" }, null, null);
using var session = new KelivelaSession(client, sandbox, "destroy");
var tools = session.Tools().ToDictionary(tool => tool.Name);
Assert(tools.Keys.OrderBy(value => value).SequenceEqual(new[]
{
    "fs.delete", "fs.execute", "fs.list", "fs.read", "fs.write",
}), "tools");
var write = await Invoke(tools["fs.write"], new JsonObject
{
    ["path"] = "a.txt", ["content"] = "hello",
});
Assert(write!["size"]!.GetValue<long>() == 5, "write");
var read = await Invoke(tools["fs.read"], new JsonObject { ["path"] = "a.txt" });
Assert(read!["content"]!.GetValue<string>() == "hello", "read");
var list = await Invoke(tools["fs.list"], new JsonObject());
Assert(list!["entries"]!.AsArray().Count == 1, "list");
var execute = await Invoke(tools["fs.execute"], new JsonObject
{
    ["command"] = new JsonArray("echo", "ok"),
});
Assert(execute!["stdout"]!.GetValue<string>() == "ok", "execute");
await Invoke(tools["fs.delete"], new JsonObject { ["path"] = "a.txt" });
Assert(handler.Files.Count == 0, "delete");
var config = new KelivelaConfig
{
    Endpoint = "http://127.0.0.1:18080",
    Token = "token",
    TemplateId = "reference",
    TemplateVersion = "1",
};
config.Validate();
Console.WriteLine("C# KELIVELA adapter self-test passed");

static Task<JsonNode?> Invoke(Praxo.Core.ITool tool, JsonObject args) =>
    Task.FromResult(tool.Invoke(args));

static void Assert(bool condition, string label)
{
    if (!condition) throw new Exception("assertion failed: " + label);
}

sealed class FakeHandler : HttpMessageHandler
{
    public Dictionary<string, byte[]> Files { get; } = new();

    protected override async Task<HttpResponseMessage> SendAsync(
        HttpRequestMessage request, CancellationToken ct)
    {
        var path = request.RequestUri!.AbsolutePath;
        var query = request.RequestUri.Query;
        if (path.EndsWith("/files"))
        {
            var target = Uri.UnescapeDataString(query.Replace("?path=", "").Split('&')[0]);
            if (request.Method == HttpMethod.Put)
            {
                var body = JsonNode.Parse(await request.Content!.ReadAsStringAsync(ct))!;
                Files[target] = Convert.FromBase64String(body["contentBase64"]!.GetValue<string>());
                return Json(200, new JsonObject { ["path"] = target, ["name"] = target, ["size"] = Files[target].Length });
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
        if (path.EndsWith("/entries"))
        {
            var items = new JsonArray();
            foreach (var item in Files)
                items.Add(new JsonObject { ["path"] = item.Key, ["name"] = item.Key, ["size"] = item.Value.Length });
            return Json(200, new JsonObject { ["entries"] = items });
        }
        if (path.EndsWith("/operations"))
            return Json(202, new JsonObject { ["id"] = "op-1", ["sandboxId"] = "sbx-1", ["kind"] = "command", ["state"] = "queued" });
        if (path.StartsWith("/sandbox/v1/operations/"))
            return Json(200, new JsonObject
            {
                ["id"] = "op-1", ["sandboxId"] = "sbx-1", ["kind"] = "command",
                ["state"] = "succeeded", ["exitCode"] = 0, ["stdout"] = "ok",
            });
        return Json(404, new JsonObject { ["error"] = new JsonObject { ["code"] = "NOT_FOUND" } });
    }

    private static HttpResponseMessage Json(int status, JsonNode body) => new((HttpStatusCode)status)
    {
        Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json"),
    };
}
