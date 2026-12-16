-- PROPUESTA: fuera de migrations a propósito. Revisar y aplicar únicamente
-- en una instancia de desarrollo autorizada. No ejecutar en producción.
begin;

create table public.intelligence_macro_observaciones (
  id uuid primary key default gen_random_uuid(),
  empresa_id uuid not null references public.empresas(id) on delete restrict,
  indicador text not null check (indicador in ('tpm','ipc_mensual','ipc_anual','uf','usd','imacec','desempleo','credito_comercial','diesel_rm','expectativa_ipc')),
  periodo date not null check (extract(day from periodo) = 1 and periodo >= date '1990-01-01' and periodo <= date '2099-12-01'),
  valor numeric(18,6) not null,
  fecha_publicacion date not null check (fecha_publicacion >= periodo),
  referencia text not null check (char_length(btrim(referencia)) between 5 and 1000),
  created_by uuid not null default auth.uid(),
  created_at timestamptz not null default now(),
  constraint intelligence_macro_rango check (
    (indicador in ('tpm','desempleo') and valor between 0 and 100)
    or (indicador in ('ipc_mensual','ipc_anual','imacec','expectativa_ipc') and valor between -100 and 1000)
    or (indicador = 'credito_comercial' and valor between 0 and 1000)
    or (indicador in ('uf','usd','diesel_rm') and valor between 0.01 and 100000000)
  )
);

create index intelligence_macro_empresa_periodo_idx
  on public.intelligence_macro_observaciones (empresa_id, periodo desc, indicador, created_at desc, id desc);
alter table public.intelligence_macro_observaciones enable row level security;

-- No service role en el cliente. Políticas invocadoras; los datos de membresía
-- y módulo se consultan bajo las políticas existentes de Tralixia.
revoke all on public.intelligence_macro_observaciones from public, anon, authenticated;
grant select on public.intelligence_macro_observaciones to authenticated;
grant insert (empresa_id, indicador, periodo, valor, fecha_publicacion, referencia)
  on public.intelligence_macro_observaciones to authenticated;

create policy intelligence_macro_select on public.intelligence_macro_observaciones
for select to authenticated using (
  exists (
    select 1 from public.usuario_empresas ue
    join public.empresa_modulos em on em.empresa_id = ue.empresa_id
    join public.empresas e on e.id = ue.empresa_id and e.activa = true
    where ue.empresa_id = intelligence_macro_observaciones.empresa_id
      and ue.usuario_id = (select auth.uid()) and ue.activo = true
      and ue.rol in ('admin','administracion_financiera','finanzas','gerencia')
      and em.modulo = 'financiero' and em.habilitado = true
  )
);

create policy intelligence_macro_insert on public.intelligence_macro_observaciones
for insert to authenticated with check (
  created_by = (select auth.uid())
  and periodo < date_trunc('month', now() at time zone 'America/Santiago')::date
  and fecha_publicacion <= (now() at time zone 'America/Santiago')::date
  and exists (
    select 1 from public.usuario_empresas ue
    join public.empresa_modulos em on em.empresa_id = ue.empresa_id
    join public.empresas e on e.id = ue.empresa_id and e.activa = true
    where ue.empresa_id = intelligence_macro_observaciones.empresa_id
      and ue.usuario_id = (select auth.uid()) and ue.activo = true
      and ue.rol in ('admin','administracion_financiera','finanzas')
      and em.modulo = 'financiero' and em.habilitado = true
  )
);

-- Historial de solo adición: no UPDATE/DELETE por usuarios.
commit;
