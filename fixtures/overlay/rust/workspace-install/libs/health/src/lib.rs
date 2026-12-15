//! A std-only stand-in for an existing application's code: it serves the platform health contract
//! (/health/readiness on MANAGEMENT_PORT) and nothing else, so an E8 boot proves the IMAGE.
use std::io::{Read, Write};
use std::net::TcpListener;
use std::{env, thread};

fn serve(port: u16) {
    let listener = TcpListener::bind(("0.0.0.0", port)).expect("bind");
    for stream in listener.incoming().flatten() {
        let mut stream = stream;
        let mut buf = [0u8; 1024];
        let n = stream.read(&mut buf).unwrap_or(0);
        let request = String::from_utf8_lossy(&buf[..n]);
        let path = request.split_whitespace().nth(1).unwrap_or("");
        let ok = matches!(path, "/" | "/health/readiness" | "/health/liveness");
        let (status, body) = if ok { ("200 OK", "ok") } else { ("404 Not Found", "not found") };
        let _ = write!(
            stream,
            "HTTP/1.1 {status}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
            body.len()
        );
    }
}

fn port(keys: &[&str], fallback: u16) -> u16 {
    keys.iter()
        .find_map(|k| env::var(k).ok().and_then(|v| v.parse().ok()))
        .unwrap_or(fallback)
}

/// Serve the service port, and the health contract on the management port.
pub fn run() {
    let service = port(&["SERVER_PORT", "GRPC_PORT"], 8080);
    let management = port(&["MANAGEMENT_PORT"], service + 1);
    thread::spawn(move || serve(management));
    serve(service);
}
