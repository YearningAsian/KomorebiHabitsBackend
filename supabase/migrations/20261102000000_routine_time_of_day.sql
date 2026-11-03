-- iOS routines carry a time of day ("morning" | "afternoon" | "evening" | "night"); the
-- server dropped it. No check constraint: a value the server refused would drop the whole
-- mutation. Android sends no time_of_day, and absent keys are not written, so it keeps iOS's.
-- Apply BEFORE deploying the worker that lists time_of_day in syncContract.ts, or iOS
-- routine upserts fail on the unknown column.
alter table public.routines
  add column if not exists time_of_day text check (char_length(time_of_day) <= 32);
