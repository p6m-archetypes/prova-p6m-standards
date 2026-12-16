// A stdlib-only stand-in for a service: it serves the platform health contract
// (/health/readiness on MANAGEMENT_PORT) and nothing else, so an S8c boot proves the IMAGE.
package main

import (
	"net/http"
	"os"
	"strconv"
)

func health(w http.ResponseWriter, r *http.Request) {
	switch r.URL.Path {
	case "/", "/health/readiness", "/health/liveness":
		w.Write([]byte("ok"))
	default:
		http.NotFound(w, r)
	}
}

func port(fallback int, keys ...string) int {
	for _, k := range keys {
		if p, err := strconv.Atoi(os.Getenv(k)); err == nil {
			return p
		}
	}
	return fallback
}

func main() {
	service := port(8080, "SERVER_PORT", "GRPC_PORT")
	management := port(service+1, "MANAGEMENT_PORT")
	go http.ListenAndServe(":"+strconv.Itoa(management), http.HandlerFunc(health))
	if err := http.ListenAndServe(":"+strconv.Itoa(service), http.HandlerFunc(health)); err != nil {
		panic(err)
	}
}
