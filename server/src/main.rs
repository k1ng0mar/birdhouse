use birdhouse_server::{router, AppState, Config};
use sqlx::postgres::PgPoolOptions;
use std::net::SocketAddr;

#[tokio::main]
async fn main() {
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
    println!("birdhouse-server listening on {addr}");
    axum::serve(
        listener,
        router(AppState::new(pool, config)).into_make_service_with_connect_info::<SocketAddr>(),
    )
    .with_graceful_shutdown(async {
        let _ = tokio::signal::ctrl_c().await;
    })
    .await
    .unwrap();
}
