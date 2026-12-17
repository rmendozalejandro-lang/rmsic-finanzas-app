-- ONLY isolated project epxtdmmggsqwpcmlykoq. Nothing in production.
begin;
do $$
declare c uuid := '10000000-0000-4000-8000-000000000001'; u uuid; 
begin
select usuario_id into strict u from public.usuario_empresas where empresa_id=c and activo and rol='admin';
insert into public.ot_ordenes_trabajo(id,empresa_id,folio,titulo,estado,tecnico_responsable_id,created_by,descripcion_solicitud)
values ('71000000-0000-4000-8000-000000000001',c,71,'PILOTO IA FICTICIO - Banco de pruebas','abierta',u,u,'Ejercicio sintético sin equipos ni clientes reales.');
insert into public.asistente_casos(id,empresa_id,titulo,descripcion_inicial,estado)
values ('71000000-0000-4000-8000-000000000002',c,'PILOTO IA FICTICIO - Banco de pruebas','Ejercicio sintético sin información real.','activo');
insert into public.asistente_caso_ots(caso_id,empresa_id,ot_id) values ('71000000-0000-4000-8000-000000000002',c,'71000000-0000-4000-8000-000000000001');
insert into public.asistente_sesiones(id,caso_id,empresa_id,estado) values ('71000000-0000-4000-8000-000000000003','71000000-0000-4000-8000-000000000002',c,'en_curso');
insert into public.asistente_eventos(id,caso_id,empresa_id,sesion_id,tipo_evento,texto_original,autor_tipo,autor_usuario_id,estado)
values ('71000000-0000-4000-8000-000000000004','71000000-0000-4000-8000-000000000002',c,'71000000-0000-4000-8000-000000000003','observacion','Ejercicio ficticio: el operador informa que el motor de demostración se detiene de forma intermitente.','humano',u,'activo'),
('71000000-0000-4000-8000-000000000005','71000000-0000-4000-8000-000000000002',c,'71000000-0000-4000-8000-000000000003','observacion','Ejercicio ficticio: el técnico registró 24 Vdc en la alimentación de control. No se ha confirmado una causa.','humano',u,'activo');
insert into public.empresa_capacidades(empresa_id,capacidad,habilitado,configuracion)
values(c,'bridge_asistente_ia',true,jsonb_build_object('usuario_id',u,'ot_id','71000000-0000-4000-8000-000000000001','caso_id','71000000-0000-4000-8000-000000000002'));
end $$;
create table public.bridge_ai_quota (
  usuario_id uuid not null references auth.users(id),
  dia date not null default (now() at time zone 'UTC')::date,
  slot smallint not null check (slot between 1 and 5),
  primary key(usuario_id,dia,slot)
);
alter table public.bridge_ai_quota enable row level security;
revoke all on public.bridge_ai_quota from public, anon, authenticated;
grant insert(usuario_id,slot) on public.bridge_ai_quota to authenticated;
create policy bridge_quota_reserve on public.bridge_ai_quota for insert to authenticated
with check (usuario_id = (select auth.uid()) and dia = (now() at time zone 'UTC')::date
  and exists (select 1 from public.empresa_capacidades ec
    join public.usuario_empresas ue on ue.empresa_id=ec.empresa_id
    where ec.capacidad='bridge_asistente_ia' and ec.habilitado
      and ec.configuracion->>'usuario_id'=auth.uid()::text
      and ue.usuario_id=auth.uid() and ue.activo));
commit;