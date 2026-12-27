//! Economy backend tests.
//!
//! Each test creates its own throwaway Postgres database, runs the real
//! migrations and drives the economy service functions directly against it.
//! Run with:
//!
//!   TEST_DATABASE_URL=postgres://user:pass@127.0.0.1:5432/postgres \
//!     cargo test --test economy
//!
//! The URL must be plain (no query parameters) and the role needs CREATEDB.
use axum::extract::State;
use axum::Json;
use birdhouse_server::{economy, AppState, AuthUser, Config};
use chrono::NaiveDate;
use sqlx::postgres::PgPoolOptions;
use sqlx::{AssertSqlSafe, PgPool};
use std::time::Duration;
use uuid::Uuid;

struct Fixture {
    state: AppState,
    admin: PgPool,
    db: String,
    couple_id: Uuid,
    a: Uuid,
    b: Uuid,
    day: NaiveDate,
}

impl Fixture {
    async fn new() -> Self {
        let base = std::env::var("TEST_DATABASE_URL").expect(
            "TEST_DATABASE_URL must point at a disposable Postgres database (role needs CREATEDB)",
        );
        assert!(
            !base.contains('?'),
            "TEST_DATABASE_URL must not carry query parameters"
        );
        let (prefix, _) = base
            .rsplit_once('/')
            .expect("TEST_DATABASE_URL needs a database name");
        let db = format!("birdhouse_test_{}", Uuid::new_v4().simple());
        let admin = PgPoolOptions::new()
            .max_connections(3)
            .connect(&base)
            .await
            .expect("connect TEST_DATABASE_URL");
        sqlx::query(AssertSqlSafe(format!("CREATE DATABASE {db}")))
            .execute(&admin)
            .await
            .expect("create test database");
        let url = format!("{prefix}/{db}");
        let pool = PgPoolOptions::new()
            .max_connections(8)
            .acquire_timeout(Duration::from_secs(10))
            .connect(&url)
            .await
            .expect("connect test database");
        sqlx::migrate!("./migrations")
            .run(&pool)
            .await
            .expect("run migrations");

        let config = Config {
            database_url: String::new(),
            bind_addr: "127.0.0.1:0".into(),
            trust_proxy: false,
            streak_utc_offset_minutes: 60,
            access_ttl_minutes: 15,
            refresh_ttl_days: 30,
        };
        let state = AppState::new(pool.clone(), config);

        let couple_id = Uuid::new_v4();
        let a = Uuid::new_v4();
        let b = Uuid::new_v4();
        for (id, name) in [(a, "user_a"), (b, "user_b")] {
            sqlx::query(
                "INSERT INTO users (id, username, username_lower, password_hash, recovery_hash)
                 VALUES ($1,$2,$2,'x','x')",
            )
            .bind(id)
            .bind(name)
            .execute(&pool)
            .await
            .expect("insert user");
        }
        sqlx::query("INSERT INTO couples (id) VALUES ($1)")
            .bind(couple_id)
            .execute(&pool)
            .await
            .expect("insert couple");
        for id in [a, b] {
            sqlx::query(
                "INSERT INTO couple_members (couple_id, user_id, active) VALUES ($1,$2,true)",
            )
            .bind(couple_id)
            .bind(id)
            .execute(&pool)
            .await
            .expect("insert member");
        }
        // "Today" in UTC so weekly windows line up with rows inserted with
        // now() by the tests.
        let day = chrono::Utc::now().date_naive();
        Self {
            state,
            admin,
            db,
            couple_id,
            a,
            b,
            day,
        }
    }

    fn ctx(&self, who: Uuid) -> economy::Ctx {
        economy::Ctx {
            couple_id: self.couple_id,
            user_id: who,
            day: self.day,
        }
    }

    async fn seed(&self, who: Uuid, amount: i64) {
        economy::earn(
            &self.state,
            self.couple_id,
            who,
            self.day,
            "seed",
            &Uuid::new_v4().to_string(),
            amount,
            0,
        )
        .await
        .expect("seed coins");
    }

    async fn scalar_i64(&self, sql: &'static str) -> i64 {
        sqlx::query_scalar(sql)
            .fetch_one(&self.state.pool)
            .await
            .unwrap()
    }

    async fn finish(self) {
        drop(self.state);
        let _ = sqlx::query(AssertSqlSafe(format!(
            "DROP DATABASE {} WITH (FORCE)",
            self.db
        )))
        .execute(&self.admin)
        .await;
    }
}

