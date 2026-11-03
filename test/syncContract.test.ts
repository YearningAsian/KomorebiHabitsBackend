// Run: npm test (bundles with wrangler's esbuild, then node:test).
import assert from "node:assert/strict";
import { test } from "node:test";
import { asEpochMs } from "../src/shared";
import { buildRow, ENTITIES } from "../src/syncContract";

const id = "0b0f6c4e-6a43-4c8e-9a51-6f3c2d1e0a01";
const user = "11111111-2222-3333-4444-555555555555";
const now = 1_793_448_000_000;
const build = (type: string, payload: Record<string, unknown>) =>
  buildRow(ENTITIES[type]!, payload, id, user, asEpochMs, now);

test("Android key result: goal_id becomes objective_id, habit_ids go to the join table", () => {
  const result = build("key_result", {
    id, goal_id: "g1", title: "Linked habits", metric_type: "linked_habits", target_value: 0, current_value: 0,
    sort_order: 0, habit_ids: ["h1", "h2", "h1"], created_at: 1_793_400_000_000, updated_at: 1_793_400_000_000,
  });
  assert.ok(!("error" in result));
  assert.equal(result.row["objective_id"], "g1");
  assert.equal(result.row["goal_id"], undefined);
  assert.equal(result.row["habit_ids"], undefined);
  assert.deepEqual(result.habitIds, ["h1", "h2"]);
  assert.equal(result.row["deleted_at"], null);
});

test("iOS completion: seconds become ms, unknown keys and payload user_id are dropped", () => {
  const result = build("completion", {
    id, habit_id: "h1", user_id: "someone-else", completed_on: "2026-10-31", count: 1, created_at: 1_793_448_000.5,
    sync_status: "pending",
  });
  assert.ok(!("error" in result));
  assert.deepEqual(result.row, {
    habit_id: "h1", completed_on: "2026-10-31", count: 1, created_at: 1_793_448_000_500, id, user_id: user,
  });
});

test("event rows without created_at get the server time; sessions have no created_at column", () => {
  const skip = build("habit_skip", { habit_id: "h1", skipped_on: "2026-10-31" });
  assert.ok(!("error" in skip));
  assert.equal(skip.row["created_at"], now);
  const session = build("routine_session", { routine_id: "r1", started_at: 1_793_448_000, completed_count: 2 });
  assert.ok(!("error" in session));
  assert.equal(session.row["started_at"], 1_793_448_000_000);
  assert.equal(session.row["created_at"], undefined);
  assert.equal(session.row["updated_at"], undefined);
});

test("last-write-wins tables need both timestamps", () => {
  assert.deepEqual(build("goal", { title: "Run a 10k", start_date: "2026-10-31", end_date: "9999-12-31" }), {
    error: "Missing timestamps",
  });
  const goal = build("goal", {
    title: "Run a 10k", start_date: "2026-10-31", end_date: "9999-12-31", deadline: "2026-12-01", target_value: 10,
    created_at: 1_793_400_000, updated_at: 1_793_448_000,
  });
  assert.ok(!("error" in goal));
  assert.equal(goal.row["deadline"], undefined, "iOS's old goal columns do not exist in objectives");
  assert.equal(goal.row["updated_at"], 1_793_448_000_000);
});

test("routine time of day is kept, and a payload without it leaves it out", () => {
  const ios = build("routine", { title: "Morning", time_of_day: "morning", created_at: 1, updated_at: 1 });
  assert.ok(!("error" in ios));
  assert.equal(ios.row["time_of_day"], "morning");
  const android = build("routine", { title: "Morning", created_at: 1, updated_at: 1 });
  assert.ok(!("error" in android));
  assert.equal(Object.hasOwn(android.row, "time_of_day"), false);
});

test("bad values are refused", () => {
  assert.deepEqual(build("routine", { title: "Morning", habit_ids: "h1", created_at: 1, updated_at: 1 }), {
    error: "Bad habit_ids",
  });
  assert.deepEqual(build("completion", { habit_id: "h1", completed_on: "2026-10-31", created_at: "yesterday" }), {
    error: "Bad created_at",
  });
  assert.equal(Object.hasOwn(ENTITIES, "__proto__"), false);
});
