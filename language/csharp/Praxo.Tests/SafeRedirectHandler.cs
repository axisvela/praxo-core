using System.Net;
using System.Net.Http.Headers;

namespace Praxo.Tests;

internal sealed class SafeRedirectHandler : HttpMessageHandler
{
    private readonly HttpMessageInvoker _inner = new(new SocketsHttpHandler
    {
        AllowAutoRedirect = false,
    });
    private readonly Func<Uri, Uri, bool> _allow;
    private readonly int _maxRedirects;
    private int _sendCount;

    public SafeRedirectHandler(
        Func<Uri, Uri, bool>? allow = null,
        int maxRedirects = 5)
    {
        _allow = allow ?? SameOrigin;
        _maxRedirects = maxRedirects;
    }

    public int SendCount => Volatile.Read(ref _sendCount);

    public static bool SameOrigin(Uri left, Uri right)
        => left.Scheme.Equals(right.Scheme, StringComparison.OrdinalIgnoreCase)
            && left.Host.Equals(right.Host, StringComparison.OrdinalIgnoreCase)
            && left.Port == right.Port;

    protected override HttpResponseMessage Send(
        HttpRequestMessage request,
        CancellationToken cancellationToken)
        => SendAsync(request, cancellationToken).GetAwaiter().GetResult();

    protected override async Task<HttpResponseMessage> SendAsync(
        HttpRequestMessage request,
        CancellationToken cancellationToken)
    {
        var method = request.Method;
        var requestHeaders = SnapshotHeaders(request.Headers);
        var contentHeaders = request.Content == null
            ? new List<(string Name, string[] Values)>()
            : SnapshotHeaders(request.Content.Headers);
        var body = request.Content == null
            ? null
            : await request.Content.ReadAsByteArrayAsync(cancellationToken)
                .ConfigureAwait(false);
        var uri = request.RequestUri
            ?? throw new InvalidOperationException("request URI is required");
        for (var hop = 0; hop <= _maxRedirects; hop++)
        {
            using var current = new HttpRequestMessage(method, uri);
            foreach (var (name, values) in requestHeaders)
            {
                current.Headers.TryAddWithoutValidation(name, values);
            }
            if (body != null)
            {
                current.Content = new ByteArrayContent(body);
                foreach (var (name, values) in contentHeaders)
                {
                    current.Content.Headers.TryAddWithoutValidation(name, values);
                }
            }
            Interlocked.Increment(ref _sendCount);
            var response = await _inner.SendAsync(current, cancellationToken)
                .ConfigureAwait(false);
            if (!IsRedirect(response.StatusCode))
            {
                return response;
            }
            var location = response.Headers.Location;
            if (location == null)
            {
                return response;
            }
            var next = location.IsAbsoluteUri
                ? location
                : new Uri(uri, location.OriginalString);
            if (!_allow(uri, next))
            {
                return response;
            }
            response.Dispose();
            uri = next;
        }
        throw new HttpRequestException("too many redirects");
    }

    private static List<(string Name, string[] Values)> SnapshotHeaders(HttpHeaders headers)
        => headers.Select(item => (item.Key, item.Value.ToArray())).ToList();

    private static bool IsRedirect(HttpStatusCode statusCode)
        => statusCode is HttpStatusCode.MultipleChoices
            or HttpStatusCode.MovedPermanently
            or HttpStatusCode.Found
            or HttpStatusCode.SeeOther
            or HttpStatusCode.TemporaryRedirect
            or HttpStatusCode.PermanentRedirect;
}
