-- Rebrand reviewed system templates without touching user-written messages.
do $migration$
declare
  template record;
  producer regprocedure;
  definition text;
  updated_definition text;
begin
  for template in
    select * from (values
      ('fwb_private.generate_monthly_training_reports(date)', 'Open FWB to view your private ', 'Open GRUNTR to view your private '),
      ('fwb_private.scheduled_notifications()', 'Open FWB when you’re ready to train.', 'Open GRUNTR when you’re ready to train.'),
      ('private.fwb_achievement_event_notification()', 'Open FWB Coach to celebrate this new badge.', 'Open GRUNTR Coach to celebrate this new badge.'),
      ('public.record_client_login_notification()', ' signed in to FWB Training.', ' signed in to GRUNTR.')
    ) as copy(signature, old_text, new_text)
  loop
    producer := to_regprocedure(template.signature);
    if producer is null then continue; end if;
    definition := pg_get_functiondef(producer);
    updated_definition := replace(definition, quote_literal(template.old_text), quote_literal(template.new_text));
    if updated_definition <> definition then
      execute updated_definition;
    end if;
  end loop;
end;
$migration$;

update public.client_notifications
set body = case
  when kind = 'workout_reminder' then 'Open GRUNTR when you’re ready to train.'
  when kind = 'achievement' then 'Open GRUNTR Coach to celebrate this new badge.'
  when kind in ('coach_reply', 'general') then 'Open GRUNTR to read and reply.'
  when kind = 'client_login' then regexp_replace(body, ' signed in to FWB Training\.$', ' signed in to GRUNTR.')
  else replace(body, 'Open FWB to view your private ', 'Open GRUNTR to view your private ')
end
where (kind = 'workout_reminder' and body = 'Open FWB when you’re ready to train.')
   or (kind = 'achievement' and body = 'Open FWB Coach to celebrate this new badge.')
   or (kind in ('coach_reply', 'general') and body = 'Open FWB Training to read and reply.')
   or (kind = 'client_login' and body like '% signed in to FWB Training.')
   or (kind in ('monthly_report', 'general') and title like '%training report%'
       and body like 'Open FWB to view your private % training report.');

update public.client_notifications
set title = 'GRUNTR test alert'
where kind = 'general' and title = 'FWB test alert';
