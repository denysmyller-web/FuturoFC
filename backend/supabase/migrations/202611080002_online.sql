-- Online application operations. No client can write memberships or financial
-- data directly. The administrator still owns the group's financial records.
create table app_private.fc_invites(group_id uuid primary key references public.fc_groups(id) on delete cascade,code_hash text not null unique,expires_at timestamptz not null);
create table app_private.fc_join_attempts(user_id uuid not null,attempted_at timestamptz not null default now());
create index fc_join_attempts_user_time on app_private.fc_join_attempts(user_id,attempted_at);
create unique index fc_member_athlete on public.fc_members(group_id,athlete_id) where athlete_id is not null;
alter table app_private.fc_invites enable row level security;
alter table app_private.fc_join_attempts enable row level security;
revoke all on app_private.fc_invites,app_private.fc_join_attempts from public,anon,authenticated;

create function app_private.fc_projection(j jsonb) returns jsonb language sql immutable set search_path='' as $$
 select jsonb_build_object('athletes',(select coalesce(jsonb_agg(jsonb_build_object('id',a->'id','name',a->'name','level',a->'level','goalkeeper',a->'goalkeeper')),'[]') from jsonb_array_elements(coalesce(j->'athletes','[]')) a))
 || (select coalesce(jsonb_object_agg(key,value),'{}') from jsonb_each(j) where key=any(array['group','fee','due','rotation','arrivalOrder','present','lastResult','gkA','gkB','ca','cb','size','first','other','balanced','tieA','eventName','attendanceExpires','end','paused']));
$$;

