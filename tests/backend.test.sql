-- Secret Santa: backend end-to-end tests (database rules, privacy, draw, sealed names, Google identity).
--
-- HOW TO RUN: paste the whole file into the Supabase SQL editor for the project and run it.
-- It creates fake users and fake players inside ONE transaction, then deliberately ends with an
-- error whose message is the test report. The error rolls everything back, so no live data is
-- touched. Read the report in the error text: lines start with PASS or FAIL.

create schema t;
grant usage on schema t to public;

-- run a statement as a role and return 'OK' or the error text
create function t.try(sql text) returns text language plpgsql as $$
begin execute sql; return 'OK'; exception when others then return coalesce(nullif(sqlerrm, ''), sqlstate) || ' [' || sqlstate || ']'; end $$;
-- run a query returning one value and give it back as text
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
  org text;
  u1 uuid := gen_random_uuid(); u2 uuid := gen_random_uuid(); u3 uuid := gen_random_uuid(); u4 uuid := gen_random_uuid();
  k1 uuid := gen_random_uuid(); k2 uuid := gen_random_uuid(); k3 uuid := gen_random_uuid(); k4 uuid := gen_random_uuid(); k5 uuid := gen_random_uuid(); k6 uuid := gen_random_uuid(); k7 uuid := gen_random_uuid();
  r text; j json; n int; da1 text; cyc_start uuid; cyc_cur uuid; cyc_steps int;
  ten jsonb := '[{"t":"1"},{"t":"2"},{"t":"3"},{"t":"4"},{"t":"5"},{"t":"6"},{"t":"7"},{"t":"8"},{"t":"9"},{"t":"10"}]'::jsonb;
