using System;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;

public sealed class PsLifecycleHttp : IDisposable
{
    private readonly TcpListener _listener = new TcpListener(IPAddress.Loopback, 0);
    private readonly Thread _worker;
    private readonly int _delay;
    public string Endpoint { get; private set; }
    public PsLifecycleHttp(int delay)
    {
        _delay = delay;
        _listener.Start();
        Endpoint = "http://127.0.0.1:" + ((IPEndPoint)_listener.LocalEndpoint).Port + "/";
        _worker = new Thread(Serve) { IsBackground = true };
        _worker.Start();
    }
    private void Serve()
    {
        while (true)
        {
            try
            {
                using (var client = _listener.AcceptTcpClient())
                {
                    var stream = client.GetStream();
                    var buffer = new byte[8192];
                    stream.Read(buffer, 0, buffer.Length);
                    if (_delay > 0) Thread.Sleep(_delay);
                    var bytes = Encoding.ASCII.GetBytes(
                        "HTTP/1.1 503 Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                    stream.Write(bytes, 0, bytes.Length);
                }
            }
            catch { return; }
        }
    }
    public void Dispose()
    {
        _listener.Stop();
        _worker.Join(1500);
    }
}
