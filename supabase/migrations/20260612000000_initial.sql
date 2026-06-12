-- Komorebi Habits — initial Supabase schema
-- Derived from Room DB schema v7.
-- Timestamps: BIGINT epoch-ms (matches Room INTEGER affinity).
-- Booleans: BOOLEAN (Room stores as INTEGER 0/1 — Postgres stores natively).
-- user_id columns cascade-delete from auth.users.
-- key_results carries a denormalized user_id for LWW ownership checks in the backend.

-- ============================================================
-- habits
-- ============================================================
CREATE TABLE IF NOT EXISTS habits (
  id                  TEXT PRIMARY KEY,
  user_id             UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title               TEXT NOT NULL,
  description         TEXT,
  icon                TEXT,
  color               TEXT,
  frequency_type      TEXT NOT NULL,
  frequency_days      TEXT,
  target_count        INTEGER NOT NULL,
  target_unit         TEXT,
  reminder_enabled    BOOLEAN NOT NULL DEFAULT FALSE,
  reminder_time       TEXT,
  sort_order          INTEGER NOT NULL DEFAULT 0,
  is_archived         BOOLEAN NOT NULL DEFAULT FALSE,
  health_connect_type TEXT,
  sync_status         TEXT NOT NULL DEFAULT 'synced',
  created_at          BIGINT NOT NULL,
  updated_at          BIGINT NOT NULL,
  deleted_at          BIGINT
);
CREATE INDEX IF NOT EXISTS idx_habits_user_id       ON habits(user_id);
CREATE INDEX IF NOT EXISTS idx_habits_updated_at    ON habits(user_id, updated_at);
ALTER TABLE habits ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON habits
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- habit_completions
-- ============================================================
CREATE TABLE IF NOT EXISTS habit_completions (
  id           TEXT PRIMARY KEY,
  habit_id     TEXT NOT NULL REFERENCES habits(id) ON DELETE CASCADE,
  user_id      UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  completed_on TEXT NOT NULL,
  count        INTEGER NOT NULL DEFAULT 1,
  note         TEXT,
  sync_status  TEXT NOT NULL DEFAULT 'synced',
  created_at   BIGINT NOT NULL,
  UNIQUE (habit_id, completed_on)
);
CREATE INDEX IF NOT EXISTS idx_habit_completions_user_date ON habit_completions(user_id, completed_on);
ALTER TABLE habit_completions ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON habit_completions
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- habit_skips
-- ============================================================
CREATE TABLE IF NOT EXISTS habit_skips (
  id          TEXT PRIMARY KEY,
  habit_id    TEXT NOT NULL REFERENCES habits(id) ON DELETE CASCADE,
  user_id     UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  skipped_on  TEXT NOT NULL,
  reason      TEXT,
  sync_status TEXT NOT NULL DEFAULT 'synced',
  created_at  BIGINT NOT NULL,
  UNIQUE (habit_id, skipped_on)
);
CREATE INDEX IF NOT EXISTS idx_habit_skips_user_date ON habit_skips(user_id, skipped_on);
ALTER TABLE habit_skips ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON habit_skips
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- habit_pauses
-- ============================================================
CREATE TABLE IF NOT EXISTS habit_pauses (
  id           TEXT PRIMARY KEY,
  habit_id     TEXT NOT NULL REFERENCES habits(id) ON DELETE CASCADE,
  user_id      UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  paused_from  TEXT NOT NULL,
  paused_until TEXT,
  sync_status  TEXT NOT NULL DEFAULT 'synced',
  created_at   BIGINT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_habit_pauses_user ON habit_pauses(user_id, paused_from);
ALTER TABLE habit_pauses ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON habit_pauses
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- streaks  (computed cache; keyed by habit_id)
-- ============================================================
CREATE TABLE IF NOT EXISTS streaks (
  habit_id            TEXT PRIMARY KEY REFERENCES habits(id) ON DELETE CASCADE,
  current_streak      INTEGER NOT NULL DEFAULT 0,
  longest_streak      INTEGER NOT NULL DEFAULT 0,
  last_completed_date TEXT,
  ewa_score           DOUBLE PRECISION NOT NULL DEFAULT 0,
  updated_at          BIGINT NOT NULL
);
ALTER TABLE streaks ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON streaks
  FOR ALL USING (
    EXISTS (SELECT 1 FROM habits WHERE habits.id = streaks.habit_id AND habits.user_id = auth.uid())
  );

-- ============================================================
-- routines
-- ============================================================
CREATE TABLE IF NOT EXISTS routines (
  id           TEXT PRIMARY KEY,
  user_id      UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title        TEXT NOT NULL,
  description  TEXT,
  icon         TEXT,
  color        TEXT,
  reminder_time TEXT,
  sort_order   INTEGER NOT NULL DEFAULT 0,
  is_archived  BOOLEAN NOT NULL DEFAULT FALSE,
  sync_status  TEXT NOT NULL DEFAULT 'synced',
  created_at   BIGINT NOT NULL,
  updated_at   BIGINT NOT NULL,
  deleted_at   BIGINT
);
CREATE INDEX IF NOT EXISTS idx_routines_user_id ON routines(user_id);
ALTER TABLE routines ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON routines
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- routine_habits  (join table — no direct user_id)
-- ============================================================
CREATE TABLE IF NOT EXISTS routine_habits (
  routine_id TEXT NOT NULL REFERENCES routines(id) ON DELETE CASCADE,
  habit_id   TEXT NOT NULL REFERENCES habits(id)  ON DELETE CASCADE,
  sort_order INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (routine_id, habit_id)
);
CREATE INDEX IF NOT EXISTS idx_routine_habits_habit_id ON routine_habits(habit_id);
ALTER TABLE routine_habits ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON routine_habits
  FOR ALL USING (
    EXISTS (SELECT 1 FROM routines WHERE routines.id = routine_habits.routine_id AND routines.user_id = auth.uid())
  );

-- ============================================================
-- routine_sessions
-- ============================================================
CREATE TABLE IF NOT EXISTS routine_sessions (
  id               TEXT PRIMARY KEY,
  routine_id       TEXT NOT NULL REFERENCES routines(id) ON DELETE CASCADE,
  user_id          UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  started_at       BIGINT NOT NULL,
  completed_at     BIGINT,
  duration_seconds INTEGER,
  completed_count  INTEGER NOT NULL DEFAULT 0,
  total_count      INTEGER NOT NULL DEFAULT 0,
  sync_status      TEXT NOT NULL DEFAULT 'synced'
);
CREATE INDEX IF NOT EXISTS idx_routine_sessions_user ON routine_sessions(user_id, started_at);
ALTER TABLE routine_sessions ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON routine_sessions
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- objectives  (OKR goals)
-- ============================================================
CREATE TABLE IF NOT EXISTS objectives (
  id           TEXT PRIMARY KEY,
  user_id      UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title        TEXT NOT NULL,
  description  TEXT,
  start_date   TEXT NOT NULL,
  end_date     TEXT NOT NULL,
  review_notes TEXT,
  is_archived  BOOLEAN NOT NULL DEFAULT FALSE,
  sync_status  TEXT NOT NULL DEFAULT 'synced',
  created_at   BIGINT NOT NULL,
  updated_at   BIGINT NOT NULL,
  deleted_at   BIGINT
);
CREATE INDEX IF NOT EXISTS idx_objectives_user_id ON objectives(user_id);
ALTER TABLE objectives ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON objectives
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- key_results  (user_id denormalized for LWW sync ownership checks)
-- ============================================================
CREATE TABLE IF NOT EXISTS key_results (
  id            TEXT PRIMARY KEY,
  objective_id  TEXT NOT NULL REFERENCES objectives(id) ON DELETE CASCADE,
  user_id       UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title         TEXT NOT NULL,
  metric_type   TEXT NOT NULL,
  target_value  DOUBLE PRECISION NOT NULL DEFAULT 0,
  current_value DOUBLE PRECISION NOT NULL DEFAULT 0,
  sort_order    INTEGER NOT NULL DEFAULT 0,
  sync_status   TEXT NOT NULL DEFAULT 'synced',
  created_at    BIGINT NOT NULL,
  updated_at    BIGINT NOT NULL,
  deleted_at    BIGINT
);
CREATE INDEX IF NOT EXISTS idx_key_results_objective_id ON key_results(objective_id);
ALTER TABLE key_results ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON key_results
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- key_result_habits  (join table)
-- ============================================================
CREATE TABLE IF NOT EXISTS key_result_habits (
  key_result_id TEXT NOT NULL REFERENCES key_results(id) ON DELETE CASCADE,
  habit_id      TEXT NOT NULL REFERENCES habits(id)      ON DELETE CASCADE,
  PRIMARY KEY (key_result_id, habit_id)
);
CREATE INDEX IF NOT EXISTS idx_key_result_habits_habit_id ON key_result_habits(habit_id);
ALTER TABLE key_result_habits ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON key_result_habits
  FOR ALL USING (
    EXISTS (SELECT 1 FROM key_results WHERE key_results.id = key_result_habits.key_result_id AND key_results.user_id = auth.uid())
  );

-- ============================================================
-- challenges
-- ============================================================
CREATE TABLE IF NOT EXISTS challenges (
  id               TEXT PRIMARY KEY,
  user_id          UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title            TEXT NOT NULL,
  description      TEXT,
  habit_id         TEXT,
  start_date       TEXT NOT NULL,
  end_date         TEXT NOT NULL,
  max_participants INTEGER,
  is_public        BOOLEAN NOT NULL DEFAULT FALSE,
  invite_code      TEXT UNIQUE,
  sync_status      TEXT NOT NULL DEFAULT 'synced',
  created_at       BIGINT NOT NULL,
  updated_at       BIGINT NOT NULL,
  deleted_at       BIGINT
);
CREATE INDEX IF NOT EXISTS idx_challenges_user_id ON challenges(user_id);
ALTER TABLE challenges ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON challenges
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- challenge_participants
-- ============================================================
CREATE TABLE IF NOT EXISTS challenge_participants (
  challenge_id    TEXT NOT NULL REFERENCES challenges(id) ON DELETE CASCADE,
  user_id         UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  display_name    TEXT,
  joined_at       BIGINT NOT NULL,
  completion_rate DOUBLE PRECISION NOT NULL DEFAULT 0,
  PRIMARY KEY (challenge_id, user_id)
);
CREATE INDEX IF NOT EXISTS idx_challenge_participants_user ON challenge_participants(user_id);
ALTER TABLE challenge_participants ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON challenge_participants
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- challenge_completions
-- ============================================================
CREATE TABLE IF NOT EXISTS challenge_completions (
  id           TEXT PRIMARY KEY,
  challenge_id TEXT NOT NULL REFERENCES challenges(id) ON DELETE CASCADE,
  user_id      UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  completed_on TEXT NOT NULL,
  completed_at BIGINT NOT NULL,
  sync_status  TEXT NOT NULL DEFAULT 'synced',
  UNIQUE (challenge_id, user_id, completed_on)
);
CREATE INDEX IF NOT EXISTS idx_challenge_completions_challenge_date ON challenge_completions(challenge_id, completed_on);
ALTER TABLE challenge_completions ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON challenge_completions
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- habits_ai_reports
-- ============================================================
CREATE TABLE IF NOT EXISTS habits_ai_reports (
  id           TEXT PRIMARY KEY,
  user_id      UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  content      TEXT NOT NULL,
  period_start TEXT NOT NULL,
  period_end   TEXT NOT NULL,
  created_at   BIGINT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_habits_ai_reports_user ON habits_ai_reports(user_id, period_start, period_end);
ALTER TABLE habits_ai_reports ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON habits_ai_reports
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- habits_settings  (one row per user)
-- ============================================================
CREATE TABLE IF NOT EXISTS habits_settings (
  user_id                    UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  adaptive_reminders_enabled BOOLEAN NOT NULL DEFAULT TRUE,
  health_auto_complete_enabled BOOLEAN NOT NULL DEFAULT FALSE,
  encrypt_sensitive_notes    BOOLEAN NOT NULL DEFAULT FALSE,
  weekly_digest_enabled      BOOLEAN NOT NULL DEFAULT TRUE,
  miss_risk_alert_enabled    BOOLEAN NOT NULL DEFAULT TRUE,
  miss_risk_time             TEXT NOT NULL DEFAULT '20:00',
  updated_at                 BIGINT NOT NULL
);
ALTER TABLE habits_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON habits_settings
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- adaptive_reminder_suggestions
-- ============================================================
CREATE TABLE IF NOT EXISTS adaptive_reminder_suggestions (
  id               BIGSERIAL PRIMARY KEY,
  habit_id         TEXT NOT NULL,
  user_id          UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  suggested_hour   INTEGER NOT NULL,
  suggested_minute INTEGER NOT NULL,
  sample_count     INTEGER NOT NULL DEFAULT 0,
  status           TEXT NOT NULL DEFAULT 'pending',
  created_at       BIGINT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_ars_user_status   ON adaptive_reminder_suggestions(user_id, status);
CREATE INDEX IF NOT EXISTS idx_ars_habit_user    ON adaptive_reminder_suggestions(habit_id, user_id);
ALTER TABLE adaptive_reminder_suggestions ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON adaptive_reminder_suggestions
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- ============================================================
-- device_tokens  (push notifications)
-- ============================================================
CREATE TABLE IF NOT EXISTS device_tokens (
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  token      TEXT NOT NULL,
  platform   TEXT NOT NULL CHECK (platform IN ('apns', 'android', 'fcm')),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, token)
);
ALTER TABLE device_tokens ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_isolation" ON device_tokens
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
