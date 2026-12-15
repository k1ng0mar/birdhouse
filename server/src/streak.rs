//! Streak freeze/repair (Umar, 2026-12-15): bank a freeze every 7 days
//! together, max 2; Pip auto-uses a freeze on a missed day; otherwise the
//! next day is a repair window (Spark from both + one shared action).
//! A streak day completes when both partners answered that day's Spark.
use chrono::NaiveDate;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Streak {
    pub count: i32,
    pub freezes: i32,
    pub last_day: Option<NaiveDate>,
    pub repair_deadline: Option<NaiveDate>,
}

pub const MAX_FREEZES: i32 = 2;

fn bank_freezes(before: i32, after: i32, freezes: i32) -> i32 {
    let earned = after / 7 - before / 7;
    (freezes + earned).min(MAX_FREEZES)
}

impl Streak {
    /// Both partners completed `today`. Idempotent within the day.
    pub fn on_both_active(mut self, today: NaiveDate) -> Self {
        let Some(last) = self.last_day else {
            self.count = 1;
            self.last_day = Some(today);
            return self;
        };
        let gap = (today - last).num_days();
        if gap <= 0 {
            return self; // already counted today (or clock skew)
        }
        if self.repair_deadline.is_some_and(|d| today > d) {
            // Repair window lapsed unused: streak restarts today.
            self.repair_deadline = None;
            self.count = 1;
            self.last_day = Some(today);
            return self;
        }
        if self.repair_deadline.is_some() {
            // Inside the repair window: today being active is necessary but
            // not sufficient; complete_repair decides. Do not advance yet.
            return self;
        }
        let missed = gap - 1;
        if missed == 0 {
            let before = self.count;
            self.count += 1;
            self.freezes = bank_freezes(before, self.count, self.freezes);
        } else if self.freezes >= missed as i32 {
            // Freeze(s) auto-used, one per missed day. Pip covers the gap.
            self.freezes -= missed as i32;
            let before = self.count;
            self.count += 1;
            self.freezes = bank_freezes(before, self.count, self.freezes);
        } else if missed == 1 {
            // One missed day, no freeze: today is the repair window.
            self.repair_deadline = Some(today);
            return self; // last_day stays; count preserved pending repair
        } else {
            self.count = 1; // gap too long; freezes kept, not wasted
        }
        self.last_day = Some(today);
        self
    }

    /// Attempt repair on the deadline day. Needs both Sparks done today
    /// (checked by caller passing `both_spark_today`) plus one shared
    /// action today (canvas/note/game, checked by caller).
    pub fn complete_repair(
        mut self,
        today: NaiveDate,
        both_spark_today: bool,
        shared_action_today: bool,
    ) -> Result<Self, &'static str> {
        if self.repair_deadline != Some(today) {
            return Err("no repair window today");
        }
        if !both_spark_today {
            return Err("both partners must answer today's Spark");
        }
        if !shared_action_today {
            return Err("one shared action today is still needed");
        }
        let before = self.count;
        self.count += 2; // the repaired day + today
        self.freezes = bank_freezes(before, self.count, self.freezes);
        self.last_day = Some(today);
        self.repair_deadline = None;
        Ok(self)
    }
}

// ---------- per-partner timezone day ----------
//
// Each partner sets an IANA timezone (PUT /v1/me/timezone). The couple
// day is the earlier of the two partners' local dates: the day flips
// only once both partners have crossed their own midnight, so nobody's
// day is cut short and both always see the same Spark. With Lagos
// (UTC+1) and Brussels (UTC+1/+2) the couple day starts at Brussels
// midnight in summer, Lagos midnight in winter. A partner who has not
// set a timezone falls back to the fixed STREAK_UTC_OFFSET_MINUTES.
use chrono::{DateTime, TimeZone, Utc};

/// Canonical IANA name if valid, e.g. "Europe/Brussels".
pub fn valid_timezone(name: &str) -> Option<String> {
    name.parse::<chrono_tz::Tz>()
        .ok()
        .map(|tz| tz.name().to_string())
}

fn local_date(
    tz_name: Option<&str>,
    fallback_offset_minutes: i64,
    now: DateTime<Utc>,
) -> NaiveDate {
    match tz_name.and_then(|n| n.parse::<chrono_tz::Tz>().ok()) {
        Some(tz) => now.with_timezone(&tz).date_naive(),
        None => (now + chrono::Duration::minutes(fallback_offset_minutes)).date_naive(),
    }
}

/// The couple's current day given both partners' timezones.
pub fn couple_day(
    tz_a: Option<&str>,
    tz_b: Option<&str>,
    fallback_offset_minutes: i64,
    now: DateTime<Utc>,
) -> NaiveDate {
    local_date(tz_a, fallback_offset_minutes, now).min(local_date(
        tz_b,
        fallback_offset_minutes,
        now,
    ))
}

/// UTC instant the couple day `day` began: the later of the two local
/// midnights (the day starts when the second partner crosses midnight).
/// Used to window "shared action today" checks.
pub fn couple_day_start_utc(
    tz_a: Option<&str>,
    tz_b: Option<&str>,
    fallback_offset_minutes: i64,
    day: NaiveDate,
) -> DateTime<Utc> {
    let midnight = |tz_name: Option<&str>| -> DateTime<Utc> {
        match tz_name.and_then(|n| n.parse::<chrono_tz::Tz>().ok()) {
            Some(tz) => {
                let naive = day.and_hms_opt(0, 0, 0).unwrap();
                // Midnight can be skipped by a DST jump in some zones;
                // earliest valid instant of the day is the right start.
                match tz.from_local_datetime(&naive) {
                    chrono::LocalResult::Single(t) => t.with_timezone(&Utc),
                    chrono::LocalResult::Ambiguous(t, _) => t.with_timezone(&Utc),
                    chrono::LocalResult::None => {
                        // Walk forward to the first instant that exists.
                        let mut probe = naive;
                        loop {
                            probe += chrono::Duration::minutes(15);
                            if let chrono::LocalResult::Single(t) = tz.from_local_datetime(&probe) {
                                break t.with_timezone(&Utc);
                            }
                        }
                    }
                }
            }
            None => (day.and_hms_opt(0, 0, 0).unwrap()
                - chrono::Duration::minutes(fallback_offset_minutes))
            .and_utc(),
        }
    };
    midnight(tz_a).max(midnight(tz_b))
}
