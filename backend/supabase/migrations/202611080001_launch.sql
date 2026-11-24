-- Supabase staging schema. Run only in the project's SQL migration flow.
-- Auth is Supabase Auth; never upload the local pin hashes to this service.
create schema if not exists app_private;
revoke all on schema app_private from public, anon, authenticated;

create table public.fc_groups (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null unique references auth.users(id),
  name text not null check (length(trim(name)) between 1 and 80),
  created_at timestamptz not null default now()
);
create table public.fc_members (
  group_id uuid not null references public.fc_groups(id) on delete cascade,
  user_id uuid not null references auth.users(id),
  athlete_id text,
  primary key (group_id, user_id)
);
create table app_private.fc_documents (
  group_id uuid primary key references public.fc_groups(id) on delete cascade,
  admin_state jsonb not null default '{}',
  player_state jsonb not null default '{}',
  version bigint not null default 0,
  updated_at timestamptz not null default now()
);
create table app_private.fc_subscriptions (
  group_id uuid primary key references public.fc_groups(id) on delete cascade,
  owner_id uuid not null references auth.users(id),
  token_hash text not null unique,
  purchase_token text not null,
  product_id text not null check (product_id = 'futurofc_admin_mensal'),
  subscription_state text not null,
  expires_at timestamptz,
  verified_at timestamptz not null default now()
);
create table app_private.fc_receipts (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.fc_groups(id) on delete cascade,
  user_id uuid not null references auth.users(id),
  athlete_id text not null,
  period text not null check (period ~ '^20[0-9]{2}-(0[1-9]|1[0-2])$'),
  object_path text not null unique,
  status text not null default 'Pendente' check (status in ('Pendente','Aprovado','Recusado')),
  submitted_at timestamptz not null default now()
);
alter table public.fc_groups enable row level security;
alter table public.fc_members enable row level security;
alter table app_private.fc_documents enable row level security;
alter table app_private.fc_subscriptions enable row level security;
alter table app_private.fc_receipts enable row level security;
revoke all on public.fc_groups, public.fc_members from anon, authenticated;
revoke all on all tables in schema app_private from anon, authenticated;

