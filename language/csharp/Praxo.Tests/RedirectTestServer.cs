using System.Net;
using System.Net.Sockets;
using System.Text;

namespace Praxo.Tests;

internal sealed class RedirectTestServer : IDisposable
{
    private readonly TcpListener _redirect;
    private readonly TcpListener _target;
    private readonly CancellationTokenSource _cancellation = new();
    private readonly string _targetUrl;
    private int _redirectHits;
    private int _targetHits;

    public RedirectTestServer()
    {
        _redirect = new TcpListener(IPAddress.Loopback, 0);
        _target = new TcpListener(IPAddress.Loopback, 0);
        _redirect.Start();
        _target.Start();
        var redirectPort = ((IPEndPoint)_redirect.LocalEndpoint).Port;
        var targetPort = ((IPEndPoint)_target.LocalEndpoint).Port;
        RedirectUrl = $"http://127.0.0.1:{redirectPort}/start";
        _targetUrl = $"http://127.0.0.1:{targetPort}/target";
        _ = Task.Run(() => Serve(_redirect, true));
        _ = Task.Run(() => Serve(_target, false));
    }

    public string RedirectUrl { get; }

    public int RedirectHits => Volatile.Read(ref _redirectHits);

    public int TargetHits => Volatile.Read(ref _targetHits);

    public void Dispose()
    {
        _cancellation.Cancel();
        _redirect.Stop();
        _target.Stop();
        _cancellation.Dispose();
    }

    private async Task Serve(TcpListener listener, bool redirect)
    {
        while (!_cancellation.IsCancellationRequested)
        {
            TcpClient client;
            try
            {
                client = await listener.AcceptTcpClientAsync(_cancellation.Token);
            }
            catch (Exception)
            {
                return;
            }
            _ = Task.Run(() => Handle(client, redirect));
        }
    }

    private void Handle(TcpClient client, bool redirect)
    {
        using (client)
        {
            try
            {
                using var stream = client.GetStream();
                stream.ReadTimeout = 5000;
                var header = new StringBuilder();
                var buffer = new byte[4096];
                var headerEnd = -1;
                while (headerEnd < 0)
                {
                    var read = stream.Read(buffer, 0, buffer.Length);
                    if (read <= 0)
                    {
                        return;
                    }
                    header.Append(Encoding.ASCII.GetString(buffer, 0, read));
                    headerEnd = header.ToString().IndexOf("\r\n\r\n",
                        StringComparison.Ordinal);
                }
                var text = header.ToString();
                var contentLength = 0;
                foreach (var line in text[..headerEnd].Split("\r\n"))
                {
                    if (line.StartsWith("Content-Length:", StringComparison.OrdinalIgnoreCase)
                        && int.TryParse(line["Content-Length:".Length..].Trim(), out var length))
                    {
                        contentLength = length;
                    }
                }
                var bodyRead = text.Length - (headerEnd + 4);
                while (bodyRead < contentLength)
                {
                    var read = stream.Read(buffer, 0, buffer.Length);
                    if (read <= 0)
                    {
                        break;
                    }
                    bodyRead += read;
                }
                string response;
                if (redirect)
                {
                    Interlocked.Increment(ref _redirectHits);
                    response =
                        "HTTP/1.1 302 Found\r\n" +
                        $"Location: {_targetUrl}\r\n" +
                        "Content-Length: 0\r\n" +
                        "Connection: close\r\n\r\n";
                }
                else
                {
                    Interlocked.Increment(ref _targetHits);
                    const string body = "{\"choices\":[{\"message\":{\"content\":\"ok\"}}]}";
                    response =
                        "HTTP/1.1 200 OK\r\n" +
                        "Content-Type: application/json\r\n" +
                        $"Content-Length: {Encoding.UTF8.GetByteCount(body)}\r\n" +
                        "Connection: close\r\n\r\n" +
                        body;
                }
                var bytes = Encoding.UTF8.GetBytes(response);
                stream.Write(bytes, 0, bytes.Length);
                stream.Flush();
            }
            catch (Exception)
            {
            }
        }
    }
}
