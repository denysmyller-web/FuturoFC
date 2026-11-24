import fs from 'node:fs/promises';
import assert from 'node:assert/strict';
import {pathToFileURL} from 'node:url';
const {PGlite}=await import(pathToFileURL(process.argv[2]));
const db=new PGlite();
try{
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;create table auth.users(id uuid primary key);create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;grant usage on schema auth to authenticated;create schema storage;create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);create table storage.objects(id uuid default gen_random_uuid(),bucket_id text,name text);alter table storage.objects enable row level security;grant usage on schema storage to authenticated;grant select,insert on storage.objects to authenticated;`);
 for(const name of ['202611080001_launch.sql','202611080002_online.sql','202611240003_reminders.sql'])await db.exec(await fs.readFile(new URL('../backend/supabase/migrations/'+name,import.meta.url),'utf8'));
 const owner='00000000-0000-4000-8000-000000000001',player='00000000-0000-4000-8000-000000000002',outsider='00000000-0000-4000-8000-000000000003';
 await db.query('insert into auth.users values($1),($2),($3)',[owner,player,outsider]);
 const row=(await db.query("select extract(dow from ((now() at time zone 'America/Cuiaba')::date+1))::integer as dow,extract(day from ((now() at time zone 'America/Cuiaba')::date+1))::integer as day,to_char((now() at time zone 'America/Cuiaba')::date+1,'YYYY-MM') as period")).rows[0];
 async function as(uid){await db.exec('reset role');await db.query("select set_config('request.jwt.claim.sub',$1,false)",[uid]);await db.exec('set role authenticated')}
 await as(owner);const group=(await db.query("select public.fc_create_group('Canelada FC') as id")).rows[0].id;
 const state={group:'Canelada FC',fee:5000,due:row.day,athletes:[{id:'p',name:'Jogador Teste',level:3,goalkeeper:false,payments:{},receipts:{}}]};
 await db.query('select public.fc_save_group($1,0,$2)',[group,state]);
 const code=(await db.query('select public.fc_rotate_invite($1) as code',[group])).rows[0].code;
 const settings={days:[row.dow],matchTime:'20:00',hour:0,timezone:'America/Cuiaba',games:true,fees:true};
 await db.query('select public.fc_save_reminder_settings($1,$2)',[group,settings]);
 await assert.rejects(()=>db.query('select public.fc_save_reminder_settings($1,$2)',[group,{...settings,days:[9]}]));
 await as(player);await db.query('select public.fc_join_group($1,$2)',[code,'Jogador Teste']);
 assert.deepEqual((await db.query('select public.fc_get_reminder_settings($1) as s',[group])).rows[0].s,settings);
 await assert.rejects(()=>db.query('select public.fc_save_reminder_settings($1,$2)',[group,settings]));
 await assert.rejects(()=>db.query('select public.fc_claim_reminders()'));
 await db.exec('reset role');await db.query("insert into app_private.fc_push_config values(true,$1,true,'https://futuro-fc-web.tartdecor.chatgpt.site')",['public-key-test']);
 const sub={endpoint:'https://fcm.googleapis.com/fcm/send/test',keys:{p256dh:'A'.repeat(87),auth:'B'.repeat(22)}};
 await as(player);await db.query('select public.fc_register_push($1)',[sub]);
 await assert.rejects(()=>db.query('select public.fc_register_push($1)',[{...sub,endpoint:'https://127.0.0.1/private'}]));
 await assert.rejects(()=>db.query('select * from app_private.fc_push_devices'));
 await as(outsider);await assert.rejects(()=>db.query('select public.fc_get_reminder_settings($1)',[group]));
 await db.exec('reset role;set role service_role');let jobs=(await db.query('select public.fc_claim_reminders() as jobs')).rows[0].jobs;
 assert.equal(jobs.length,2);assert(jobs.some(j=>j.payload.title==='Amanhã tem jogo!'));assert(jobs.some(j=>j.payload.title==='Mensalidade vence amanhã'));
 assert.deepEqual((await db.query('select public.fc_claim_reminders() as jobs')).rows[0].jobs,[]);
 for(const j of jobs)await db.query('select public.fc_ack_reminder($1,$2,true,false)',[j.eventId,j.endpoint]);
 assert.deepEqual((await db.query('select public.fc_claim_reminders() as jobs')).rows[0].jobs,[]);
 // A new unpaid preparation is suppressed if payment is confirmed before delivery.
 await db.exec('reset role;delete from app_private.fc_push_outbox');
 await as(owner);const version=(await db.query('select public.fc_get_group($1) as g',[group])).rows[0].g.version;
 state.athletes[0].payments[row.period]=5000;await db.query('select public.fc_save_group($1,$2,$3)',[group,version,state]);
 await db.exec('reset role;set role service_role');jobs=(await db.query('select public.fc_claim_reminders() as jobs')).rows[0].jobs;assert.equal(jobs.length,1);assert.equal(jobs[0].payload.title,'Amanhã tem jogo!');
 await as(player);await db.query('select public.fc_unregister_push($1)',[sub.endpoint]);
 await db.exec('reset role');assert.equal((await db.query('select count(*)::integer as n from app_private.fc_push_devices')).rows[0].n,0);
 console.log('PASS: reminder settings/admin isolation, subscriptions/private endpoints, invalid host rejection, game+unpaid fee, claim lease/dedup, paid suppression and unsubscribe.');
}finally{await db.close()}
