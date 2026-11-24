-- Run only after deploying reminder-dispatch, storing secrets in Vault,
-- and testing one authorized invocation. No secrets belong in this file.
-- Required Vault entries: futurofc_project_url and futurofc_reminder_cron_secret.
create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;
select cron.schedule('futurofc-reminders-every-15-minutes','*/15 * * * *',$job$
 select net.http_post(
  url := (select decrypted_secret from vault.decrypted_secrets where name='futurofc_project_url')||'/functions/v1/reminder-dispatch',
  headers := jsonb_build_object('Content-Type','application/json','X-Reminder-Secret',(select decrypted_secret from vault.decrypted_secrets where name='futurofc_reminder_cron_secret')),
  body := '{}'::jsonb,timeout_milliseconds := 10000
 );
$job$);
