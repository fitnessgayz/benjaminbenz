-- Run after the trainer migrations in a disposable database.
begin;

insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
  ('c43dbe57-d3ea-4e99-b026-4accc2cf1001', 'benjaminbenz.fit@gmail.com', now(), '{}'::jsonb),
  ('c43dbe57-d3ea-4e99-b026-4accc2cf1002', 'trainer-messages@example.invalid', now(), '{}'::jsonb),
  ('c43dbe57-d3ea-4e99-b026-4accc2cf1003', 'trainer-message-client@example.invalid', now(), '{}'::jsonb),
  ('c43dbe57-d3ea-4e99-b026-4accc2cf1004', 'other-trainer-messages@example.invalid', now(), '{}'::jsonb);

create function pg_temp.message_actor(p_id uuid, p_email text) returns void
language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object('sub', p_id, 'email', p_email, 'role', 'authenticated')::text, true);
$$;

set local role anon;
do $$
begin
  assert not has_function_privilege(current_user, 'public.gruntr_trainer_messages(uuid,bigint)', 'execute');
  assert not has_function_privilege(current_user, 'public.gruntr_trainer_send_message(uuid,uuid,text)', 'execute');
end;
$$;
reset role;

set local role authenticated;
do $$
declare
  owner_id constant uuid := 'c43dbe57-d3ea-4e99-b026-4accc2cf1001';
  trainer_id constant uuid := 'c43dbe57-d3ea-4e99-b026-4accc2cf1002';
  client_id constant uuid := 'c43dbe57-d3ea-4e99-b026-4accc2cf1003';
  other_id constant uuid := 'c43dbe57-d3ea-4e99-b026-4accc2cf1004';
  trainer_email constant text := 'trainer-messages@example.invalid';
  client_email constant text := 'trainer-message-client@example.invalid';
  other_email constant text := 'other-trainer-messages@example.invalid';
  request_id constant uuid := gen_random_uuid();
  invite_token text;
  other_token text;
  assignment_id uuid;
  new_assignment_id uuid;
  first_message jsonb;
  client_reply jsonb;
begin
  perform pg_temp.message_actor(owner_id, 'benjaminbenz.fit@gmail.com');
  perform public.gruntr_owner_set_trainer(trainer_email, 'Trainer messages fixture', null, true);
  perform public.gruntr_owner_set_trainer(other_email, 'Other trainer messages fixture', null, true);

  perform pg_temp.message_actor(trainer_id, trainer_email);
  invite_token := public.gruntr_trainer_create_invite(client_email)->>'token';
  perform pg_temp.message_actor(other_id, other_email);
  other_token := public.gruntr_trainer_create_invite(client_email)->>'token';
  perform pg_temp.message_actor(client_id, client_email);
  assignment_id := (public.gruntr_trainer_accept_invite(invite_token)->>'assignment_id')::uuid;

  perform pg_temp.message_actor(trainer_id, trainer_email);
  first_message := public.gruntr_trainer_send_message(assignment_id, request_id, '  Welcome to your training plan.  ');
  assert (first_message->>'sender_role') = 'trainer';
  assert (first_message->>'body') = 'Welcome to your training plan.';
  assert first_message = public.gruntr_trainer_send_message(assignment_id, request_id, first_message->>'body');
  assert jsonb_array_length(public.gruntr_trainer_messages(assignment_id)) = 1;
  assert public.gruntr_trainer_get_note(assignment_id) is null;
  assert (public.gruntr_trainer_save_note(assignment_id, 'Private training note.')->>'body') = 'Private training note.';

  perform pg_temp.message_actor(client_id, client_email);
  assert public.gruntr_trainer_messages(assignment_id)->0 = first_message;
  client_reply := public.gruntr_trainer_send_message(assignment_id, gen_random_uuid(), 'I am ready for the next workout.');
  assert (client_reply->>'sender_role') = 'client';
  assert jsonb_array_length(public.gruntr_trainer_messages(assignment_id, (client_reply->>'id')::bigint)) = 1;
  begin
    perform public.gruntr_trainer_get_note(assignment_id);
    raise exception 'Client read a private trainer note.';
  exception when insufficient_privilege then null; end;
  begin
    perform public.gruntr_trainer_save_note(assignment_id, '');
    raise exception 'Client modified a private trainer note.';
  exception when insufficient_privilege then null; end;

  perform pg_temp.message_actor(other_id, other_email);
  assert public.gruntr_trainer_inbox() = '[]'::jsonb;
  begin
    perform public.gruntr_trainer_messages(assignment_id);
    raise exception 'Another trainer read the conversation.';
  exception when insufficient_privilege then null; end;

  perform pg_temp.message_actor(trainer_id, trainer_email);
  assert (public.gruntr_trainer_inbox()->0->>'unread_count')::int = 1;
  assert public.gruntr_trainer_mark_messages_read(assignment_id, (client_reply->>'id')::bigint);
  assert public.gruntr_trainer_mark_messages_read(assignment_id, (first_message->>'id')::bigint);
  assert (public.gruntr_trainer_inbox()->0->>'unread_count')::int = 0;
  assert not public.gruntr_trainer_mark_messages_read(assignment_id, 9223372036854775807);
  assert (public.gruntr_trainer_get_note(assignment_id)->>'body') = 'Private training note.';
  assert (public.gruntr_trainer_save_note(assignment_id, '')->>'body') = '';
  assert public.gruntr_trainer_get_note(assignment_id) is null;
  perform public.gruntr_trainer_save_note(assignment_id, 'Different note.');
  begin
    perform id from trainer_workspace_private.connection_messages;
    raise exception 'Authenticated role bypassed message RPCs.';
  exception when insufficient_privilege then null; end;

  perform pg_temp.message_actor(client_id, client_email);
  assert public.gruntr_trainer_end_assignment(assignment_id);
  new_assignment_id := (public.gruntr_trainer_accept_invite(other_token)->>'assignment_id')::uuid;
  assert public.gruntr_trainer_messages(new_assignment_id) = '[]'::jsonb;

  perform pg_temp.message_actor(trainer_id, trainer_email);
  assert public.gruntr_trainer_inbox() = '[]'::jsonb;
  begin
    perform public.gruntr_trainer_send_message(assignment_id, gen_random_uuid(), 'Former trainer.');
    raise exception 'A disconnected trainer sent a new message.';
  exception when insufficient_privilege then null; end;
  begin
    perform public.gruntr_trainer_get_note(assignment_id);
    raise exception 'A disconnected trainer retained note access.';
  exception when insufficient_privilege then null; end;

  perform pg_temp.message_actor(other_id, other_email);
  assert public.gruntr_trainer_get_note(new_assignment_id) is null;
  assert public.gruntr_trainer_messages(new_assignment_id) = '[]'::jsonb;
end;
$$;

reset role;
rollback;
