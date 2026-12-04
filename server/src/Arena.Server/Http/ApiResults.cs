using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Realtime;

namespace Arena.Server.Http;

/// <summary>Helpers that pin every REST response to the shared <see cref="ArenaJson.Options"/> and the ApiError shape.</summary>
public static class ApiResults
{
    public static IResult Ok<T>(T value)
        => Results.Json(value, ArenaJson.Options, contentType: null, statusCode: StatusCodes.Status200OK);

    public static IResult Error(int statusCode, string code, string? message = null)
        => Results.Json(
            ApiError.Create(code, message ?? ErrorCodes.DefaultMessage(code)),
            ArenaJson.Options,
            contentType: null,
            statusCode: statusCode);

    public static IResult BadRequest(string code, string? message = null)
        => Error(StatusCodes.Status400BadRequest, code, message);

    public static IResult Unauthorized(string code = ErrorCodes.Unauthorized, string? message = null)
        => Error(StatusCodes.Status401Unauthorized, code, message);

    public static IResult Conflict(string code, string? message = null)
        => Error(StatusCodes.Status409Conflict, code, message);

    /// <summary>
    /// Reads a JSON body without a content-type gate. Returns null for an empty, malformed or non-object body so the
    /// caller can answer <c>400 validation_failed</c>.
    /// </summary>
    public static async Task<T?> ReadBodyAsync<T>(HttpContext context, CancellationToken cancellationToken)
        where T : class
    {
        try
        {
            return await JsonSerializer.DeserializeAsync<T>(context.Request.Body, ArenaJson.Options, cancellationToken)
                .ConfigureAwait(false);
        }
        catch (JsonException)
        {
            return null;
        }
        catch (NotSupportedException)
        {
            return null;
        }
    }

    public static async Task WriteErrorAsync(HttpContext context, int statusCode, string code, string? message = null)
    {
        context.Response.StatusCode = statusCode;
        await context.Response
            .WriteAsJsonAsync(ApiError.Create(code, message ?? ErrorCodes.DefaultMessage(code)), ArenaJson.Options, context.RequestAborted)
            .ConfigureAwait(false);
    }
}
