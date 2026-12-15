// A framework-only stand-in for a service: it serves the platform health contract
// (/health/readiness on MANAGEMENT_PORT) and nothing else, so an S8c boot proves the IMAGE.
static int Port(int fallback, params string[] keys)
{
    foreach (var k in keys)
    {
        if (int.TryParse(Environment.GetEnvironmentVariable(k), out var p)) return p;
    }
    return fallback;
}

var service = Port(8080, "SERVER_PORT", "GRPC_PORT");
var management = Port(service + 1, "MANAGEMENT_PORT");

var app = WebApplication.CreateBuilder(args).Build();
app.Urls.Clear();
app.Urls.Add($"http://0.0.0.0:{service}");
app.Urls.Add($"http://0.0.0.0:{management}");
foreach (var path in new[] { "/", "/health/readiness", "/health/liveness" })
{
    app.MapGet(path, () => "ok");
}
app.Run();
