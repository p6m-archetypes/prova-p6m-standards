package fixture;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.Set;

/**
 * A JDK-only stand-in for a service: it serves the platform health contract (/health/readiness on
 * MANAGEMENT_PORT) and nothing else, so an S8c boot proves the IMAGE, not the app.
 */
public final class Main {
  private static final Set<String> HEALTH = Set.of("/", "/health/readiness", "/health/liveness");

  private static void health(HttpExchange exchange) throws IOException {
    boolean ok = HEALTH.contains(exchange.getRequestURI().getPath());
    byte[] body = (ok ? "ok" : "not found").getBytes(StandardCharsets.UTF_8);
    exchange.sendResponseHeaders(ok ? 200 : 404, body.length);
    exchange.getResponseBody().write(body);
    exchange.close();
  }

  private static int port(int fallback, String... keys) {
    for (String k : keys) {
      try {
        return Integer.parseInt(System.getenv(k));
      } catch (NumberFormatException e) {
        // unset or not a number: try the next key
      }
    }
    return fallback;
  }

  private static void serve(int port) throws IOException {
    HttpServer server = HttpServer.create(new InetSocketAddress("0.0.0.0", port), 0);
    server.createContext("/", Main::health);
    server.start();
  }

  public static void main(String[] args) throws IOException {
    int service = port(8080, "SERVER_PORT", "GRPC_PORT");
    serve(port(service + 1, "MANAGEMENT_PORT"));
    serve(service);
  }
}