create or replace function public.fc_get_group(p_group uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare g public.fc_groups;d app_private.fc_documents;member public.fc_members;result_state jsonb;own_athlete jsonb;
begin
 select * into g from public.fc_groups where id=p_group;
 if not found then raise exception 'Grupo não encontrado';end if;
 select * into member from public.fc_members where group_id=p_group and user_id=auth.uid();
 if not found then raise exception 'Grupo não autorizado';end if;
 select * into d from app_private.fc_documents where group_id=p_group;
 result_state:=case when g.owner_id=auth.uid() then d.admin_state else d.player_state end;
 if g.owner_id<>auth.uid() then
   select a into own_athlete from jsonb_array_elements(coalesce(d.admin_state->'athletes','[]')) a where a->>'id'=member.athlete_id;
   result_state:=jsonb_set(result_state,'{athletes}',(select coalesce(jsonb_agg(case when a->>'id'=member.athlete_id then a||jsonb_build_object('payments',coalesce(own_athlete->'payments','{}'),'receipts',coalesce(own_athlete->'receipts','{}')) else a end),'[]') from jsonb_array_elements(coalesce(result_state->'athletes','[]')) a));
 end if;
 return jsonb_build_object('id',g.id,'name',g.name,'createdAt',g.created_at,'trialEndsAt',g.created_at+interval '720 hours','serverNow',now(),'adminAccess',app_private.fc_admin_has_access(g.id),'role',case when g.owner_id=auth.uid() then 'admin' else 'player' end,'athleteId',member.athlete_id,'version',d.version,'state',result_state);
end $$;

create or replace function public.fc_save_group(p_group uuid,p_version bigint,p_admin jsonb) returns bigint
language plpgsql security definer set search_path='' as $$
declare current_version bigint;
begin
 if not exists(select 1 from public.fc_groups where id=p_group and owner_id=auth.uid()) then raise exception 'Somente administrador';end if;
 if not app_private.fc_admin_has_access(p_group) then raise exception 'Período gratuito encerrado; assinatura necessária';end if;
 if jsonb_typeof(p_admin)<>'object' or octet_length(p_admin::text)>1000000 then raise exception 'Estado inválido ou muito grande';end if;
 if p_admin ?| array['admin','adminHash','adminGoogleUid','adminEmail','key'] then raise exception 'Não envie credenciais locais';end if;
 if exists(select 1 from jsonb_array_elements(coalesce(p_admin->'athletes','[]')) a where a ?| array['pin','pinHash','googleUid','email']) then raise exception 'Não envie credenciais dos atletas';end if;
 if jsonb_array_length(coalesce(p_admin->'athletes','[]'))>200 then raise exception 'Limite de 200 atletas por grupo nesta versão';end if;
 select version into current_version from app_private.fc_documents where group_id=p_group for update;
 if current_version<>p_version then raise exception 'Conflito: atualize os dados antes de salvar';end if;
 if length(trim(coalesce(p_admin->>'group',''))) not between 1 and 80 then raise exception 'Nome do grupo inválido';end if;
 update public.fc_groups set name=trim(p_admin->>'group') where id=p_group;
 update app_private.fc_documents set admin_state=p_admin,player_state=app_private.fc_projection(p_admin),version=version+1,updated_at=now() where group_id=p_group;
 return current_version+1;
end $$;

create function public.fc_list_groups() returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',g.id,'name',g.name,'role',case when g.owner_id=auth.uid() then 'admin' else 'player' end,'athleteId',m.athlete_id)),'[]') from public.fc_groups g join public.fc_members m on m.group_id=g.id where m.user_id=auth.uid();
$$;
create function public.fc_rotate_invite(p_group uuid) returns text language plpgsql security definer set search_path='' as $$
declare code text:=replace(gen_random_uuid()::text,'-','');
begin
 if not exists(select 1 from public.fc_groups where id=p_group and owner_id=auth.uid()) or not app_private.fc_admin_has_access(p_group) then raise exception 'Administrador sem autorização';end if;
 insert into app_private.fc_invites values(p_group,encode(sha256(convert_to(code,'UTF8')),'hex'),now()+interval '168 hours') on conflict(group_id) do update set code_hash=excluded.code_hash,expires_at=excluded.expires_at;
 return code;
end $$;
create function public.fc_join_group(p_code text,p_name text) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid();g uuid;d app_private.fc_documents;a jsonb;athlete text;roster jsonb;st jsonb;
begin
 if actor is null then raise exception 'Autenticação obrigatória';end if;
 if (select count(*) from app_private.fc_join_attempts where user_id=actor and attempted_at>now()-interval '1 minute')>=10 then return jsonb_build_object('error','Muitas tentativas. Aguarde um minuto.');end if;
 insert into app_private.fc_join_attempts(user_id) values(actor);
 if length(trim(p_name)) not between 1 and 80 or length(trim(p_code))<>32 then return jsonb_build_object('error','Nome ou chave inválidos.');end if;
 select group_id into g from app_private.fc_invites where code_hash=encode(sha256(convert_to(lower(trim(p_code)),'UTF8')),'hex') and expires_at>now();
 if g is null then return jsonb_build_object('error','Chave inválida ou expirada.');end if;
 if exists(select 1 from public.fc_members where group_id=g and user_id=actor) then return jsonb_build_object('groupId',g);end if;
 select * into d from app_private.fc_documents where group_id=g for update;
 roster:=coalesce(d.admin_state->'athletes','[]');
 select value into a from jsonb_array_elements(roster) where lower(trim(value->>'name'))=lower(trim(p_name)) limit 1;
 if a is not null then
   athlete:=a->>'id';
   if exists(select 1 from public.fc_members where group_id=g and athlete_id=athlete) then return jsonb_build_object('error','Este cadastro já foi vinculado. Entre com sua conta original.');end if;
 else
   if jsonb_array_length(roster)>=200 then return jsonb_build_object('error','Grupo cheio.');end if;
   athlete:=gen_random_uuid()::text;
   roster:=roster||jsonb_build_array(jsonb_build_object('id',athlete,'name',trim(p_name),'level',3,'goalkeeper',false,'payments','{}'::jsonb,'receipts','{}'::jsonb));
 end if;
 insert into public.fc_members(group_id,user_id,athlete_id) values(g,actor,athlete);
 st:=d.admin_state||jsonb_build_object('athletes',roster);
 update app_private.fc_documents set admin_state=st,player_state=app_private.fc_projection(st),version=version+1,updated_at=now() where group_id=g;
 return jsonb_build_object('groupId',g);
end $$;

create function public.fc_checkin(p_group uuid,p_code text) returns void language plpgsql security definer set search_path='' as $$
declare athlete text;d app_private.fc_documents;st jsonb;arrivals jsonb;attendees jsonb;
begin
 select athlete_id into athlete from public.fc_members where group_id=p_group and user_id=auth.uid();
 if athlete is null then raise exception 'Jogador não vinculado';end if;
 select * into d from app_private.fc_documents where group_id=p_group for update;
 if coalesce(d.admin_state->>'attendanceToken','')='' or p_code<>'futurofc:presence:'||(d.admin_state->>'attendanceToken') or coalesce((d.admin_state->>'attendanceExpires')::bigint,0)<=extract(epoch from now())*1000 then raise exception 'QR inválido ou expirado';end if;
 if not exists(select 1 from jsonb_array_elements(coalesce(d.admin_state->'athletes','[]')) a where a->>'id'=athlete) then raise exception 'Atleta removido do elenco';end if;
 arrivals:=coalesce(d.admin_state->'arrivalOrder','[]');attendees:=coalesce(d.admin_state->'present','[]');
 if not arrivals @> jsonb_build_array(athlete) then arrivals:=arrivals||jsonb_build_array(athlete);end if;
 if not attendees @> jsonb_build_array(athlete) then attendees:=attendees||jsonb_build_array(athlete);end if;
 st:=d.admin_state||jsonb_build_object('arrivalOrder',arrivals,'present',attendees);
 update app_private.fc_documents set admin_state=st,player_state=app_private.fc_projection(st),version=version+1,updated_at=now() where group_id=p_group;
end $$;

create function app_private.fc_storage_read(path text) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.fc_groups g join public.fc_members m on m.group_id=g.id where g.id::text=split_part(path,'/',1) and m.user_id=auth.uid() and (g.owner_id=auth.uid() or split_part(path,'/',2)=auth.uid()::text));
$$;
create function app_private.fc_storage_insert(path text) returns boolean language sql stable security definer set search_path='' as $$
 select split_part(path,'/',2)=auth.uid()::text and split_part(path,'/',3) ~ '^[a-zA-Z0-9-]+\.(pdf|jpg|png)$' and split_part(path,'/',4)='' and exists(select 1 from public.fc_members m where m.group_id::text=split_part(path,'/',1) and m.user_id=auth.uid());
