using System.Text;

namespace Praxo.Core;

internal static class HttpResponseLimits
{
    public const int DefaultBytes = 16 * 1024 * 1024;
    public const int ErrorBytes = 64 * 1024;
    public const int StreamBytes = 64 * 1024 * 1024;

    public static string ReadBody(
        HttpContent content,
        int limit,
        CancellationToken cancellationToken,
        string provider,
        string errorCode = "MODEL_HTTP")
    {
        using var stream = content.ReadAsStream(cancellationToken);
        var buffer = new byte[8192];
        long total = 0;
        using var output = new MemoryStream();
        while (true)
        {
            var count = stream.ReadAsync(buffer.AsMemory(), cancellationToken)
                .AsTask().GetAwaiter().GetResult();
            if (count == 0)
            {
                break;
            }
            total += count;
            if (total > limit)
            {
                throw new PraxoException(
                    errorCode,
                    $"{provider}: response exceeds size limit");
            }
            output.Write(buffer, 0, count);
        }
        return Encoding.UTF8.GetString(output.GetBuffer(), 0, (int)output.Length);
    }

    public static string ReadErrorBody(
        HttpContent content,
        CancellationToken cancellationToken)
    {
        using var stream = content.ReadAsStream(cancellationToken);
        var buffer = new byte[8192];
        using var output = new MemoryStream();
        while (true)
        {
            var count = stream.ReadAsync(buffer.AsMemory(), cancellationToken)
                .AsTask().GetAwaiter().GetResult();
            if (count == 0)
            {
                break;
            }
            if (output.Length + count > ErrorBytes)
            {
                return $"error body exceeds {ErrorBytes / 1024} KiB diagnostic limit";
            }
            output.Write(buffer, 0, count);
        }
        return Encoding.UTF8.GetString(output.GetBuffer(), 0, (int)output.Length);
    }

    public static void AddStreamLine(
        ref long total,
        int length,
        string provider,
        string errorCode = "MODEL_STREAM")
    {
        if (length > StreamBytes - total)
        {
            throw new PraxoException(
                errorCode,
                $"{provider}: stream exceeds size limit");
        }
        total += length;
    }
}