#[tokio::test]
async fn dual_partner_reward_is_idempotent() {
    let f = Fixture::new().await;
    for _ in 0..2 {
        for who in [f.a, f.b] {
            economy::earn(
                &f.state,
                f.couple_id,
                who,
                f.day,
                "daily_spark",
                &f.day.to_string(),
                20,
                10,
            )
            .await
            .unwrap();
        }
    }
    let a = economy::balance(&f.state, f.couple_id, "personal", Some(f.a))
        .await
        .unwrap();
    let b = economy::balance(&f.state, f.couple_id, "personal", Some(f.b))
        .await
        .unwrap();
    assert_eq!((a, b), (20, 20));
    assert_eq!(f.scalar_i64("SELECT count(*) FROM coin_ledger").await, 2);
    assert_eq!(f.scalar_i64("SELECT count(*) FROM affection_xp").await, 2);
    f.finish().await;
}

#[tokio::test]
async fn daily_cap_blocks_extra_earn() {
    let f = Fixture::new().await;
    let mut granted = 0;
    for i in 0..3 {
        if economy::earn(
            &f.state,
            f.couple_id,
            f.a,
            f.day,
            "note",
            &format!("note_{i}"),
            5,
            5,
        )
        .await
        .unwrap()
        {
            granted += 1;
        }
    }
    assert_eq!(granted, 2, "note cap is 2/day");
    let a = economy::balance(&f.state, f.couple_id, "personal", Some(f.a))
        .await
        .unwrap();
    assert_eq!(a, 10);
    f.finish().await;
}

#[tokio::test]
async fn weekly_goal_pays_once() {
    let f = Fixture::new().await;
    for i in 0..3 {
        sqlx::query("INSERT INTO love_notes (id, couple_id, author_id, body) VALUES ($1,$2,$3,$4)")
            .bind(Uuid::new_v4())
            .bind(f.couple_id)
            .bind(f.a)
            .bind(format!("note {i}"))
            .execute(&f.state.pool)
            .await
            .unwrap();
    }
    assert!(economy::evaluate_weekly_house(&f.state, f.couple_id, f.day)
        .await
        .unwrap());
    assert!(
        !economy::evaluate_weekly_house(&f.state, f.couple_id, f.day)
            .await
            .unwrap()
    );
    let a = economy::balance(&f.state, f.couple_id, "personal", Some(f.a))
        .await
        .unwrap();
    let b = economy::balance(&f.state, f.couple_id, "personal", Some(f.b))
        .await
        .unwrap();
    assert_eq!((a, b), (60, 60));
    f.finish().await;
}

#[tokio::test]
async fn duplicate_buy_returns_cached_response() {
    let f = Fixture::new().await;
    f.seed(f.a, 500).await;
    let ctx = f.ctx(f.a);
    let first = economy::buy_item(
        &f.state,
        &ctx,
        "acc_scarf",
        "house",
        "personal",
        "buy-idem-0001",
    )
    .await
    .unwrap();
    let second = economy::buy_item(
        &f.state,
        &ctx,
        "acc_scarf",
        "house",
        "personal",
        "buy-idem-0001",
    )
    .await
    .unwrap();
    assert_eq!(first, second);
    let a = economy::balance(&f.state, f.couple_id, "personal", Some(f.a))
        .await
        .unwrap();
    assert_eq!(a, 350, "charged once");
    assert_eq!(f.scalar_i64("SELECT count(*) FROM house_items").await, 1);
    assert_eq!(
        f.scalar_i64("SELECT count(*) FROM coin_ledger WHERE kind = 'spend'")
            .await,
        1
    );
    assert_eq!(
        f.scalar_i64("SELECT count(*) FROM economy_requests").await,
        1
    );
    f.finish().await;
}

