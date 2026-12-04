using Arena.Server.Http;

namespace Arena.Server.Maps;

/// <summary>GET /api/maps (anonymous).</summary>
public static class MapEndpoints
{
    public static IEndpointRouteBuilder MapMapEndpoints(this IEndpointRouteBuilder app)
    {
        app.MapGet("/api/maps", (MapCatalog catalog) => ApiResults.Ok(catalog.All)).AllowAnonymous();
        return app;
    }
}
