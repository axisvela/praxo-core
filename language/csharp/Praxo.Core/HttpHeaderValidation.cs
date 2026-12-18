namespace Praxo.Core;

internal static class HttpHeaderValidation
{
    public static void RequireValue(string value, string code)
    {
        if (value.Contains('\r') || value.Contains('\n') || value.Contains('\0'))
        {
            throw new PraxoException(code, "http: invalid request header");
        }
    }

    public static void RequireHeader(string name, string value, string code)
    {
        if (name.Length == 0)
        {
            throw new PraxoException(code, "http: invalid request header");
        }
        foreach (var character in name)
        {
            if (character <= 32 || character >= 127
                || "()<>@,;:\\\"/[]?={}".Contains(character))
            {
                throw new PraxoException(code, "http: invalid request header");
            }
        }
        RequireValue(value, code);
    }
}
