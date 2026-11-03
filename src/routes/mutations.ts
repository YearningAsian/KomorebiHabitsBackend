import { Hono } from "hono";
import type { AppEnv } from "../env";
import { adminClient } from "../supabaseAdmin";
import { asEpochMs, isUuid } from "../shared";
import { buildRow, ENTITIES } from "../syncContract";

/**
 * POST /v1/mutations — the offline-first sync drain target.
 * Body (snake_case): { entity_type, entity_id, operation, payload }
 * where payload is a JSON string snapshot of the entity.
 *
 * operation is "create", "update" or "upsert" (all write the snapshot) or "delete".
 *
 * Conflict policy: last-write-wins on updated_at for tables that have it; a
 * stale write returns 409, which the client records as a conflict (and
 * auto-resolves to keep-remote). See ../syncContract.ts for the entity_type →
 * table map, which columns are accepted, and which tables are event logs.
 */
export const mutations = new Hono<AppEnv>();

type MutationBody = {
  entity_type?: unknown;
  entity_id?: unknown;
  operation?: unknown;
  payload?: unknown;
};

// Largest legitimate snapshot is a habit with all optional fields; reject
// oversized payloads before spending CPU on JSON.parse.
const MAX_PAYLOAD = 64_000;

const WRITE_OPERATIONS = new Set(["create", "update", "upsert"]);

mutations.post("/", async (c) => {
  const body = await c.req.json<MutationBody>().catch(() => null);
  if (!body) return c.json({ message: "Invalid JSON" }, 400);

  const entityType = body.entity_type;
  const entityId = body.entity_id;
  const operation = body.operation;

  const spec =
    typeof entityType === "string" && Object.hasOwn(ENTITIES, entityType)
      ? ENTITIES[entityType]
      : undefined;
  if (
    !spec ||
    !isUuid(entityId) ||
    typeof operation !== "string" ||
    (operation !== "delete" && !WRITE_OPERATIONS.has(operation))
  ) {
    return c.json({ message: "Invalid mutation" }, 400);
  }
  const table = spec.table;

  if (typeof body.payload === "string" && body.payload.length > MAX_PAYLOAD) {
    return c.json({ message: "Payload too large" }, 400);
  }

  let payload: Record<string, unknown>;
  try {
    const parsed: unknown = JSON.parse(
      typeof body.payload === "string" ? body.payload : "{}",
    );
    if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) {
      return c.json({ message: "Invalid payload" }, 400);
    }
    payload = parsed as Record<string, unknown>;
  } catch {
    return c.json({ message: "Invalid payload" }, 400);
  }

  const userId = c.get("userId");
  const db = adminClient(c.env);

  if (operation === "delete") {
    // Event rows have no deleted_at: an undone check-off is removed, so the
    // same day can be checked off again without hitting its unique key.
    const deletedAt = asEpochMs(payload["deleted_at"]) ?? Date.now();
    const { error } =
      spec.mode === "lww"
        ? await db
            .from(table)
            .update({ deleted_at: deletedAt, updated_at: deletedAt })
            .eq("id", entityId)
            .eq("user_id", userId)
        : await db.from(table).delete().eq("id", entityId).eq("user_id", userId);
    if (error) return c.json({ message: "Delete failed" }, 500);
    return c.json({ id: entityId, status: "applied" });
  }

  // create / update / upsert
  if (payload["id"] !== undefined && payload["id"] !== entityId) {
    return c.json({ message: "Payload id mismatch" }, 400);
  }
  const built = buildRow(spec, payload, entityId, userId, asEpochMs, Date.now());
  if ("error" in built) return c.json({ message: built.error }, 400);
  const { row, habitIds } = built;
  const updatedAt = row["updated_at"] as number | undefined;

  // The ownership + staleness guards are re-applied atomically on the write
  // below, so a concurrent request can't sneak a cross-user overwrite or a
  // lost update in between the check and the write.
  const { data: existing, error: readError } = await db
    .from(table)
    .select("user_id")
    .eq("id", entityId)
    .maybeSingle<{ user_id: string }>();
  if (readError) return c.json({ message: "Lookup failed" }, 500);
  if (existing && existing.user_id !== userId) {
    // Someone else owns this id — never overwrite across accounts.
    return c.json({ message: "Conflict" }, 409);
  }

  if (existing) {
    let update = db.from(table).update(row).eq("id", entityId).eq("user_id", userId);
    if (updatedAt !== undefined) update = update.lte("updated_at", updatedAt);
    const { data: updated, error: updateError } = await update.select("id");
    if (updateError) return c.json({ message: "Write failed" }, 500);
    if (!updated || updated.length === 0) {
      // Remote is newer (or a newer write landed since the check above).
      return c.json({ message: "Remote is newer" }, 409);
    }
  } else {
    const { error: insertError } = await db.from(table).insert(row);
    if (insertError) {
      // 23505 (unique violation): the id appeared since the check — a
      // concurrent create, possibly under another account — or an event row
      // for the same day already exists. Conflict, not 500.
      if (insertError.code === "23505") {
        return c.json({ message: "Conflict" }, 409);
      }
      return c.json({ message: "Write failed" }, 500);
    }
  }

  if (spec.links && habitIds) {
    // Link only habits this account owns; the join tables have no user_id.
    const { data: owned, error: ownedError } = habitIds.length
      ? await db.from("habits").select("id").eq("user_id", userId).in("id", habitIds)
      : { data: [] as { id: string }[], error: null };
    if (ownedError) return c.json({ message: "Lookup failed" }, 500);
    const ownedIds = new Set((owned ?? []).map((h) => h.id));
    const { table: linkTable, parentColumn, ordered } = spec.links;
    const { error: clearError } = await db.from(linkTable).delete().eq(parentColumn, entityId);
    if (clearError) return c.json({ message: "Write failed" }, 500);
    const links = habitIds
      .filter((id) => ownedIds.has(id))
      .map((id, index) => ({ [parentColumn]: entityId, habit_id: id, ...(ordered ? { sort_order: index } : {}) }));
    if (links.length) {
      const { error: linkError } = await db.from(linkTable).insert(links);
      if (linkError) return c.json({ message: "Write failed" }, 500);
    }
  }

  return c.json({ id: entityId, status: "applied" });
});
