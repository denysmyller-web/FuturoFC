-- Apply after 202611080001 and 202611080002. No change to Android documents.
create table app_private.fc_reminder_settings (
 group_id uuid primary key references public.fc_groups(id) on delete cascade,
 settings jsonb not null, updated_at timestamptz not null default now()
);
create table app_private.fc_push_config (
 singleton boolean primary key default true check(singleton),public_key text not null,
 enabled boolean not null default false,site_url text not null check(site_url ~ '^https://')
);
create table app_private.fc_push_devices (
 endpoint text primary key,user_id uuid not null references auth.users(id) on delete cascade,
 subscription jsonb not null,updated_at timestamptz not null default now()
);
create table app_private.fc_push_outbox (
 id uuid primary key default gen_random_uuid(),user_id uuid not null references auth.users(id) on delete cascade,
 group_id uuid not null references public.fc_groups(id) on delete cascade,kind text not null,
 target_date date not null,payload jsonb not null,expires_at timestamptz not null,
 created_at timestamptz not null default now(),unique(user_id,group_id,kind,target_date)
);
create table app_private.fc_push_deliveries (
 event_id uuid not null references app_private.fc_push_outbox(id) on delete cascade,
 endpoint text not null references app_private.fc_push_devices(endpoint) on delete cascade,
 sent_at timestamptz,lease_until timestamptz,attempts integer not null default 0,primary key(event_id,endpoint)
);
alter table app_private.fc_reminder_settings enable row level security;
alter table app_private.fc_push_config enable row level security;
alter table app_private.fc_push_devices enable row level security;
alter table app_private.fc_push_outbox enable row level security;
alter table app_private.fc_push_deliveries enable row level security;
revoke all on app_private.fc_reminder_settings,app_private.fc_push_config,app_private.fc_push_devices,app_private.fc_push_outbox,app_private.fc_push_deliveries from public,anon,authenticated;

create function public.fc_get_reminder_settings(p_group uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from public.fc_members where group_id=p_group and user_id=auth.uid()) then raise exception 'Grupo não autorizado';end if;
 return coalesce((select settings from app_private.fc_reminder_settings where group_id=p_group),' {"days":[],"matchTime":"20:00","hour":9,"timezone":"America/Cuiaba","games":true,"fees":true}'::jsonb);