$$;
-- Policies need permission to call these boolean predicates, not read tables.
grant usage on schema app_private to authenticated;
grant execute on function app_private.fc_storage_read(text),app_private.fc_storage_insert(text) to authenticated;
create policy fc_receipt_read on storage.objects for select to authenticated using(bucket_id='fc-receipts' and app_private.fc_storage_read(name));
create policy fc_receipt_insert on storage.objects for insert to authenticated with check(bucket_id='fc-receipts' and app_private.fc_storage_insert(name));

create function public.fc_submit_receipt(p_group uuid,p_period text,p_file text) returns void language plpgsql security definer set search_path='' as $$
declare athlete text;object_path text;d app_private.fc_documents;st jsonb;roster jsonb;record jsonb;row_a jsonb;updated jsonb:='[]';
begin
 select athlete_id into athlete from public.fc_members where group_id=p_group and user_id=auth.uid();
 if athlete is null then raise exception 'Jogador não vinculado';end if;
 if p_period !~ '^20[0-9]{2}-(0[1-9]|1[0-2])$' or p_file !~ '^[a-zA-Z0-9-]+\.(pdf|jpg|png)$' then raise exception 'Arquivo ou mês inválido';end if;
 object_path:=p_group::text||'/'||auth.uid()::text||'/'||p_file;
 if not exists(select 1 from storage.objects where bucket_id='fc-receipts' and name=object_path) then raise exception 'Envie primeiro o arquivo';end if;
 select * into d from app_private.fc_documents where group_id=p_group for update;
 roster:=coalesce(d.admin_state->'athletes','[]');
 if not exists(select 1 from jsonb_array_elements(roster) a where a->>'id'=athlete) then raise exception 'Atleta não cadastrado';end if;
 if exists(select 1 from jsonb_array_elements(roster) a where a->>'id'=athlete and coalesce(a->'payments','{}') ? p_period) then raise exception 'Mensalidade já paga';end if;
 record:=jsonb_build_object('file',p_file,'cloudPath',object_path,'status','Pendente','submittedAt',floor(extract(epoch from now())*1000),'expectedCents',coalesce((d.admin_state->>'fee')::integer,5000));
 for row_a in select value from jsonb_array_elements(roster) loop
   if row_a->>'id'=athlete then row_a:=row_a||jsonb_build_object('receipts',coalesce(row_a->'receipts','{}')||jsonb_build_object(p_period,record));end if;
   updated:=updated||jsonb_build_array(row_a);
 end loop;
 insert into app_private.fc_receipts(group_id,user_id,athlete_id,period,object_path) values(p_group,auth.uid(),athlete,p_period,object_path);
 st:=d.admin_state||jsonb_build_object('athletes',updated);
 update app_private.fc_documents set admin_state=st,player_state=app_private.fc_projection(st),version=version+1,updated_at=now() where group_id=p_group;
end $$;

revoke all on function public.fc_list_groups(),public.fc_rotate_invite(uuid),public.fc_join_group(text,text),public.fc_checkin(uuid,text),public.fc_submit_receipt(uuid,text,text) from public,anon;
grant execute on function public.fc_list_groups(),public.fc_rotate_invite(uuid),public.fc_join_group(text,text),public.fc_checkin(uuid,text),public.fc_submit_receipt(uuid,text,text) to authenticated;
revoke all on function app_private.fc_projection(jsonb) from public,anon,authenticated;
revoke all on function app_private.fc_storage_read(text),app_private.fc_storage_insert(text) from public,anon;
