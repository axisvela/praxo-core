namespace IndustrialMaintenance.Domain;

public sealed class AppException : Exception
{
    public AppException(int status, string code, string message) : base(message)
    {
        Status = status;
        Code = code;
    }

    public int Status { get; }

    public string Code { get; }
}
