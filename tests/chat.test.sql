-- Secret Santa: database tests for the private chat between a Santa and their giftee.
--
-- HOW TO RUN: paste the whole file into the Supabase SQL editor and run it. It always ends with an error whose
-- message is the report (PASS / FAIL lines); that error rolls everything back, so nothing is kept.
-- Unlike backend.test.sql this suite is safe to run next to REAL players: it creates its own fake players with a
-- fixed pairing A gifts B, B gifts C, C gifts A, and never uses the real ones.

create schema t;
grant usage on schema t to public;
create function t.try(sql text) returns text language plpgsql as $$
begin execute sql; return 'OK'; exception when others then return coalesce(nullif(sqlerrm, ''), sqlstate) || ' [' || sqlstate || ']'; end $$;
create function t.val(sql text) returns text language plpgsql security definer as $$
declare r text; begin execute sql into r; return r; exception when others then return 'ERR ' || sqlerrm; end $$;
create function t.as_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{}', true); perform set_config('role', 'anon', true); end $$;
create function t.as_user(uid uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true); perform set_config('role', 'authenticated', true); end $$;
create function t.as_pg() returns void language plpgsql as $$
begin perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '{}', true); end $$;
grant execute on all functions in schema t to public;

do $$
declare
  rep text := '';
  npass int := 0; nfail int := 0;
  org text; r text; j json; n int; i int;
  ta uuid := gen_random_uuid(); tb uuid := gen_random_uuid(); tc uuid := gen_random_uuid(); td uuid := gen_random_uuid();
  pa uuid; pb uuid; pc uuid; pd uuid;
  ua uuid := gen_random_uuid();
  ida bigint; idb bigint;
