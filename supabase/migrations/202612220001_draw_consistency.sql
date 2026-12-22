-- Run on an existing Secret Santa database. The full schema already includes this fix.
begin;

create or replace function public.get_state(p_token uuid) returns json
language plpgsql stable security definer set search_path = public as $$
declare me uuid; res json; cfg json; locked boolean;
begin
  select json_build_object('title', title, 'blurb', blurb, 'budget', budget, 'join_until', join_until, 'gift_by', gift_by, 'drawn', drawn, 'drawn_at', drawn_at, 'reveal_on', reveal_on, 'revealed_at', revealed_at, 'require_google', require_google),
         (require_google and auth.uid() is null)
    into cfg, locked from public.game_config where id = 1;
  if locked then
    return json_build_object('config', cfg, 'players', '[]'::json, 'me', null, 'me_real_name', null, 'assign', null);
  end if;
  me := public.me_id(p_token);
  select json_build_object(
    'config', cfg,
    'players', coalesce((select json_agg(json_build_object('id', id, 'codename', codename, 'sprite', sprite, 'color', color, 'wishlist', wishlist, 'joined_at', joined_at) order by joined_at) from public.players), '[]'::json),
    'me', me,
    'me_real_name', (select real_name from public.players where id = me),
    'assign', (select receiver_id from public.assignments where giver_id = me)
  ) into res;
  return res;
end $$;

create or replace function public.join_game(p_token uuid, p_codename text, p_real_name text, p_sprite int, p_color int) returns uuid
language plpgsql security definer set search_path = public as $$
declare new_id uuid; code text := btrim(regexp_replace(p_codename, '\s+', ' ', 'g')); real text := btrim(regexp_replace(p_real_name, '\s+', ' ', 'g'));
begin
  -- Serialize roster changes with the draw on the single config row.
  perform 1 from public.game_config where id = 1 for update;
  if (select require_google from public.game_config where id = 1) and auth.uid() is null then raise exception 'sign_in_required'; end if;
  if (select drawn from public.game_config where id = 1) then raise exception 'round_started'; end if;
  if public.me_id(p_token) is not null then raise exception 'already_joined'; end if;
  if lower(regexp_replace(code, '\s', '', 'g')) = lower(regexp_replace(real, '\s', '', 'g')) then raise exception 'codename_is_real_name'; end if;
  insert into public.players (token, codename, real_name, sprite, color, user_id)
  values (p_token, code, real, p_sprite, p_color, auth.uid()) returning id into new_id;
  return new_id;
end $$;

create or replace function public.leave_game(p_token uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if (select drawn from public.game_config where id = 1 for update) then raise exception 'round_started'; end if;
  delete from public.players where id = public.me_id(p_token);
end $$;

create or replace function public.admin_update_config(p_key text, p_title text, p_blurb text, p_budget text, p_join date, p_gift date) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_organizer(p_key) then raise exception 'not_organizer'; end if;
  if (select drawn from public.game_config where id = 1 for update) then
    update public.game_config set title = p_title, blurb = p_blurb, budget = p_budget where id = 1;   -- dates are locked after the draw
  else
    update public.game_config set title = p_title, blurb = p_blurb, budget = p_budget, join_until = p_join, gift_by = p_gift where id = 1;
  end if;
end $$;

create or replace function public.admin_remove_player(p_key text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_organizer(p_key) then raise exception 'not_organizer'; end if;
  if (select drawn from public.game_config where id = 1 for update) then raise exception 'round_started'; end if;
  delete from public.players where id = p_id;
end $$;

create or replace function public.admin_draw(p_key text) returns int
language plpgsql security definer set search_path = public as $$
declare ids uuid[]; n int; i int;
begin
  if not public.is_organizer(p_key) then raise exception 'not_organizer'; end if;
  if (select drawn from public.game_config where id = 1 for update) then raise exception 'round_started'; end if;
  if (select gift_by from public.game_config where id = 1) is null then raise exception 'need_gift_date'; end if;
  select array_agg(id order by gen_random_uuid()) into ids from public.players;
  n := coalesce(array_length(ids, 1), 0);
  if n < 3 then raise exception 'need_three_players'; end if;
  delete from public.assignments where true;
  for i in 1..n loop
    insert into public.assignments (giver_id, receiver_id) values (ids[i], ids[(i % n) + 1]);
  end loop;
  -- the seal date is fixed at the first draw and never moves afterwards
  update public.game_config set drawn = true, drawn_at = clock_timestamp(), reveal_on = coalesce(reveal_on, gift_by) where id = 1;
  return n;
end $$;

create or replace function public.admin_redo(p_key text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_organizer(p_key) then raise exception 'not_organizer'; end if;
  perform 1 from public.game_config where id = 1 for update;
  delete from public.assignments where true;
  update public.game_config set drawn = false, drawn_at = null where id = 1;
end $$;

commit;
