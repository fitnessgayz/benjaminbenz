-- Update just the canned program wording while keeping each deployed producer's behavior.
do $migration$
declare
  producer regprocedure;
  definition text;
  updated_definition text;
  old_body text;
  old_bodies constant text[] := array[
    'Open FWB to review your latest training plan.',
    'Open FWB to review the plan assigned by your coach.',
    'Open FWB to review the latest workout plan from your coach.'
  ];
begin
  foreach producer in array array[
    to_regprocedure('fwb_private.notify_program()'),
    to_regprocedure('private.fwb_program_notification_trigger()')
  ] loop
    if producer is null then continue; end if;
    definition := pg_get_functiondef(producer);
    updated_definition := definition;
    foreach old_body in array old_bodies loop
      updated_definition := replace(
        updated_definition,
        quote_literal(old_body),
        quote_literal(replace(old_body, 'Open FWB ', 'Open GRUNTR '))
      );
    end loop;
    if updated_definition <> definition then
      execute updated_definition;
    end if;
  end loop;

  -- Push enqueueing runs on INSERT. Update the existing inbox rows in place.
  update public.client_notifications
  set body = replace(body, 'Open FWB ', 'Open GRUNTR ')
  where kind = 'program_update' and body = any(old_bodies);
end;
$migration$;