begin
  select organizer_key into org from public.game_config where id = 1;
  insert into auth.users (id, instance_id, aud, role, email) values (ua, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'chat-test@example.test');
  insert into public.players (token, codename, real_name) values (ta, 'zz-chat-A', 'Real A') returning id into pa;
  insert into public.players (token, codename, real_name) values (tb, 'zz-chat-B', 'Real B') returning id into pb;
  insert into public.players (token, codename, real_name) values (tc, 'zz-chat-C', 'Real C') returning id into pc;
  insert into public.players (token, codename, real_name) values (td, 'zz-chat-D', 'Real D') returning id into pd;
  update public.game_config set require_google = false where id = 1;
  -- fixed pairing for the test only: A gifts B, B gifts C, C gifts A. D has no match.
  insert into public.assignments (giver_id, receiver_id) values (pa, pb), (pb, pc), (pc, pa);

  perform t.as_anon();
  -- ---------------------------------------------------------------- who may use a thread
  r := t.try(format($q$select public.chat_get(%L, 'santa')$q$, td));
  rep := rep || case when r like '%no_match%' then 'PASS' else 'FAIL' end || ' C01 a player without a match has no chat (' || r || E')\n';
  r := t.try(format($q$select public.chat_send(%L, 'santa', 'hi')$q$, td));
  rep := rep || case when r like '%no_match%' then 'PASS' else 'FAIL' end || ' C02 a player without a match cannot send (' || r || E')\n';
  r := t.try(format($q$select public.chat_get(%L, 'santa')$q$, gen_random_uuid()));
  rep := rep || case when r like '%not_joined%' then 'PASS' else 'FAIL' end || ' C03 a stranger with a made-up token is refused (' || r || E')\n';
  r := t.try(format($q$select public.chat_get(%L, 'everyone')$q$, ta));
  rep := rep || case when r like '%bad_thread%' then 'PASS' else 'FAIL' end || ' C04 an unknown thread name is refused (' || r || E')\n';

  -- ---------------------------------------------------------------- messages flow both ways
  j := public.chat_send(ta, 'santa', '  hello giftee <b>x</b>  ');
  ida := (j->>'id')::bigint;
  rep := rep || case when (j->>'mine') = 'true' and (j->>'body') = 'hello giftee <b>x</b>' then 'PASS' else 'FAIL' end || E' C05 a Santa can send; the text is trimmed and stored exactly otherwise\n';
  j := public.chat_get(tb, 'giftee');
  rep := rep || case when json_array_length(j->'messages') = 1 and ((j->'messages'->0)->>'mine') = 'false' and (j->>'with') is null and j::text not like '%zz-chat-A%' then 'PASS' else 'FAIL' end || E' C06 the giftee sees the message as theirs=false, and is NOT told the Santa\'s codename\n';
  j := public.chat_send(tb, 'giftee', 'hi santa');
  idb := (j->>'id')::bigint;
  j := public.chat_get(ta, 'santa');
  rep := rep || case when json_array_length(j->'messages') = 2 and ((j->'messages'->1)->>'mine') = 'false' and (j->>'with') = 'zz-chat-B' then 'PASS' else 'FAIL' end || E' C07 the Santa sees the giftee\'s reply, from the giftee\'s codename\n';
  j := public.chat_get(ta, 'santa', ida);
  rep := rep || case when json_array_length(j->'messages') = 1 and ((j->'messages'->0)->>'id')::bigint = idb then 'PASS' else 'FAIL' end || E' C08 asking for messages after an id returns only the newer ones\n';

  -- ---------------------------------------------------------------- threads are separate and private
  j := public.chat_get(tb, 'santa');
  rep := rep || case when json_array_length(j->'messages') = 0 and (j->>'with') = 'zz-chat-C' then 'PASS' else 'FAIL' end || E' C09 B\'s other thread (B gifts C) does not contain A and B\'s messages\n';
  j := public.chat_get(tc, 'giftee');
  rep := rep || case when json_array_length(j->'messages') = 0 and j::text not like '%zz-chat-B%' then 'PASS' else 'FAIL' end || E' C10 C reading as giftee sees only the B-C thread, which is empty, and is not told B\'s codename\n';
  j := public.chat_get(tc, 'santa');
  rep := rep || case when json_array_length(j->'messages') = 0 and (j->>'with') = 'zz-chat-A' then 'PASS' else 'FAIL' end || E' C11 C reading as Santa sees only the C-A thread, which is empty\n';
  rep := rep || case when public.chat_get(ta, 'giftee')::text not like '%hello giftee%' and public.chat_get(tc, 'santa')::text not like '%hello giftee%' and public.chat_get(tc, 'giftee')::text not like '%hello giftee%' then 'PASS' else 'FAIL' end || E' C12 nobody outside the A-B pair can read the A-B messages\n';

  -- ---------------------------------------------------------------- limits
  r := t.try(format($q$select public.chat_send(%L, 'santa', '   ')$q$, ta));
  rep := rep || case when r like '%23514%' then 'PASS' else 'FAIL' end || ' C13 a blank message is refused (' || left(r, 60) || E')\n';
  r := t.try(format($q$select public.chat_send(%L, 'santa', %L)$q$, ta, repeat('x', 501)));
  rep := rep || case when r like '%23514%' then 'PASS' else 'FAIL' end || ' C14 a message over 500 characters is refused (' || left(r, 60) || E')\n';
  r := t.try(format($q$select public.chat_send(%L, 'santa', %L)$q$, ta, repeat('x', 500)));
  rep := rep || case when r = 'OK' then 'PASS' else 'FAIL' end || ' C15 exactly 500 characters is accepted (' || r || E')\n';
  -- 3 messages sent so far by A on this thread (hello, 500-x ... plus nothing blocked). Fill up to 20, then the 21st must be refused.
  n := t.val(format($q$select count(*) from public.chat_messages where giver_id = %L and from_giver$q$, pa))::int;
  for i in n + 1 .. 20 loop perform public.chat_send(ta, 'santa', 'spam ' || i); end loop;
  r := t.try(format($q$select public.chat_send(%L, 'santa', 'one too many')$q$, ta));
  rep := rep || case when r like '%slow_down%' then 'PASS' else 'FAIL' end || ' C16 the 21st message within a minute is refused (' || r || E')\n';
  r := t.try(format($q$select public.chat_send(%L, 'giftee', 'the giftee has their own allowance')$q$, tb));
  rep := rep || case when r = 'OK' then 'PASS' else 'FAIL' end || ' C17 the limit is per side, so the giftee can still reply (' || r || E')\n';

  -- ---------------------------------------------------------------- unread markers in get_state
  j := public.get_state(tb);
  rep := rep || case when ((j->'chat'->>'giftee')::bigint) is not null and (j->'chat'->>'santa') is null then 'PASS' else 'FAIL' end || E' C18 B\'s state marks new messages from B\'s Santa and none from B\'s giftee\n';
  j := public.get_state(ta);
  rep := rep || case when ((j->'chat'->>'santa')::bigint) is not null and (j->'chat'->>'giftee') is null then 'PASS' else 'FAIL' end || E' C19 A\'s state marks new messages from A\'s giftee and none from A\'s Santa\n';
  j := public.get_state(tc);
  rep := rep || case when (j->'chat'->>'santa') is null and (j->'chat'->>'giftee') is null then 'PASS' else 'FAIL' end || E' C20 C has no new messages in either thread\n';
  rep := rep || case when public.get_state(tb)::text not like '%hello giftee%' then 'PASS' else 'FAIL' end || E' C21 get_state carries only message ids, never message text\n';

  -- ---------------------------------------------------------------- the tables are locked
  r := t.try('select * from public.chat_messages');
  rep := rep || case when r like '%permission denied%' then 'PASS' else 'FAIL' end || ' C22 anonymous visitors cannot read the chat table (' || left(r, 50) || E')\n';
  perform t.as_user(ua);
  r := t.try('select * from public.chat_messages');
  rep := rep || case when r like '%permission denied%' then 'PASS' else 'FAIL' end || ' C23 signed-in users cannot read the chat table directly either (' || left(r, 50) || E')\n';
  r := t.try(format($q$select public.chat_thread(%L, 'santa')$q$, ta));
  rep := rep || case when r like '%permission denied%' then 'PASS' else 'FAIL' end || ' C24 the internal chat_thread helper cannot be called from outside (' || left(r, 50) || E')\n';
  rep := rep || case when t.val($q$select count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'admin\_%' and pg_get_functiondef(p.oid) ilike '%chat_messages%'$q$) = '0' then 'PASS' else 'FAIL' end || E' C25 no organizer function can read or write chat messages\n';

  -- ---------------------------------------------------------------- Google-required mode
  perform t.as_pg();
  update public.players set user_id = ua where id = pa;
  update public.game_config set require_google = true where id = 1;
  perform t.as_anon();
  r := t.try(format($q$select public.chat_get(%L, 'santa')$q$, ta));
  rep := rep || case when r like '%not_joined%' then 'PASS' else 'FAIL' end || ' C26 with Google required, a device token alone cannot read chat (' || r || E')\n';
  perform t.as_user(ua);
  r := t.try(format($q$select public.chat_get(%L, 'santa')$q$, gen_random_uuid()));
  rep := rep || case when r = 'OK' then 'PASS' else 'FAIL' end || ' C27 with Google required, the signed-in account reads its chat from any device (' || r || E')\n';

  -- ---------------------------------------------------------------- redo deletes chats
  perform t.as_pg();
  update public.game_config set require_google = false where id = 1;
  select count(*) into n from public.chat_messages where giver_id = pa;
  rep := rep || case when n > 0 then 'PASS' else 'FAIL' end || ' C28 there are messages before the redo (' || n || E')\n';
  perform public.admin_redo(org);
  rep := rep || case when t.val($q$select count(*)::text from public.chat_messages$q$) = '0' then 'PASS' else 'FAIL' end || E' C29 redoing the draw deletes every chat message\n';

  npass := (length(rep) - length(replace(rep, 'PASS ', ''))) / 5;
  nfail := (length(rep) - length(replace(rep, 'FAIL ', ''))) / 5;
  raise exception E'CHAT REPORT: % passed, % failed\n%', npass, nfail, rep;
end $$;
