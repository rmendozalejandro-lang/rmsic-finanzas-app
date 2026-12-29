-- Compatibility subset for the isolated Bridge pilot; NOT a production migration.
-- The checks intentionally abort if the reduced pilot schema is not present.
do $$
begin
  if to_regclass('public.empresa_capacidades') is not null
     or to_regclass('public.asistente_decisiones') is not null
     or to_regclass('public.asistente_evento_relaciones') is not null
     or not exists (select 1 from information_schema.columns where table_schema='public'
       and table_name='asistente_eventos' and column_name='autor_usuario_id')
     or not exists (select 1 from pg_policies where schemaname='public'
       and tablename='asistente_eventos' and policyname='piloto_insert_observacion')
  then raise exception 'Solo aplicar al esquema reducido del piloto Bridge'; end if;
end $$;

-- Existing observations remain original, unclassified and unvalidated.
alter table public.asistente_eventos
  add column nivel_certeza text,
  add column estado_validacion text,
  add column estado text not null default 'activo',
  add constraint piloto_evento_scope_key unique (id, caso_id, empresa_id);
alter table public.ot_ordenes_trabajo
  add column cliente_id uuid,
  add column descripcion_solicitud text;
alter table public.asistente_caso_ots add column created_at timestamptz;

create table public.empresa_capacidades (
  empresa_id uuid not null references public.empresas(id),
  capacidad text not null,
  habilitado boolean not null default false,
  configuracion jsonb not null default '{}'::jsonb,
  primary key (empresa_id, capacidad)
);
create table public.asistente_decisiones (
  id uuid primary key default gen_random_uuid(),
  empresa_id uuid not null,
  caso_id uuid not null,
  evento_id uuid not null,
  sesion_id uuid,
  actor_tipo text not null,
  actor_nombre_snapshot text,
  decision text not null,
  motivo text,
  decidido_at timestamptz not null default now(),
  created_by uuid references auth.users(id),
  foreign key (evento_id,caso_id,empresa_id) references public.asistente_eventos(id,caso_id,empresa_id),
  foreign key (sesion_id,caso_id,empresa_id) references public.asistente_sesiones(id,caso_id,empresa_id)
);
create table public.asistente_evento_relaciones (
  id uuid primary key default gen_random_uuid(),
  empresa_id uuid not null,
  caso_id uuid not null,
  evento_origen_id uuid not null,
  evento_destino_id uuid not null,
  tipo_relacion text not null,
  observacion text,
  created_at timestamptz not null default now(),
  activo boolean not null default true,
  foreign key (evento_origen_id,caso_id,empresa_id) references public.asistente_eventos(id,caso_id,empresa_id),
  foreign key (evento_destino_id,caso_id,empresa_id) references public.asistente_eventos(id,caso_id,empresa_id),
  check (evento_origen_id <> evento_destino_id)
);
create index piloto_decisiones_scope_idx on public.asistente_decisiones(empresa_id,caso_id,decidido_at);
create index piloto_relaciones_scope_idx on public.asistente_evento_relaciones(empresa_id,caso_id,created_at);

-- No application role can issue decisions, enable AI or write relationships.
alter table public.empresa_capacidades enable row level security;
alter table public.asistente_decisiones enable row level security;
alter table public.asistente_evento_relaciones enable row level security;
revoke all on public.empresa_capacidades,public.asistente_decisiones,public.asistente_evento_relaciones from public, anon, authenticated;
grant select on public.empresa_capacidades,public.asistente_decisiones,public.asistente_evento_relaciones to authenticated;
create policy piloto_capacidad_lectura on public.empresa_capacidades for select to authenticated
using (exists (select 1 from public.empresas e where e.id=empresa_capacidades.empresa_id and e.activa));
create policy piloto_decision_lectura on public.asistente_decisiones for select to authenticated
using (exists (select 1 from public.asistente_caso_ots l where l.empresa_id=asistente_decisiones.empresa_id and l.caso_id=asistente_decisiones.caso_id));
create policy piloto_relacion_lectura on public.asistente_evento_relaciones for select to authenticated
using (exists (select 1 from public.asistente_caso_ots l where l.empresa_id=asistente_evento_relaciones.empresa_id and l.caso_id=asistente_evento_relaciones.caso_id));

insert into public.empresa_capacidades(empresa_id,capacidad,habilitado)
select id,'asistente_ia',false from public.empresas;

-- Ensure newly introduced fields cannot be forged by the existing observation grant.
do $$
begin
  if has_column_privilege('authenticated','public.asistente_eventos','nivel_certeza','INSERT')
    or has_column_privilege('authenticated','public.asistente_eventos','estado_validacion','INSERT')
    or has_column_privilege('authenticated','public.asistente_eventos','estado','INSERT')
    or has_table_privilege('authenticated','public.empresa_capacidades','UPDATE')
    or has_table_privilege('authenticated','public.asistente_decisiones','INSERT')
    or has_table_privilege('authenticated','public.asistente_evento_relaciones','INSERT')
  then raise exception 'Privilegios de escritura inesperados'; end if;
end $$;
