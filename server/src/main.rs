use birdhouse_server::{router, AppState, Config};
use sqlx::postgres::PgPoolOptions;
use std::net::SocketAddr;

#[tokio::main]
async fn main() {
    // ureq is built rustls-no-provider; ring is the TLS provider and
    // also signs FCM JWTs. Install once, before any outbound HTTPS.
    // (ring over aws-lc: no cmake/go build toolchain on the VPS image.)
    #[allow(deprecated)]
    let _ = rustls::crypto::ring::default_provider().install_default();
    let config = Config::from_env().unwrap_or_else(|e| {
        eprintln!("config error: {e}");
        std::process::exit(2);
    });
    let pool = PgPoolOptions::new()
        .max_connections(10) // two users; Postgres on the same box
        .connect(&config.database_url)
        .await
        .unwrap_or_else(|e| {
            eprintln!(
                "database connection failed: {}",
                e.to_string().chars().take(160).collect::<String>()
            );
            std::process::exit(1);
        });
    sqlx::migrate!("./migrations")
        .run(&pool)
        .await
        .unwrap_or_else(|e| {
            eprintln!("migration failed: {e}");
            std::process::exit(1);
        });

    let addr: SocketAddr = config.bind_addr.parse().unwrap_or_else(|_| {
        eprintln!("BIND_ADDR is not a socket address: {}", config.bind_addr);
        std::process::exit(2);
    });
    let listener = tokio::net::TcpListener::bind(addr)
        .await
        .unwrap_or_else(|e| {
            eprintln!("bind {addr} failed: {e}");
            std::process::exit(1);
        });
    let state = AppState::new(pool, config); // logs push/media status
                                             // Maze Chase authors its grids in code: report a broken one at boot
                                             // rather than inside a match.
    let map_issues = birdhouse_server::maze::map_issues();
    if map_issues.is_empty() {
        println!("maze chase maps: all sound");
    } else {
        for issue in map_issues {
            eprintln!("maze chase map issue: {issue}");
        }
    }
    // Economy reconciler: expiring promises, idle games and weekly goal
    // catch-up run here, never inside a GET handler.
    {
        let economy_state = state.clone();
        tokio::spawn(async move {
            birdhouse_server::economy::reconcile_loop(economy_state).await;
        });
    }
    println!("birdhouse-server listening on {addr}");
    axum::serve(
        listener,
        router(state).into_make_service_with_connect_info::<SocketAddr>(),
    )
    .with_graceful_shutdown(async {
        let _ = tokio::signal::ctrl_c().await;
    })
    .await
    .unwrap();
}
