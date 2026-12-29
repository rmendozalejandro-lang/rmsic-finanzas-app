-- ONLY tralixia-bridge-pilot (epxtdmmggsqwpcmlykoq).
-- Preserve existing attempts and the existing exact-scope restrictive policy.
alter table public.bridge_ai_quota
  drop constraint bridge_ai_quota_slot_check,
  add constraint bridge_ai_quota_slot_check check (
    slot between 1 and 5 or (dia = date '2026-12-29' and slot between 6 and 25)
  );