#[tokio::test]
async fn concurrent_purchases_cannot_overdraw() {
    let f = Fixture::new().await;
    f.seed(f.a, 200).await;
    let s1 = f.state.clone();
    let s2 = f.state.clone();
    let c1 = f.ctx(f.a);
    let c2 = c1;
    let h1 = tokio::spawn(async move {
        economy::buy_item(&s1, &c1, "acc_scarf", "house", "personal", "conc-buy-0001").await
    });
    let h2 = tokio::spawn(async move {
        economy::buy_item(&s2, &c2, "acc_scarf", "house", "personal", "conc-buy-0002").await
    });
    let (r1, r2) = (h1.await.unwrap(), h2.await.unwrap());
    let oks = [r1.is_ok(), r2.is_ok()].iter().filter(|v| **v).count();
    assert_eq!(oks, 1, "exactly one purchase wins");
    let a = economy::balance(&f.state, f.couple_id, "personal", Some(f.a))
        .await
        .unwrap();
    assert_eq!(a, 50);
    assert_eq!(f.scalar_i64("SELECT count(*) FROM house_items").await, 1);
    f.finish().await;
}

#[tokio::test]
async fn insufficient_funds_leaves_no_rows() {
    let f = Fixture::new().await;
    f.seed(f.a, 50).await;
    let ctx = f.ctx(f.a);
    let err = economy::buy_item(
        &f.state,
        &ctx,
        "acc_scarf",
        "house",
        "personal",
        "poor-idem-0001",
    )
    .await
    .unwrap_err();
    assert_eq!(err.1, "insufficient_funds");
    let a = economy::balance(&f.state, f.couple_id, "personal", Some(f.a))
        .await
        .unwrap();
    assert_eq!(a, 50);
    assert_eq!(f.scalar_i64("SELECT count(*) FROM house_items").await, 0);
    assert_eq!(
        f.scalar_i64("SELECT count(*) FROM coin_ledger WHERE kind='spend'")
            .await,
        0
    );
    assert_eq!(
        f.scalar_i64("SELECT count(*) FROM economy_requests").await,
        0
    );
    f.finish().await;
}

#[tokio::test]
async fn custom_reward_buy_creates_promise_and_xp() {
    let f = Fixture::new().await;
    f.seed(f.a, 500).await;
    let made = economy::create_custom(
        &f.state,
        &f.ctx(f.b),
        "Breakfast in bed on call",
        Some("Pancakes, both cameras on"),
        100,
        "custom-create-0001",
    )
    .await
    .unwrap();
    let id: Uuid = made["id"].as_str().unwrap().parse().unwrap();

    // Author cannot buy their own reward.
    let own = economy::buy_custom(&f.state, &f.ctx(f.b), id, "custom-buy-0000").await;
    assert!(own.is_err());

    let bought = economy::buy_custom(&f.state, &f.ctx(f.a), id, "custom-buy-0001")
        .await
        .unwrap();
    assert!(bought["promise_id"].is_string());
    let a = economy::balance(&f.state, f.couple_id, "personal", Some(f.a))
        .await
        .unwrap();
    assert_eq!(a, 400);
    let xp: i64 = sqlx::query_scalar(
        "SELECT coalesce(sum(points),0)::bigint FROM affection_xp WHERE user_id=$1",
    )
    .bind(f.a)
    .fetch_one(&f.state.pool)
    .await
    .unwrap();
    assert_eq!(xp, 10, "gift sent XP");
    let state: String = sqlx::query_scalar("SELECT state FROM promises")
        .fetch_one(&f.state.pool)
        .await
        .unwrap();
    assert_eq!(state, "purchased");
    f.finish().await;
}

