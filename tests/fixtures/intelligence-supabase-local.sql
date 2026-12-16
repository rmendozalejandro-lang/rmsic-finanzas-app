-- Only for a NEW disposable local Supabase stack created by the test runner.
-- Uses Supabase's real auth.users and auth.uid(); the membership policies are fixtures.
begin;
create table public.empresas (
  id uuid primary key, nombre text not null, activa boolean not null
);
create table public.usuario_empresas (
  usuario_id uuid not null references auth.users(id),
  empresa_id uuid not null references public.empresas(id),
  rol text not null, activo boolean not null,
  primary key (usuario_id, empresa_id)
);
create table public.empresa_modulos (
  empresa_id uuid not null references public.empresas(id),
  modulo text not null, habilitado boolean not null,
  primary key (empresa_id, modulo)
);
alter table public.empresas enable row level security;
alter table public.usuario_empresas enable row level security;
alter table public.empresa_modulos enable row level security;
revoke all on public.empresas, public.usuario_empresas, public.empresa_modulos
  from public, anon, authenticated;
grant select on public.empresas, public.usuario_empresas, public.empresa_modulos to authenticated;
create policy fixture_membership_select on public.usuario_empresas for select to authenticated
  using (usuario_id = (select auth.uid()) and activo = true);
create policy fixture_company_select on public.empresas for select to authenticated
  using (exists (select 1 from public.usuario_empresas ue where ue.usuario_id = (select auth.uid()) and ue.empresa_id = empresas.id and ue.activo = true));
create policy fixture_module_select on public.empresa_modulos for select to authenticated
  using (exists (select 1 from public.usuario_empresas ue where ue.usuario_id = (select auth.uid()) and ue.empresa_id = empresa_modulos.empresa_id and ue.activo = true));
commit;