end $$;
create function public.fc_save_reminder_settings(p_group uuid,p_settings jsonb) returns void language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from public.fc_groups where id=p_group and owner_id=auth.uid()) or not app_private.fc_admin_has_access(p_group) then raise exception 'Somente administrador com acesso ativo';end if;
 if jsonb_typeof(p_settings) is distinct from 'object' or octet_length(p_settings::text)>2000 or jsonb_typeof(p_settings->'days') is distinct from 'array' or jsonb_array_length(p_settings->'days')>7 then raise exception 'Configuração inválida';end if;
 if exists(select 1 from jsonb_array_elements(p_settings->'days') d where d::text !~ '^[0-6]$') then raise exception 'Dias inválidos';end if;
 if coalesce(p_settings->>'matchTime','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or coalesce(p_settings->>'hour','') !~ '^([0-9]|1[0-9]|2[0-3])$' then raise exception 'Horário inválido';end if;
 if not exists(select 1 from pg_catalog.pg_timezone_names where name=p_settings->>'timezone') then raise exception 'Fuso inválido';end if;
 if jsonb_typeof(p_settings->'games') is distinct from 'boolean' or jsonb_typeof(p_settings->'fees') is distinct from 'boolean' then raise exception 'Opções inválidas';end if;
 insert into app_private.fc_reminder_settings(group_id,settings) values(p_group,p_settings) on conflict(group_id) do update set settings=excluded.settings,updated_at=now();
end $$;
create function public.fc_get_notification_config() returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce((select jsonb_build_object('publicKey',public_key,'ready',enabled) from app_private.fc_push_config where singleton),' {"ready":false}'::jsonb);
$$;
create function public.fc_register_push(p_subscription jsonb) returns void language plpgsql security definer set search_path='' as $$
declare v_endpoint text:=p_subscription->>'endpoint';host text;
begin
 if auth.uid() is null then raise exception 'Autenticação obrigatória';end if;
 if octet_length(p_subscription::text)>6000 or length(v_endpoint)>3000 or v_endpoint !~ '^https://[^/]+/' then raise exception 'Assinatura inválida';end if;
 host:=split_part(split_part(v_endpoint,'/',3),':',1);
 if host not in ('fcm.googleapis.com','updates.push.services.mozilla.com','web.push.apple.com') and host !~ '^[a-z0-9.-]+\.notify\.windows\.com$' then raise exception 'Provedor de push não autorizado';end if;
 if coalesce(p_subscription#>>'{keys,p256dh}','') !~ '^[A-Za-z0-9_-]{80,100}={0,2}$' or coalesce(p_subscription#>>'{keys,auth}','') !~ '^[A-Za-z0-9_-]{20,30}={0,2}$' then raise exception 'Chaves inválidas';end if;
 if not exists(select 1 from app_private.fc_push_config where enabled) then raise exception 'Push não ativado no servidor';end if;
 -- Endpoint belongs to the browser, not to a group; logout revokes this device.
 insert into app_private.fc_push_devices values(v_endpoint,auth.uid(),p_subscription,now()) on conflict(endpoint) do update set user_id=excluded.user_id,subscription=excluded.subscription,updated_at=now();
end $$;
create function public.fc_unregister_push(p_endpoint text) returns void language sql security definer set search_path='' as $$
 delete from app_private.fc_push_devices where endpoint=p_endpoint and user_id=auth.uid();
$$;

-- Only a server role may prepare/claim or acknowledge unattended deliveries.
create function public.fc_claim_reminders() returns jsonb language plpgsql security definer set search_path='' as $$
declare cfg record;local_now timestamp;target date;st jsonb;mr record;ar jsonb;period text;kind text;payload jsonb;last_day integer;result jsonb;
begin
 if not exists(select 1 from app_private.fc_push_config where enabled) then return '[]';end if;
 for cfg in select r.group_id,r.settings,g.name from app_private.fc_reminder_settings r join public.fc_groups g on g.id=r.group_id loop
  local_now:=now() at time zone (cfg.settings->>'timezone');target:=local_now::date+1;
  if extract(hour from local_now)<(cfg.settings->>'hour')::integer then continue;end if;
  select admin_state into st from app_private.fc_documents where group_id=cfg.group_id;
  period:=to_char(target,'YYYY-MM');last_day:=extract(day from date_trunc('month',target)+interval '1 month - 1 day');
  for mr in select user_id,athlete_id from public.fc_members where group_id=cfg.group_id and exists(select 1 from app_private.fc_push_devices p where p.user_id=fc_members.user_id) loop
   if coalesce((cfg.settings->>'games')::boolean,false) and (cfg.settings->'days') @> jsonb_build_array(extract(dow from target)::integer) then
    payload:=jsonb_build_object('title','Amanhã tem jogo!','body',cfg.name||': partida amanhã às '||(cfg.settings->>'matchTime')||'. Confirme sua presença.','tag','game-'||cfg.group_id||'-'||target);
    insert into app_private.fc_push_outbox(user_id,group_id,kind,target_date,payload,expires_at) values(mr.user_id,cfg.group_id,'game',target,payload,target::timestamp at time zone (cfg.settings->>'timezone')) on conflict do nothing;
   end if;
   if mr.athlete_id is not null and coalesce((cfg.settings->>'fees')::boolean,false) and extract(day from target)=least(greatest(coalesce((st->>'due')::integer,10),1),last_day) then
    select value into ar from jsonb_array_elements(coalesce(st->'athletes','[]')) where value->>'id'=mr.athlete_id;
    if ar is not null and not coalesce(ar->'payments','{}') ? period then
     payload:=jsonb_build_object('title','Mensalidade vence amanhã','body',cfg.name||': lembrete da mensalidade. Consulte o valor e envie o comprovante no aplicativo.','tag','fee-'||cfg.group_id||'-'||period);
     insert into app_private.fc_push_outbox(user_id,group_id,kind,target_date,payload,expires_at) values(mr.user_id,cfg.group_id,'fee',target,payload,target::timestamp at time zone (cfg.settings->>'timezone')) on conflict do nothing;
    end if;
   end if;
  end loop;
 end loop;
 -- Discard reminders disabled or rescheduled after an earlier preparation.
 delete from app_private.fc_push_outbox o where not exists (
  select 1 from app_private.fc_reminder_settings r where r.group_id=o.group_id
  and case when o.kind='game' then coalesce((r.settings->>'games')::boolean,false) and (r.settings->'days') @> jsonb_build_array(extract(dow from o.target_date)::integer)
  else coalesce((r.settings->>'fees')::boolean,false) end
 );
 -- Re-check payment before claiming, including retries of an earlier preparation.
 delete from app_private.fc_push_outbox o using public.fc_members m,app_private.fc_documents d
 where o.kind='fee' and m.group_id=o.group_id and m.user_id=o.user_id and d.group_id=o.group_id
 and exists(select 1 from jsonb_array_elements(coalesce(d.admin_state->'athletes','[]')) a where a->>'id'=m.athlete_id and coalesce(a->'payments','{}') ? to_char(o.target_date,'YYYY-MM'));
 insert into app_private.fc_push_deliveries(event_id,endpoint)
 select o.id,p.endpoint from app_private.fc_push_outbox o join app_private.fc_push_devices p on p.user_id=o.user_id
 where o.expires_at>now() and exists(select 1 from public.fc_members m where m.group_id=o.group_id and m.user_id=o.user_id) on conflict do nothing;
 with claimed as (
 select d.event_id,d.endpoint from app_private.fc_push_deliveries d join app_private.fc_push_outbox o on o.id=d.event_id join app_private.fc_push_devices p on p.endpoint=d.endpoint and p.user_id=o.user_id
 where d.sent_at is null and d.attempts<4 and (d.lease_until is null or d.lease_until<now()) and o.expires_at>now()
 and exists(select 1 from public.fc_members m where m.group_id=o.group_id and m.user_id=o.user_id)
 order by o.created_at limit 100 for update of d skip locked
 ),leased as (update app_private.fc_push_deliveries d set lease_until=now()+interval '5 minutes',attempts=attempts+1 from claimed c where d.event_id=c.event_id and d.endpoint=c.endpoint returning d.event_id,d.endpoint)
 select coalesce(jsonb_agg(jsonb_build_object('eventId',l.event_id,'endpoint',l.endpoint,'subscription',p.subscription,'payload',o.payload)),'[]') into result from leased l join app_private.fc_push_devices p on p.endpoint=l.endpoint join app_private.fc_push_outbox o on o.id=l.event_id;
 return result;
end $$;
create function public.fc_ack_reminder(p_event uuid,p_endpoint text,p_success boolean,p_gone boolean default false) returns void language plpgsql security definer set search_path='' as $$
begin
 if p_gone then delete from app_private.fc_push_devices where endpoint=p_endpoint;return;end if;
 if p_success then update app_private.fc_push_deliveries set sent_at=now(),lease_until=null where event_id=p_event and endpoint=p_endpoint;end if;
end $$;
revoke all on function public.fc_get_reminder_settings(uuid),public.fc_save_reminder_settings(uuid,jsonb),public.fc_get_notification_config(),public.fc_register_push(jsonb),public.fc_unregister_push(text),public.fc_claim_reminders(),public.fc_ack_reminder(uuid,text,boolean,boolean) from public,anon,authenticated;
grant execute on function public.fc_get_reminder_settings(uuid),public.fc_save_reminder_settings(uuid,jsonb),public.fc_get_notification_config(),public.fc_register_push(jsonb),public.fc_unregister_push(text) to authenticated;
grant execute on function public.fc_claim_reminders(),public.fc_ack_reminder(uuid,text,boolean,boolean) to service_role;
