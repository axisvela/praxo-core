using System.Net;
using System.Net.Sockets;
using System.Text;

namespace Praxo.Tests;

internal sealed record LoopbackRequest(
    string Method,
    string Path,
    IReadOnlyDictionary<string, string> Headers,
    string Body)
{
    public string Header(string name)
        => Headers.TryGetValue(name, out var value) ? value : "";
}

internal sealed class LoopbackResponse
{
    public int StatusCode { get; init; } = 200;

    public string ReasonPhrase { get; init; } = "OK";

    public Dictionary<string, string> Headers { get; } = new(StringComparer.OrdinalIgnoreCase);

    public string Body { get; init; } = "";
}

internal sealed class LoopbackHttpServer : IDisposable
{
    private readonly TcpListener _listener;
    private readonly CancellationTokenSource _cancellation = new();
    private readonly Func<LoopbackRequest, LoopbackResponse> _handler;
    private readonly object _lock = new();
    private readonly List<LoopbackRequest> _requests = new();
    private int _requestCount;

    public LoopbackHttpServer(Func<LoopbackRequest, LoopbackResponse> handler)
    {
        _handler = handler;
        _listener = new TcpListener(IPAddress.Loopback, 0);
        _listener.Start();
        var port = ((IPEndPoint)_listener.LocalEndpoint).Port;
        BaseUrl = $"http://127.0.0.1:{port}";
        _ = Task.Run(ServeAsync);
    }

    public string BaseUrl { get; }

    public int RequestCount => Volatile.Read(ref _requestCount);

    public IReadOnlyList<LoopbackRequest> Requests
    {
        get
        {
            lock (_lock)
            {
                return _requests.ToList();
            }
        }
    }

    public void Dispose()
    {
        _cancellation.Cancel();
        _listener.Stop();
        _cancellation.Dispose();
    }

    private async Task ServeAsync()
    {
        while (!_cancellation.IsCancellationRequested)
        {
            TcpClient client;
            try
            {
                client = await _listener.AcceptTcpClientAsync(_cancellation.Token)
                    .ConfigureAwait(false);
            }
            catch (Exception)
            {
                return;
            }
            _ = Task.Run(() => Handle(client));
        }
    }

    private void Handle(TcpClient client)
    {
        using (client)
        {
            try
            {
                using var stream = client.GetStream();
                stream.ReadTimeout = 5000;
                stream.WriteTimeout = 5000;
                var request = ReadRequest(stream);
                if (request == null)
                {
                    return;
                }
                lock (_lock)
                {
                    _requests.Add(request);
                }
                Interlocked.Increment(ref _requestCount);
                var response = _handler(request);
                WriteResponse(stream, response);
            }
            catch (Exception)
            {
            }
        }
    }

    private static LoopbackRequest? ReadRequest(NetworkStream stream)
    {
        using var buffer = new MemoryStream();
        var chunk = new byte[4096];
        var scan = 0;
        var headerEnd = -1;
        while (headerEnd < 0)
        {
            var read = stream.Read(chunk, 0, chunk.Length);
            if (read <= 0)
            {
                return null;
            }
            buffer.Write(chunk, 0, read);
            var bytes = buffer.GetBuffer();
            var length = (int)buffer.Length;
            for (var i = Math.Max(0, scan - 3); i <= length - 4; i++)
            {
                if (bytes[i] == '\r' && bytes[i + 1] == '\n'
                    && bytes[i + 2] == '\r' && bytes[i + 3] == '\n')
                {
                    headerEnd = i;
                    break;
                }
            }
            scan = length;
        }
        var headerText = Encoding.ASCII.GetString(
            buffer.GetBuffer(), 0, headerEnd);
        var lines = headerText.Split("\r\n");
        var requestLine = lines[0].Split(' ');
        var method = requestLine.Length > 0 ? requestLine[0] : "";
        var target = requestLine.Length > 1 ? requestLine[1] : "";
        var path = target;
        var query = target.IndexOf('?');
        if (query >= 0)
        {
            path = target[..query];
        }
        var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var contentLength = 0;
        for (var i = 1; i < lines.Length; i++)
        {
            var colon = lines[i].IndexOf(':');
            if (colon <= 0)
            {
                continue;
            }
            var name = lines[i][..colon].Trim();
            var value = lines[i][(colon + 1)..].Trim();
            headers[name] = headers.TryGetValue(name, out var existing)
                ? existing + ", " + value
                : value;
            if (name.Equals("Content-Length", StringComparison.OrdinalIgnoreCase)
                && int.TryParse(value, out var length))
            {
                contentLength = length;
            }
        }
        var bodyStart = headerEnd + 4;
        while ((int)buffer.Length - bodyStart < contentLength)
        {
            var read = stream.Read(chunk, 0, chunk.Length);
            if (read <= 0)
            {
                break;
            }
            buffer.Write(chunk, 0, read);
        }
        var all = buffer.GetBuffer();
        var available = Math.Min(contentLength, (int)buffer.Length - bodyStart);
        var body = available > 0
            ? Encoding.UTF8.GetString(all, bodyStart, available)
            : "";
        return new LoopbackRequest(method, path, headers, body);
    }

    private static void WriteResponse(NetworkStream stream, LoopbackResponse response)
    {
        var bodyBytes = Encoding.UTF8.GetBytes(response.Body);
        var builder = new StringBuilder();
        builder.Append($"HTTP/1.1 {response.StatusCode} {response.ReasonPhrase}\r\n");
        builder.Append($"Content-Length: {bodyBytes.Length}\r\n");
        foreach (var item in response.Headers)
        {
            if (item.Key.Equals("Content-Length", StringComparison.OrdinalIgnoreCase)
                || item.Key.Equals("Connection", StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }
            builder.Append($"{item.Key}: {item.Value}\r\n");
        }
        builder.Append("Connection: close\r\n\r\n");
        var headerBytes = Encoding.ASCII.GetBytes(builder.ToString());
        stream.Write(headerBytes, 0, headerBytes.Length);
        if (bodyBytes.Length > 0)
        {
            stream.Write(bodyBytes, 0, bodyBytes.Length);
        }
        stream.Flush();
    }
}