#[tokio::test]
async fn promise_lifecycle_refund_once_and_redeem() {
    let f = Fixture::new().await;
    f.seed(f.a, 500).await;
    let ctx_a = f.ctx(f.a);
    let ctx_b = f.ctx(f.b);

    // Decline refunds once.
    economy::buy_item(
        &f.state,
        &ctx_a,
        "promise_movie",
        "partner",
        "personal",
        "prom-buy-0001",
    )
    .await
    .unwrap();
    let id: Uuid = sqlx::query_scalar("SELECT id FROM promises")
        .fetch_one(&f.state.pool)
        .await
        .unwrap();
    assert_eq!(
        economy::balance(&f.state, f.couple_id, "personal", Some(f.a))
            .await
            .unwrap(),
        250
    );
    economy::promise_action(&f.state, &ctx_b, id, "decline", None)
        .await
        .unwrap();
    assert_eq!(
        economy::balance(&f.state, f.couple_id, "personal", Some(f.a))
            .await
            .unwrap(),
        500
    );
    assert!(
        economy::promise_action(&f.state, &ctx_b, id, "decline", None)
            .await
            .is_err()
    );
    assert_eq!(
        f.scalar_i64("SELECT count(*) FROM coin_ledger WHERE kind = 'refund'")
            .await,
        1
    );

    // Full happy path on a second promise: bought -> accepted -> scheduled
    // -> redeemed (recipient), which completes the plan.
    economy::buy_item(
        &f.state,
        &ctx_a,
        "promise_movie",
        "partner",
        "personal",
        "prom-buy-0002",
    )
    .await
    .unwrap();
    let id: Uuid = sqlx::query_scalar(
        "SELECT id FROM promises WHERE state = 'purchased' ORDER BY created_at DESC LIMIT 1",
    )
    .fetch_one(&f.state.pool)
    .await
    .unwrap();
    economy::promise_action(&f.state, &ctx_b, id, "accept", None)
        .await
        .unwrap();
    assert!(
        economy::promise_action(&f.state, &ctx_b, id, "redeem", None)
            .await
            .is_err(),
        "cannot redeem before scheduling"
    );
    let when = chrono::Utc::now() + chrono::Duration::days(2);
    economy::promise_action(&f.state, &ctx_a, id, "schedule", Some(when))
        .await
        .unwrap();
    economy::promise_action(&f.state, &ctx_b, id, "redeem", None)
        .await
        .unwrap();
    let (state, plan): (String, Option<Uuid>) =
        sqlx::query_as("SELECT state, plan_id FROM promises WHERE id=$1")
            .bind(id)
            .fetch_one(&f.state.pool)
            .await
            .unwrap();
    assert_eq!(state, "completed");
    let plan_state: String = sqlx::query_scalar("SELECT status FROM plans WHERE id=$1")
        .bind(plan.unwrap())
        .fetch_one(&f.state.pool)
        .await
        .unwrap();
    assert_eq!(plan_state, "done");
    // plan_done reward paid to both on top of the 10 XP gift XP.
    assert_eq!(
        economy::balance(&f.state, f.couple_id, "personal", Some(f.b))
            .await
            .unwrap(),
        10
    );
    f.finish().await;
}

#[tokio::test]
async fn plan_cancel_and_delete_reset_promise() {
    let f = Fixture::new().await;
    f.seed(f.a, 1000).await;
    let ctx_a = f.ctx(f.a);
    let ctx_b = f.ctx(f.b);
    economy::buy_item(
        &f.state,
        &ctx_a,
        "promise_dinner",
        "partner",
        "personal",
        "prom-buy-0010",
    )
    .await
    .unwrap();
    let id: Uuid = sqlx::query_scalar("SELECT id FROM promises")
        .fetch_one(&f.state.pool)
        .await
        .unwrap();
    economy::promise_action(&f.state, &ctx_b, id, "accept", None)
        .await
        .unwrap();
    let when = chrono::Utc::now() + chrono::Duration::days(1);
    economy::promise_action(&f.state, &ctx_a, id, "schedule", Some(when))
        .await
        .unwrap();
    let plan: Uuid = sqlx::query_scalar("SELECT plan_id FROM promises WHERE id=$1")
        .bind(id)
        .fetch_one(&f.state.pool)
        .await
        .unwrap();
    economy::on_plan_status(&f.state, f.couple_id, plan, "planned", "cancelled")
        .await
        .unwrap();
    let (state, plan_now): (String, Option<Uuid>) =
        sqlx::query_as("SELECT state, plan_id FROM promises WHERE id=$1")
            .bind(id)
            .fetch_one(&f.state.pool)
            .await
            .unwrap();
    assert_eq!(state, "accepted");
    assert!(plan_now.is_none());

    // Schedule again, then delete the plan: same reset, never a refund.
    economy::promise_action(&f.state, &ctx_a, id, "schedule", Some(when))
        .await
        .unwrap();
    let plan: Uuid = sqlx::query_scalar("SELECT plan_id FROM promises WHERE id=$1")
        .bind(id)
        .fetch_one(&f.state.pool)
        .await
        .unwrap();
    economy::on_plan_deleted(&f.state, f.couple_id, plan)
        .await
        .unwrap();
    let (state, plan_now): (String, Option<Uuid>) =
        sqlx::query_as("SELECT state, plan_id FROM promises WHERE id=$1")
            .bind(id)
            .fetch_one(&f.state.pool)
            .await
            .unwrap();
    assert_eq!(state, "accepted");
    assert!(plan_now.is_none());
    assert_eq!(
        f.scalar_i64("SELECT count(*) FROM coin_ledger WHERE kind='refund'")
            .await,
        0
    );
    f.finish().await;
}

