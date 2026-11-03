/**
 * How each client entity type maps onto a Supabase table. Both apps' payloads were checked against
 * supabase/migrations/20260612000000_initial.sql (rehaul audit, 2026-10-31); test/syncContract.test.ts holds samples.
 *
 * - "lww" tables carry created_at / updated_at / deleted_at: stale writes get 409 and delete is soft.
 * - "event" tables (completions, skips, pauses, sessions) have no updated_at: a write overwrites, delete removes.
 */
export type EntitySpec = {
  table: string;
  mode: "lww" | "event";
  /** Writable columns besides id and user_id; any other payload key is dropped. */
  columns: readonly string[];
  /** Client key → column, for names the apps got wrong. */
  rename?: Readonly<Record<string, string>>;
  /** `habit_ids` in the payload replaces this join table's rows for the entity. */
  links?: { table: string; parentColumn: string; ordered: boolean };
};

export const ENTITIES: Readonly<Record<string, EntitySpec>> = {
  habit: {
    table: "habits",
    mode: "lww",
    columns: [
      "title", "description", "icon", "color", "frequency_type", "frequency_days", "target_count", "target_unit",
      "reminder_enabled", "reminder_time", "sort_order", "is_archived", "health_connect_type",
    ],
  },
  completion: { table: "habit_completions", mode: "event", columns: ["habit_id", "completed_on", "count", "note", "created_at"] },
  habit_skip: { table: "habit_skips", mode: "event", columns: ["habit_id", "skipped_on", "reason", "created_at"] },
  habit_pause: { table: "habit_pauses", mode: "event", columns: ["habit_id", "paused_from", "paused_until", "created_at"] },
  routine: {
    table: "routines",
    mode: "lww",
    columns: ["title", "description", "icon", "color", "reminder_time", "time_of_day", "sort_order", "is_archived"],
    links: { table: "routine_habits", parentColumn: "routine_id", ordered: true },
  },
  routine_session: {
    table: "routine_sessions",
    mode: "event",
    columns: ["routine_id", "started_at", "completed_at", "duration_seconds", "completed_count", "total_count"],
  },
  goal: {
    table: "objectives",
    mode: "lww",
    columns: ["title", "description", "start_date", "end_date", "review_notes", "is_archived"],
  },
  key_result: {
    table: "key_results",
    mode: "lww",
    columns: ["objective_id", "title", "metric_type", "target_value", "current_value", "sort_order"],
    rename: { goal_id: "objective_id" },
    links: { table: "key_result_habits", parentColumn: "key_result_id", ordered: false },
  },
  challenge: {
    table: "challenges",
    mode: "lww",
    columns: ["title", "description", "habit_id", "start_date", "end_date", "max_participants", "is_public", "invite_code"],
  },
  challenge_completion: {
    table: "challenge_completions",
    mode: "event",
    columns: ["challenge_id", "completed_on", "completed_at"],
  },
};

const MAX_LINKS = 100;

/**
 * The row to write: whitelisted columns, renamed keys, every `*_at` column as epoch ms (iOS sends seconds),
 * and id / user_id from the request, never from the payload. Returns an error message for a bad payload.
 */
export function buildRow(
  spec: EntitySpec,
  payload: Record<string, unknown>,
  entityId: string,
  userId: string,
  epochMs: (value: unknown) => number | null,
  now: number,
): { row: Record<string, unknown>; habitIds: string[] | null } | { error: string } {
  const row: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(payload)) {
    const column = spec.rename?.[key] ?? key;
    if (!spec.columns.includes(column)) continue;
    if (column.endsWith("_at") && value !== null && value !== undefined) {
      const ms = epochMs(value);
      if (ms === null) return { error: `Bad ${column}` };
      row[column] = ms;
    } else {
      row[column] = value;
    }
  }
  if (spec.mode === "lww") {
    const createdAt = epochMs(payload["created_at"]);
    const updatedAt = epochMs(payload["updated_at"]);
    if (createdAt === null || updatedAt === null) return { error: "Missing timestamps" };
    row["created_at"] = createdAt;
    row["updated_at"] = updatedAt;
    row["deleted_at"] = epochMs(payload["deleted_at"]);
  } else if (spec.columns.includes("created_at") && row["created_at"] === undefined) {
    row["created_at"] = now;
  }
  row["id"] = entityId;
  row["user_id"] = userId;

  let habitIds: string[] | null = null;
  if (spec.links && payload["habit_ids"] !== undefined) {
    const ids = payload["habit_ids"];
    if (!Array.isArray(ids) || ids.length > MAX_LINKS || !ids.every((id) => typeof id === "string")) {
      return { error: "Bad habit_ids" };
    }
    habitIds = [...new Set(ids as string[])];
  }
  return { row, habitIds };
}
