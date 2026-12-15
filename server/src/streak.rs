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