begin
  select organizer_key into org from public.game_config where id = 1;
  insert into auth.users (id, instance_id, aud, role, email) select u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'test' || i || '@example.test'
    from (values (u1, 1), (u2, 2), (u3, 3), (u4, 4)) as v(u, i);
  -- safety: this suite needs an empty game, so it refuses to run once real people have joined
  if exists (select 1 from public.players) then raise exception 'ABORTED: the game already has players. Run this suite on an empty copy of the database.'; end if;
  update public.game_config set drawn = false, drawn_at = null, reveal_on = null, revealed_at = null, require_google = false, gift_by = '2027-01-15', join_until = '2026-12-22' where id = 1;

  ------------------------------------------------------------------ joining (open mode)
  perform t.as_anon();
  r := t.try(format($q$select public.join_game(%L, 'Pixel Pup', 'Real One', 1, 2)$q$, k1));
  rep := rep || case when r = 'OK' then 'PASS' else 'FAIL' end || ' B01 anonymous join works while Google is not required (' || r || E')\n';
  r := t.try(format($q$select public.join_game(%L, '  pixel   PUP ', 'Real Two', 1, 2)$q$, k2));
  rep := rep || case when r like '%23505%' then 'PASS' else 'FAIL' end || ' B02 duplicate codename rejected ignoring case and spaces (' || r || E')\n';
  r := t.try(format($q$select public.join_game(%L, 'Real Two', 'real  two', 1, 2)$q$, k2));
  rep := rep || case when r like '%codename_is_real_name%' then 'PASS' else 'FAIL' end || ' B03 codename equal to real name rejected (' || r || E')\n';
  r := t.try(format($q$select public.join_game(%L, '   ', 'Real Two', 1, 2)$q$, k2));
  rep := rep || case when r <> 'OK' then 'PASS' else 'FAIL' end || ' B04 blank codename rejected (' || r || E')\n';
  r := t.try(format($q$select public.join_game(%L, 'Name', '   ', 1, 2)$q$, k2));
  rep := rep || case when r <> 'OK' then 'PASS' else 'FAIL' end || ' B05 blank real name rejected (' || r || E')\n';
  r := t.try(format($q$select public.join_game(%L, %L, %L, 3, 4)$q$, k2, repeat('Long codename ', 40), repeat('Very long real name ', 30)));
  rep := rep || case when r = 'OK' then 'PASS' else 'FAIL' end || ' B06 very long codename (560 chars) and real name (600 chars) accepted, no length limit (' || left(r, 60) || E')\n';
  r := t.try(format($q$select public.join_game(%L, 'Another', 'Someone Else', 1, 2)$q$, k2));
  rep := rep || case when r like '%already_joined%' then 'PASS' else 'FAIL' end || ' B07 same browser cannot join twice (' || r || E')\n';

  ------------------------------------------------------------------ wishlist
  r := t.try(format($q$select public.set_wishlist(%L, %L::jsonb)$q$, k1, ten::text));
  rep := rep || case when r = 'OK' then 'PASS' else 'FAIL' end || ' B10 ten wishlist items accepted (' || r || E')\n';
  r := t.try(format($q$select public.set_wishlist(%L, %L::jsonb)$q$, k1, (ten || '[{"t":"11"}]'::jsonb)::text));
  rep := rep || case when r like '%players_wishlist_check%' then 'PASS' else 'FAIL' end || ' B11 eleventh item rejected (' || left(r, 70) || E')\n';
  r := t.try(format($q$select public.set_wishlist(%L, %L::jsonb)$q$, k1, json_build_array(json_build_object('t', repeat('x', 81)))::text));
  rep := rep || case when r like '%players_wishlist_check%' then 'PASS' else 'FAIL' end || ' B12 item text over 80 characters rejected (' || left(r, 70) || E')\n';
  r := t.try(format($q$select public.set_wishlist(%L, %L::jsonb)$q$, k1, '[{"t":""}]'));
  rep := rep || case when r like '%players_wishlist_check%' then 'PASS' else 'FAIL' end || ' B13 empty item rejected (' || left(r, 70) || E')\n';
  r := t.try(format($q$select public.set_wishlist(%L, %L::jsonb)$q$, k1, '[{"t":"a","u":"https://example.com/x"}]'));
  rep := rep || case when r like '%players_wishlist_check%' then 'PASS' else 'FAIL' end || ' B14 non-Shopee link rejected (' || left(r, 70) || E')\n';
  r := t.try(format($q$select public.set_wishlist(%L, %L::jsonb)$q$, k1, '[{"t":"a","u":"http://shopee.vn/x"}]'));
  rep := rep || case when r like '%players_wishlist_check%' then 'PASS' else 'FAIL' end || ' B15 plain http Shopee link rejected (' || left(r, 70) || E')\n';
  r := t.try(format($q$select public.set_wishlist(%L, %L::jsonb)$q$, k1, '[{"t":"a","u":"https://shopee.vn.evil.com/x"}]'));
  rep := rep || case when r like '%players_wishlist_check%' then 'PASS' else 'FAIL' end || ' B16 look-alike domain shopee.vn.evil.com rejected (' || left(r, 70) || E')\n';
  r := t.try(format($q$select public.set_wishlist(%L, %L::jsonb)$q$, k1, '[{"t":"a","u":"https://shopee.evil.com/x"}]'));
  rep := rep || case when r like '%players_wishlist_check%' then 'PASS' else 'FAIL' end || ' B16b shopee.evil.com rejected (' || left(r, 70) || E')\n';
  r := t.try(format($q$select public.set_wishlist(%L, %L::jsonb)$q$, k1, '[{"t":"a","u":"https://shopee.vn@evil.com/x"}]'));
  rep := rep || case when r like '%players_wishlist_check%' then 'PASS' else 'FAIL' end || ' B16c credentials trick shopee.vn@evil.com rejected (' || left(r, 70) || E')\n';
  r := t.try(format($q$select public.set_wishlist(%L, %L::jsonb)$q$, k1, '[{"t":"a","u":"https://evil.com/?https://shopee.vn/x"}]'));
  rep := rep || case when r like '%players_wishlist_check%' then 'PASS' else 'FAIL' end || ' B17 Shopee URL hidden in a query string rejected (' || left(r, 70) || E')\n';
  r := t.try(format($q$select public.set_wishlist(%L, %L::jsonb)$q$, k1, '[{"t":"a","u":"https://shopee.vn/product-i.1.2?sp=1"},{"t":"b","u":"https://shp.ee/abc"},{"t":"c","u":"https://s.shopee.com.my/z"},{"t":"d"}]'));
  rep := rep || case when r = 'OK' then 'PASS' else 'FAIL' end || ' B18 shopee.vn, shp.ee, regional Shopee and no-link items accepted (' || left(r, 70) || E')\n';
  r := t.try(format($q$select public.set_wishlist(%L, %L::jsonb)$q$, k1, '[{"t":"edited","u":"https://shopee.vn/new"}]'));
  rep := rep || case when r = 'OK' and t.val(format($q$select (wishlist->0->>'t') from public.players where token = %L$q$, k1)) = 'edited' then 'PASS' else 'FAIL' end || ' B19 editing replaces the list (' || r || E')\n';
  r := t.try(format($q$select public.set_wishlist(%L, '[]')$q$, gen_random_uuid()));
  rep := rep || case when r like '%not_joined%' then 'PASS' else 'FAIL' end || ' B20 stranger cannot set a wishlist (' || r || E')\n';

  ------------------------------------------------------------------ privacy
  perform t.as_anon();
  j := public.get_state(k1);
  rep := rep || case when j::text not like '%Very long real name%' and j::text not like '%Real Three%' then 'PASS' else 'FAIL' end || E' B21 get_state never contains another player\'s real name\n';
  rep := rep || case when (j->>'me_real_name') = 'Real One' then 'PASS' else 'FAIL' end || E' B22 a player sees only their own real name\n';
  rep := rep || case when j::text not like '%' || k2::text || '%' then 'PASS' else 'FAIL' end || E' B23 get_state never leaks other players tokens\n';
  r := t.try('select * from public.players');
  rep := rep || case when r like '%permission denied%' then 'PASS' else 'FAIL' end || ' B24 anonymous visitors cannot read the players table (' || left(r, 50) || E')\n';
  r := t.try('select organizer_key from public.game_config');
  rep := rep || case when r like '%permission denied%' then 'PASS' else 'FAIL' end || ' B25 anonymous visitors cannot read the organizer key (' || left(r, 50) || E')\n';
  r := t.try('select * from public.assignments');
  rep := rep || case when r like '%permission denied%' then 'PASS' else 'FAIL' end || ' B26 anonymous visitors cannot read assignments (' || left(r, 50) || E')\n';
  r := t.try($q$update public.game_config set title = 'hacked'$q$);
  rep := rep || case when r like '%permission denied%' then 'PASS' else 'FAIL' end || ' B27 anonymous visitors cannot write the config directly (' || left(r, 50) || E')\n';

  ------------------------------------------------------------------ organizer key
  r := t.try($q$select public.admin_draw('nope')$q$);
  rep := rep || case when r like '%not_organizer%' then 'PASS' else 'FAIL' end || E' B30 draw needs the organizer key\n';
  r := t.try($q$select public.admin_reveal('nope')$q$);
  rep := rep || case when r like '%not_organizer%' then 'PASS' else 'FAIL' end || E' B31 reveal needs the organizer key\n';
  r := t.try($q$select public.admin_update_config('nope','t','b','1',null,null)$q$);
  rep := rep || case when r like '%not_organizer%' then 'PASS' else 'FAIL' end || E' B32 settings need the organizer key\n';
  r := t.try(format($q$select public.admin_remove_player('nope', %L)$q$, gen_random_uuid()));
  rep := rep || case when r like '%not_organizer%' then 'PASS' else 'FAIL' end || E' B33 removing a player needs the organizer key\n';
  r := t.try($q$select public.admin_redo('nope')$q$);
  rep := rep || case when r like '%not_organizer%' then 'PASS' else 'FAIL' end || E' B34 redo needs the organizer key\n';
  r := t.try($q$select public.admin_set_require('nope', true)$q$);
  rep := rep || case when r like '%not_organizer%' then 'PASS' else 'FAIL' end || E' B35 the Google switch needs the organizer key\n';
  rep := rep || case when t.val(format($q$select public.is_organizer(%L)$q$, org)) = 'true' and t.val($q$select public.is_organizer('wrong')$q$) = 'false' then 'PASS' else 'FAIL' end || E' B36 is_organizer accepts only the real key\n';

  ------------------------------------------------------------------ draw
  r := t.try(format($q$select public.admin_draw(%L)$q$, org));
  rep := rep || case when r like '%need_three_players%' then 'PASS' else 'FAIL' end || ' B40 draw refused with fewer than 3 players (' || r || E')\n';
  perform t.as_anon();
  perform public.join_game(k3, 'Mochi', 'Real Three', 2, 1);
  perform public.join_game(k4, 'Luna', 'Real Four', 3, 0);
  perform public.join_game(k5, 'Captain Nap', 'Real Five', 6, 4);
  perform t.as_pg();
  update public.game_config set gift_by = null where id = 1;
  perform t.as_anon();
  r := t.try(format($q$select public.admin_draw(%L)$q$, org));
  rep := rep || case when r like '%need_gift_date%' then 'PASS' else 'FAIL' end || ' B41 draw refused without a gift/event date (' || r || E')\n';
  perform t.as_pg();
  update public.game_config set gift_by = '2027-01-15' where id = 1;
  perform t.as_anon();
  r := t.try(format($q$select public.admin_draw(%L)$q$, org));
  rep := rep || case when r = 'OK' then 'PASS' else 'FAIL' end || ' B42 draw succeeds with 5 players and a date (' || r || E')\n';
  perform t.as_pg();
  select count(*) into n from public.assignments;
  rep := rep || case when n = 5 then 'PASS' else 'FAIL' end || ' B43 exactly one assignment per player (' || n || E')\n';
  select count(distinct receiver_id) into n from public.assignments;
  rep := rep || case when n = 5 then 'PASS' else 'FAIL' end || ' B44 everyone receives exactly one gift (' || n || E')\n';
  select count(*) into n from public.assignments where giver_id = receiver_id;
  rep := rep || case when n = 0 then 'PASS' else 'FAIL' end || ' B45 nobody draws themselves (' || n || E')\n';
  select giver_id into cyc_start from public.assignments order by giver_id limit 1; cyc_cur := cyc_start; cyc_steps := 0;
  loop
    select receiver_id into cyc_cur from public.assignments where giver_id = cyc_cur; cyc_steps := cyc_steps + 1;
    exit when cyc_cur = cyc_start or cyc_steps > 20;
  end loop;
  rep := rep || case when cyc_steps = 5 then 'PASS' else 'FAIL' end || ' B46 the draw is one single cycle of 5 so nobody can swap in pairs (cycle length ' || cyc_steps || E')\n';
  perform t.as_anon();
  j := public.get_state(k1);
  rep := rep || case when (j->>'assign') is not null and (select count(*) from json_array_elements(j->'players')) = 5 then 'PASS' else 'FAIL' end || E' B47 a player sees their own match\n';
  rep := rep || case when j::text not like '%giver%' and j::text not like '%gifts_to%' then 'PASS' else 'FAIL' end || E' B48 get_state shows no one else\'s match\n';
  r := t.try(format($q$select public.join_game(%L, 'Latecomer', 'Late Person', 1, 1)$q$, gen_random_uuid()));
  rep := rep || case when r like '%round_started%' then 'PASS' else 'FAIL' end || ' B49 joining after the draw refused (' || r || E')\n';
  r := t.try(format($q$select public.leave_game(%L)$q$, k1));
  rep := rep || case when r like '%round_started%' then 'PASS' else 'FAIL' end || ' B50 leaving after the draw refused (' || r || E')\n';
  r := t.try(format($q$select public.admin_remove_player(%L, %L)$q$, org, t.val($q$select id::text from public.players limit 1$q$)));
  rep := rep || case when r like '%round_started%' then 'PASS' else 'FAIL' end || ' B51 removing players after the draw refused (' || r || E')\n';
  r := t.try(format($q$select public.admin_update_config(%L, 'New title', 'New blurb', '500k', '2030-01-01', '2030-02-02')$q$, org));
  rep := rep || case when r = 'OK' and t.val($q$select join_until::text || ' ' || gift_by::text || ' ' || title from public.game_config$q$) = '2026-12-22 2027-01-15 New title' then 'PASS' else 'FAIL' end || E' B52 after the draw the title can change but the dates stay locked\n';
  rep := rep || case when t.val($q$select reveal_on::text from public.game_config$q$) = '2027-01-15' then 'PASS' else 'FAIL' end || E' B53 the seal date was fixed to the gift date at the draw\n';
  r := t.try(format($q$select public.admin_draw(%L)$q$, org));
  rep := rep || case when r like '%round_started%' then 'PASS' else 'FAIL' end || ' B54 drawing again while names are already drawn is refused (' || r || E')\n';
  rep := rep || case when (public.get_state(k1)->'config'->>'drawn_at') is not null then 'PASS' else 'FAIL' end || E' B55 the page can see when the round was drawn (drawn_at)\n';
  da1 := t.val($q$select drawn_at::text from public.game_config$q$);

  ------------------------------------------------------------------ sealed real names
  r := t.try(format($q$select public.admin_reveal(%L)$q$, org));
  rep := rep || case when r like '%still_sealed%' then 'PASS' else 'FAIL' end || ' B60 names stay sealed before the event date (' || r || E')\n';
  rep := rep || case when t.val($q$select revealed_at is null from public.game_config$q$) = 'true' then 'PASS' else 'FAIL' end || E' B61 a refused attempt does not mark the list as opened\n';
  -- try to cheat: redo the draw and draw again to move the date
  perform public.admin_redo(org);
  perform public.admin_update_config(org, 'T', 'B', '1', '2026-12-22', '2026-12-01');
  perform public.admin_draw(org);
  rep := rep || case when t.val($q$select reveal_on::text from public.game_config$q$) = '2027-01-15' then 'PASS' else 'FAIL' end || E' B62 redo plus a new earlier date cannot move the seal date\n';
  rep := rep || case when t.val($q$select drawn_at::text from public.game_config$q$) > da1 then 'PASS' else 'FAIL' end || E' B62b a new draw after a redo gets a newer drawn_at, so open pages notice the new round\n';
  r := t.try(format($q$select public.admin_reveal(%L)$q$, org));
  rep := rep || case when r like '%still_sealed%' then 'PASS' else 'FAIL' end || E' B63 still sealed after that cheating attempt\n';
  -- event day arrives
  perform t.as_pg();
  update public.game_config set reveal_on = (now() at time zone 'Asia/Ho_Chi_Minh')::date where id = 1;
  perform t.as_anon();
  j := public.admin_reveal(org);
  rep := rep || case when json_array_length(j) = 5 and j::text like '%Real One%' and j::text like '%gifts_to%' then 'PASS' else 'FAIL' end || E' B64 on the event date the organizer gets 5 names with who gifts to whom\n';
  rep := rep || case when t.val($q$select revealed_at is not null from public.game_config$q$) = 'true' then 'PASS' else 'FAIL' end || E' B65 opening the list is recorded\n';
  rep := rep || case when (public.get_state(k1)->'config'->>'revealed_at') is not null then 'PASS' else 'FAIL' end || E' B66 players can see that the list was opened\n';

  ------------------------------------------------------------------ redo and before-draw management
  perform public.admin_redo(org);
  rep := rep || case when t.val($q$select count(*)::text from public.assignments$q$) = '0' and t.val($q$select drawn::text from public.game_config$q$) = 'false' then 'PASS' else 'FAIL' end || E' B70 redo clears every match and reopens joining\n';
  r := t.try(format($q$select public.admin_remove_player(%L, %L)$q$, org, t.val($q$select id::text from public.players where codename = 'Luna'$q$)));
  rep := rep || case when r = 'OK' and t.val($q$select count(*)::text from public.players$q$) = '4' then 'PASS' else 'FAIL' end || ' B71 organizer can remove a player before the draw (' || r || E')\n';
  r := t.try(format($q$select public.leave_game(%L)$q$, k3));
  rep := rep || case when r = 'OK' and t.val($q$select count(*)::text from public.players$q$) = '3' then 'PASS' else 'FAIL' end || ' B72 a player can leave before the draw (' || r || E')\n';
  r := t.try(format($q$select public.update_profile(%L, 'Pixel Pup 2', 'Real One', 5, 5)$q$, k1));
  rep := rep || case when r = 'OK' and t.val(format($q$select codename from public.players where token = %L$q$, k1)) = 'Pixel Pup 2' then 'PASS' else 'FAIL' end || ' B73 a player can edit their profile (' || r || E')\n';
  r := t.try(format($q$select public.update_profile(%L, 'Captain Nap', 'Real One', 5, 5)$q$, k1));
  rep := rep || case when r like '%23505%' then 'PASS' else 'FAIL' end || ' B74 editing into someone elses codename rejected (' || left(r, 40) || E')\n';
  r := t.try(format($q$select public.update_profile(%L, 'Real One', 'real one', 5, 5)$q$, k1));
  rep := rep || case when r like '%codename_is_real_name%' then 'PASS' else 'FAIL' end || E' B75 editing the codename to the real name rejected\n';

  ------------------------------------------------------------------ Google sign-in required
  perform t.as_pg();
  update public.game_config set drawn = false, reveal_on = null, revealed_at = null where id = 1;
  perform public.admin_set_require(org, true);
  perform t.as_anon();
  j := public.get_state(k1);
  rep := rep || case when json_array_length(j->'players') = 0 and (j->'config'->>'require_google') = 'true' then 'PASS' else 'FAIL' end || E' B80 signed-out visitors see no players when Google is required\n';
  r := t.try(format($q$select public.join_game(%L, 'Sneaky', 'Some One', 0, 0)$q$, gen_random_uuid()));
  rep := rep || case when r like '%sign_in_required%' then 'PASS' else 'FAIL' end || ' B81 joining without Google refused when required (' || r || E')\n';
  perform t.as_user(u1);
  r := t.try(format($q$select public.join_game(%L, 'Google One', 'Real G1', 1, 1)$q$, k6));
  rep := rep || case when r = 'OK' then 'PASS' else 'FAIL' end || ' B82 a signed-in Google user can join (' || r || E')\n';
  rep := rep || case when t.val($q$select (user_id is not null)::text from public.players where codename = 'Google One'$q$) = 'true' then 'PASS' else 'FAIL' end || E' B83 the player is linked to the Google account\n';
  j := public.get_state(gen_random_uuid());
  rep := rep || case when (j->>'me') is not null and (j->>'me_real_name') = 'Real G1' then 'PASS' else 'FAIL' end || E' B84 a brand-new device with the same Google account finds the same player\n';
  r := t.try(format($q$select public.set_wishlist(%L, '[{"t":"From phone"}]')$q$, gen_random_uuid()));
  rep := rep || case when r = 'OK' and t.val(format($q$select wishlist->0->>'t' from public.players where codename = 'Google One'$q$)) = 'From phone' then 'PASS' else 'FAIL' end || ' B85 editing the wishlist from another device works (' || r || E')\n';
  r := t.try(format($q$select public.join_game(%L, 'Google Dup', 'Real G1', 1, 1)$q$, gen_random_uuid()));
  rep := rep || case when r like '%already_joined%' then 'PASS' else 'FAIL' end || ' B86 one Google account cannot create a second player (' || r || E')\n';
  perform t.as_user(u2);
  perform public.join_game(gen_random_uuid(), 'Google Two', 'Real G2', 2, 2);
  j := public.get_state(k1);
  rep := rep || case when (j->>'me') is null or (j->>'me') <> t.val($q$select id::text from public.players where codename = 'Google One'$q$) then 'PASS' else 'FAIL' end || E' B87 a leaked device token cannot be used by a different Google account\n';
  rep := rep || case when public.link_google(gen_random_uuid()) is not null then 'PASS' else 'FAIL' end || E' B88 link_google tolerates a token with no player\n';
  perform t.as_anon();
  r := t.try($q$select public.link_google(gen_random_uuid())$q$);
  rep := rep || case when r like '%not_signed_in%' then 'PASS' else 'FAIL' end || ' B89 link_google refuses anonymous callers (' || r || E')\n';
  -- a player who joined before Google was required can claim their entry by signing in on the same device
  perform t.as_pg();
  update public.game_config set require_google = false where id = 1;
  perform t.as_anon();
  perform public.join_game(k7, 'Early Bird', 'Real Early', 4, 4);
  perform t.as_pg();
  update public.game_config set require_google = true where id = 1;
  perform t.as_user(u3);
  perform public.link_google(k7);
  j := public.get_state(gen_random_uuid());
  rep := rep || case when (j->>'me') = t.val($q$select id::text from public.players where codename = 'Early Bird'$q$) then 'PASS' else 'FAIL' end || E' B90 an early anonymous player keeps their entry by signing in on their device\n';
  perform t.as_anon();
  rep := rep || case when t.val(format($q$select (public.get_state(%L)->>'me') is null$q$, k7)) = 'true' then 'PASS' else 'FAIL' end || E' B91 the old anonymous token stops working once Google is required\n';
  perform t.as_pg();
  perform public.admin_set_require(org, false);
  rep := rep || case when t.val($q$select require_google::text from public.game_config$q$) = 'false' then 'PASS' else 'FAIL' end || E' B92 organizer can switch the Google requirement off\n';

  npass := (length(rep) - length(replace(rep, 'PASS ', ''))) / 5;
  nfail := (length(rep) - length(replace(rep, 'FAIL ', ''))) / 5;
  raise exception E'REPORT: % passed, % failed\n%', npass, nfail, rep;
end $$;