#[tokio::test]
async fn game_reward_thresholds() {
    let f = Fixture::new().await;
    let users = vec![f.a, f.b];
    let g1 = Uuid::new_v4();
    // Too short: pays nothing.
    economy::award_game(
        &f.state,
        f.couple_id,
        g1,
        "chess",
        Some(f.a),
        true,
        10,
        10,
        &users,
        f.day,
    )
    .await
    .unwrap();
    assert_eq!(f.scalar_i64("SELECT count(*) FROM coin_ledger").await, 0);
    // Too few turns for a turn-based kind: pays nothing.
    economy::award_game(
        &f.state,
        f.couple_id,
        g1,
        "chess",
        Some(f.a),
        true,
        1,
        600,
        &users,
        f.day,
    )
    .await
    .unwrap();
    assert_eq!(f.scalar_i64("SELECT count(*) FROM coin_ledger").await, 0);
    // Eligible natural finish: 10 to each, 5 bonus to the winner.
    economy::award_game(
        &f.state,
        f.couple_id,
        g1,
        "chess",
        Some(f.a),
        true,
        10,
        600,
        &users,
        f.day,
    )
    .await
    .unwrap();
    assert_eq!(
        economy::balance(&f.state, f.couple_id, "personal", Some(f.a))
            .await
            .unwrap(),
        15
    );
    assert_eq!(
        economy::balance(&f.state, f.couple_id, "personal", Some(f.b))
            .await
            .unwrap(),
        10
    );
    // Replay pays nothing.
    economy::award_game(
        &f.state,
        f.couple_id,
        g1,
        "chess",
        Some(f.a),
        true,
        10,
        600,
        &users,
        f.day,
    )
    .await
    .unwrap();
    assert_eq!(
        economy::balance(&f.state, f.couple_id, "personal", Some(f.a))
            .await
            .unwrap(),
        15
    );
    // Resignation after thresholds: play only, no bonus.
    let g2 = Uuid::new_v4();
    economy::award_game(
        &f.state,
        f.couple_id,
        g2,
        "chess",
        Some(f.b),
        false,
        10,
        600,
        &users,
        f.day,
    )
    .await
    .unwrap();
    assert_eq!(
        economy::balance(&f.state, f.couple_id, "personal", Some(f.b))
            .await
            .unwrap(),
        20
    );
    f.finish().await;
}

#[tokio::test]
async fn pet_name_needs_two_to_agree() {
    let f = Fixture::new().await;
    let auth = |who: Uuid| AuthUser {
        user_id: who,
        username: String::new(),
        session_id: Uuid::new_v4(),
        family_id: Uuid::new_v4(),
        couple_id: Some(f.couple_id),
        house_id: None,
        timezone: None,
        partner_timezone: None,
    };
    let read = |sql: &'static str| {
        let pool = f.state.pool.clone();
        let id = f.couple_id;
        async move {
            sqlx::query_as::<_, (Option<String>, Option<String>)>(sql)
                .bind(id)
                .fetch_one(&pool)
                .await
                .unwrap()
        }
    };
    let q = "SELECT pet_name, pet_name_proposal FROM couples WHERE id = $1";

    // A proposes: the proposal waits, the name stays unset.
    let _ = economy::pet_propose(
        State(f.state.clone()),
        auth(f.a),
        Json(economy::PetNameBody {
            name: "Chirp".into(),
        }),
    )
    .await
    .expect("propose");
    assert_eq!(read(q).await, (None, Some("Chirp".into())));

    // Agreement takes two: your own proposal is not acceptance.
    economy::pet_accept(State(f.state.clone()), auth(f.a))
        .await
        .expect_err("own proposal is not acceptance");
    let _ = economy::pet_accept(State(f.state.clone()), auth(f.b))
        .await
        .expect("partner accepts");
    assert_eq!(read(q).await, (Some("Chirp".into()), None));

    // Blank and over-long names never land.
    economy::pet_propose(
        State(f.state.clone()),
        auth(f.a),
        Json(economy::PetNameBody { name: "   ".into() }),
    )
    .await
    .expect_err("blank name");
    economy::pet_propose(
        State(f.state.clone()),
        auth(f.a),
        Json(economy::PetNameBody {
            name: "x".repeat(21),
        }),
    )
    .await
    .expect_err("name too long");

    f.finish().await;
}
