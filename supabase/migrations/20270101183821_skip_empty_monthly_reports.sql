-- Members with no working sets in the month get no monthly report and no
-- "your report is ready" notification. Everything else in the function stays as it is.
do $patch$
declare
  definition text := pg_get_functiondef('fwb_private.generate_monthly_training_reports(date)'::regprocedure);
  old_text constant text := E'    from summary\n    on conflict (client_email, report_month) do nothing;';
  new_text constant text := E'    from summary\n    where summary.working_sets > 0\n    on conflict (client_email, report_month) do nothing;';
begin
  if position(new_text in definition) > 0 then return; end if;
  if (length(definition) - length(replace(definition, old_text, ''))) <> length(old_text) then
    raise exception 'generate_monthly_training_reports has changed; update this migration';
  end if;
  execute replace(definition, old_text, new_text);
end;
$patch$;
