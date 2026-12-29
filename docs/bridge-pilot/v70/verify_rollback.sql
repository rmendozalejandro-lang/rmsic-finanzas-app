begin;
do $$
declare
  u uuid; e uuid; c uuid; s uuid;
  ev1 uuid:=gen_random_uuid(); ev2 uuid:=gen_random_uuid();
  de uuid:=gen_random_uuid(); rel uuid:=gen_random_uuid();
  e2 uuid:=gen_random_uuid(); o2 uuid:=gen_random_uuid(); c2 uuid:=gen_random_uuid(); s2 uuid:=gen_random_uuid();
  evil1 uuid:=gen_random_uuid(); evil2 uuid:=gen_random_uuid();
  de2 uuid:=gen_random_uuid(); rel2 uuid:=gen_random_uuid();
  newobs uuid:=gen_random_uuid();
begin
  select m.usuario_id,l.empresa_id,l.caso_id,ss.id into strict u,e,c,s
  from public.asistente_caso_ots l
  join public.asistente_sesiones ss on (ss.caso_id,ss.empresa_id)=(l.caso_id,l.empresa_id)
  join public.ot_ordenes_trabajo o on o.id=l.ot_id and o.empresa_id=l.empresa_id
  join public.usuario_empresas m on m.empresa_id=l.empresa_id
  where m.activo and ss.estado='en_curso'
    and (m.rol in ('admin','gerencia') or (m.rol='tecnico_ot' and m.usuario_id in (o.tecnico_responsable_id,o.created_by)))
  limit 1;
  insert into public.asistente_eventos(id,empresa_id,caso_id,sesion_id,tipo_evento,texto_original,autor_tipo,nivel_certeza,estado_validacion)
  values (ev1,e,c,s,'hipotesis','FICTICIO ROLLBACK: hipótesis de prueba','persona','hipotesis','no_requiere'),
         (ev2,e,c,s,'medicion','FICTICIO ROLLBACK: medición 10 V','persona','medido','no_requiere');
  insert into public.asistente_decisiones(id,empresa_id,caso_id,evento_id,actor_tipo,decision,motivo)
  values(de,e,c,ev1,'tecnico','descartada','FICTICIO ROLLBACK');
  insert into public.asistente_evento_relaciones(id,empresa_id,caso_id,evento_origen_id,evento_destino_id,tipo_relacion)
  values(rel,e,c,ev2,ev1,'contradice');
  insert into public.empresas(id,nombre) values(e2,'FICTICIO ROLLBACK SIN MEMBRESIA');
  insert into public.empresa_modulos(empresa_id,modulo,habilitado) values(e2,'operacional',true);
  insert into public.ot_ordenes_trabajo(id,empresa_id,folio,titulo) values(o2,e2,1,'FICTICIO ROLLBACK');
  insert into public.asistente_casos(id,empresa_id,titulo) values(c2,e2,'FICTICIO ROLLBACK');
  insert into public.asistente_caso_ots(caso_id,empresa_id,ot_id) values(c2,e2,o2);
  insert into public.asistente_sesiones(id,caso_id,empresa_id,estado) values(s2,c2,e2,'en_curso');
  insert into public.asistente_eventos(id,empresa_id,caso_id,sesion_id,tipo_evento,texto_original,autor_tipo)
  values(evil1,e2,c2,s2,'hipotesis','FICTICIO ROLLBACK','persona'),(evil2,e2,c2,s2,'medicion','FICTICIO ROLLBACK','persona');
  insert into public.asistente_decisiones(id,empresa_id,caso_id,evento_id,actor_tipo,decision)
  values(de2,e2,c2,evil1,'tecnico','descartada');
  insert into public.asistente_evento_relaciones(id,empresa_id,caso_id,evento_origen_id,evento_destino_id,tipo_relacion)
  values(rel2,e2,c2,evil2,evil1,'contradice');
  insert into public.empresa_capacidades(empresa_id,capacidad,habilitado) values(e2,'asistente_ia',false);

  perform set_config('request.jwt.claim.sub',u::text,true);
  perform set_config('request.jwt.claims',json_build_object('sub',u,'role','authenticated')::text,true);
  execute 'set local role authenticated';
  if (select count(*) from public.asistente_decisiones where id=de)<>1
    or (select count(*) from public.asistente_evento_relaciones where id=rel)<>1
    or (select count(*) from public.asistente_eventos where id in(ev1,ev2))<>2
    then raise exception 'Authorized read failed'; end if;
  if exists(select 1 from public.asistente_decisiones where id=de2)
    or exists(select 1 from public.asistente_evento_relaciones where id=rel2)
    or exists(select 1 from public.asistente_eventos where id in(evil1,evil2))
    or exists(select 1 from public.empresa_capacidades where empresa_id=e2)
    then raise exception 'Cross-company leak'; end if;
  if exists(select 1 from public.empresa_capacidades where habilitado)
    then raise exception 'AI not disabled'; end if;
  insert into public.asistente_eventos(id,empresa_id,caso_id,sesion_id,tipo_evento,texto_original,texto_depurado)
    values(newobs,e,c,s,'observacion','FICTICIO ROLLBACK observación','FICTICIO ROLLBACK observación');
  if not exists(select 1 from public.asistente_eventos where id=newobs and autor_tipo='humano' and nivel_certeza is null and estado_validacion is null and estado='activo')
    then raise exception 'Observation regression'; end if;
  if has_column_privilege(current_user,'public.asistente_eventos','nivel_certeza','INSERT')
    or has_table_privilege(current_user,'public.asistente_decisiones','INSERT')
    or has_table_privilege(current_user,'public.asistente_evento_relaciones','INSERT')
    or has_table_privilege(current_user,'public.empresa_capacidades','UPDATE')
    then raise exception 'Unexpected write grant'; end if;
  execute 'reset role';