create function public.fc_create_group(p_name text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare result uuid; actor uuid := auth.uid();
begin
  if actor is null then raise exception 'Autenticação obrigatória'; end if;
  if length(trim(p_name)) not between 1 and 80 then raise exception 'Nome inválido'; end if;
  -- Repeated calls return the same group and DO NOT restart the trial.
  insert into public.fc_groups(owner_id,name) values(actor,trim(p_name))
    on conflict (owner_id) do nothing;
  select id into result from public.fc_groups where owner_id=actor;
  insert into public.fc_members(group_id,user_id) values(result,actor) on conflict do nothing;
  insert into app_private.fc_documents(group_id) values(result) on conflict do nothing;
  return result;
end $$;

create function app_private.fc_admin_has_access(p_group uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.fc_groups g where g.id=p_group and (
    now() < g.created_at + interval '720 hours'
    or exists(select 1 from app_private.fc_subscriptions s where s.group_id=g.id
      and s.owner_id=g.owner_id and s.expires_at > now()
      and s.verified_at > now() - interval '1 hour'
      and s.subscription_state in ('SUBSCRIPTION_STATE_ACTIVE','SUBSCRIPTION_STATE_IN_GRACE_PERIOD','SUBSCRIPTION_STATE_CANCELED'))
  ));
$$;

create function public.fc_get_group(p_group uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare g public.fc_groups; d app_private.fc_documents;
begin
  select * into g from public.fc_groups where id=p_group;
  if not found or not exists(select 1 from public.fc_members where group_id=p_group and user_id=auth.uid()) then
    raise exception 'Grupo não autorizado';
  end if;
  select * into d from app_private.fc_documents where group_id=p_group;
  return jsonb_build_object('id',g.id,'name',g.name,'createdAt',g.created_at,
    'trialEndsAt',g.created_at + interval '720 hours','serverNow',now(),'adminAccess',app_private.fc_admin_has_access(g.id),
    'role',case when g.owner_id=auth.uid() then 'admin' else 'player' end,
    'version',d.version,'state',case when g.owner_id=auth.uid() then d.admin_state else d.player_state end);
end $$;

create function public.fc_save_group(p_group uuid, p_version bigint, p_admin jsonb) returns bigint
language plpgsql security definer set search_path = '' as $$
declare current_version bigint; roster jsonb; projection jsonb;
begin
  if not exists(select 1 from public.fc_groups where id=p_group and owner_id=auth.uid()) then raise exception 'Somente administrador'; end if;
  if not app_private.fc_admin_has_access(p_group) then raise exception 'Período gratuito encerrado; assinatura necessária'; end if;
  if jsonb_typeof(p_admin) <> 'object' or octet_length(p_admin::text) > 250000 then raise exception 'Estado inválido ou muito grande'; end if;
  -- Reject credentials instead of storing local authentication material in the cloud.
  if p_admin ?| array['admin','adminHash','adminGoogleUid','adminEmail','key'] then raise exception 'Remova credenciais locais antes de sincronizar'; end if;
  if exists(select 1 from jsonb_array_elements(coalesce(p_admin->'athletes','[]')) a where a ?| array['pin','pinHash','googleUid','email']) then raise exception 'Não envie credenciais dos atletas'; end if;
  select version into current_version from app_private.fc_documents where group_id=p_group for update;
  if current_version <> p_version then raise exception 'Conflito: atualize os dados antes de salvar'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',a->'id','name',a->'name','level',a->'level','goalkeeper',a->'goalkeeper')),'[]')
    into roster from jsonb_array_elements(coalesce(p_admin->'athletes','[]')) a;
  projection := jsonb_build_object('athletes',roster,'rotation',p_admin->'rotation','arrivalOrder',p_admin->'arrivalOrder',
    'lastResult',p_admin->'lastResult','goalkeeperA',p_admin->'gkA','goalkeeperB',p_admin->'gkB',
    'colorA',p_admin->'ca','colorB',p_admin->'cb','size',p_admin->'size','eventName',p_admin->'eventName');
  update app_private.fc_documents set admin_state=p_admin,player_state=projection,version=version+1,updated_at=now() where group_id=p_group;
  return current_version+1;
end $$;

-- All subscription updates use a server-only RPC. Neither an admin nor a player
-- can write the expiry date, purchase token or payment state with an app JWT.
create function public.fc_record_verified_subscription(p_group uuid,p_owner uuid,p_hash text,p_token text,p_product text,p_state text,p_expiry timestamptz)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists(select 1 from public.fc_groups where id=p_group and owner_id=p_owner) then raise exception 'Proprietário incorreto'; end if;
  if exists(select 1 from app_private.fc_subscriptions where token_hash=p_hash and group_id<>p_group) then raise exception 'Compra já vinculada a outro grupo'; end if;
  insert into app_private.fc_subscriptions(group_id,owner_id,token_hash,purchase_token,product_id,subscription_state,expires_at)
    values(p_group,p_owner,p_hash,p_token,p_product,p_state,p_expiry)
  on conflict(group_id) do update set owner_id=excluded.owner_id,token_hash=excluded.token_hash,purchase_token=excluded.purchase_token,
    product_id=excluded.product_id,subscription_state=excluded.subscription_state,expires_at=excluded.expires_at,verified_at=now();
end $$;
revoke all on all functions in schema app_private from public, anon, authenticated;
revoke all on function public.fc_create_group(text),public.fc_get_group(uuid),public.fc_save_group(uuid,bigint,jsonb) from public,anon;
grant execute on function public.fc_create_group(text),public.fc_get_group(uuid),public.fc_save_group(uuid,bigint,jsonb) to authenticated;
revoke all on function public.fc_record_verified_subscription(uuid,uuid,text,text,text,text,timestamptz) from public,anon,authenticated;
grant execute on function public.fc_record_verified_subscription(uuid,uuid,text,text,text,text,timestamptz) to service_role;

-- A private bucket only. Until the upload/signed-URL endpoints and membership
-- rules are connected, no client-side policy grants document access.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('fc-receipts','fc-receipts',false,10485760,array['application/pdf','image/jpeg','image/png'])
on conflict(id) do nothing;
