-- ONLY tralixia-bridge-pilot (epxtdmmggsqwpcmlykoq). Preserve all attempts.
-- Temporary 20 slots on 2026-12-29 UTC; all other dates remain limited to 5.
alter table public.bridge_ai_quota
  drop constraint bridge_ai_quota_slot_check,
  add constraint bridge_ai_quota_slot_check check (
    slot between 1 and 5 or (dia = date '2026-12-29' and slot between 6 and 20)
  );
create policy bridge_quota_extension_20261229 on public.bridge_ai_quota
  as restrictive for insert to authenticated
  with check (slot <= 5 or (
    dia = date '2026-12-29' and exists (
      select 1 from public.empresa_capacidades ec
      join public.usuario_empresas ue on ue.empresa_id = ec.empresa_id
      where ec.capacidad = 'bridge_asistente_ia' and ec.habilitado
        and ec.empresa_id = '10000000-0000-4000-8000-000000000001'::uuid
        and ec.configuracion->>'ot_id' = '71000000-0000-4000-8000-000000000001'
        and ec.configuracion->>'caso_id' = '71000000-0000-4000-8000-000000000002'
        and ec.configuracion->>'usuario_id' = (select auth.uid())::text
        and ue.usuario_id = (select auth.uid()) and ue.activo
    )
  ));