end $$;
rollback;
select 'OK: authorized evidence, cross-company denied, observation preserved, AI disabled, all fixtures rolled back' as result;

begin;
do $$
declare
 u uuid; e uuid; o1 uuid:=gen_random_uuid(); o2 uuid:=gen_random_uuid(); c1 uuid:=gen_random_uuid(); c2 uuid:=gen_random_uuid();
 s1 uuid:=gen_random_uuid(); s2 uuid:=gen_random_uuid(); v1 uuid:=gen_random_uuid(); v2 uuid:=gen_random_uuid();
 d1 uuid:=gen_random_uuid(); d2 uuid:=gen_random_uuid(); fol integer;
begin
 select m.usuario_id,m.empresa_id into strict u,e
 from public.usuario_empresas m join public.empresa_modulos em on em.empresa_id=m.empresa_id and em.modulo='operacional' and em.habilitado
 where m.activo limit 1;
 select coalesce(max(folio),0)+1000 into fol from public.ot_ordenes_trabajo where empresa_id=e;
 update public.usuario_empresas set rol='tecnico_ot' where usuario_id=u and empresa_id=e;
 insert into public.ot_ordenes_trabajo(id,empresa_id,folio,titulo,tecnico_responsable_id)
 values(o1,e,fol,'FICTICIO ROLLBACK ASIGNADA',u),(o2,e,fol+1,'FICTICIO ROLLBACK NO ASIGNADA',null);
 insert into public.asistente_casos(id,empresa_id,titulo) values(c1,e,'FICTICIO ROLLBACK'),(c2,e,'FICTICIO ROLLBACK');
 insert into public.asistente_caso_ots(caso_id,empresa_id,ot_id) values(c1,e,o1),(c2,e,o2);
 insert into public.asistente_sesiones(id,caso_id,empresa_id,estado) values(s1,c1,e,'en_curso'),(s2,c2,e,'en_curso');
 insert into public.asistente_eventos(id,empresa_id,caso_id,sesion_id,tipo_evento,texto_original)
 values(v1,e,c1,s1,'hipotesis','FICTICIO ROLLBACK'),(v2,e,c2,s2,'hipotesis','FICTICIO ROLLBACK');
 insert into public.asistente_decisiones(id,empresa_id,caso_id,evento_id,actor_tipo,decision)
 values(d1,e,c1,v1,'tecnico','descartada'),(d2,e,c2,v2,'tecnico','descartada');
 perform set_config('request.jwt.claim.sub',u::text,true);
 perform set_config('request.jwt.claims',json_build_object('sub',u,'role','authenticated')::text,true);
 execute 'set local role authenticated';
 if not exists(select 1 from public.asistente_decisiones where id=d1) or exists(select 1 from public.asistente_decisiones where id=d2) or exists(select 1 from public.asistente_eventos where id=v2)
 then raise exception 'Technician scope failure'; end if;
 execute 'reset role';
end $$;
rollback;
select 'OK: technician sees assigned OT only; role and fixtures rolled back' as result;