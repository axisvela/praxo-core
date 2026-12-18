using System.Text;

namespace Praxo.Core;

internal static class BoundedLineReader
{
    public const int DefaultLimit = 8 << 20;

    public static string? ReadLine(TextReader reader, int limit = DefaultLimit)
    {
        var builder = new StringBuilder();
        while (true)
        {
            int value = reader.Read();
            if (value < 0)
            {
                return Finish(builder, true);
            }
            if (value == '\n')
            {
                return Finish(builder, false);
            }
            if (builder.Length >= limit)
            {
                throw new IOException("line exceeds maximum length");
            }
            builder.Append((char)value);
        }
    }

    public static async Task<string?> ReadLineAsync(
        TextReader reader,
        int limit = DefaultLimit,
        CancellationToken cancellationToken = default)
    {
        var builder = new StringBuilder();
        var buffer = new char[1];
        while (true)
        {
            int read = await reader.ReadAsync(
                buffer.AsMemory(0, 1), cancellationToken);
            if (read == 0)
            {
                return Finish(builder, true);
            }
            if (buffer[0] == '\n')
            {
                return Finish(builder, false);
            }
            if (builder.Length >= limit)
            {
                throw new IOException("line exceeds maximum length");
            }
            builder.Append(buffer[0]);
        }
    }

    private static string? Finish(StringBuilder builder, bool eof)
    {
        if (eof && builder.Length == 0)
        {
            return null;
        }
        if (builder.Length > 0 && builder[^1] == '\r')
        {
            builder.Length--;
        }
        return builder.ToString();
    }
}
