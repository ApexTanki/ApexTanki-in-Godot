namespace Arena.Contracts;

/// <summary>Body of every non-2xx REST response: <c>{ "error": { "code", "message" } }</c>.</summary>
public sealed record ApiError(ApiErrorBody Error)
{
    public static ApiError Create(string code, string message) => new(new ApiErrorBody(code, message));
}

public sealed record ApiErrorBody(string Code, string Message);
