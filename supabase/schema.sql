-- Secret Santa: complete database schema for Supabase (PostgreSQL 15+).
--
-- Run this whole file once in the Supabase SQL editor of a NEW, EMPTY project.
-- It was exported from the running project, so it matches what the app expects.
--
-- Design in one paragraph: the three tables are locked (row level security on, no policies,
-- no grants to anon or authenticated). The browser can only call the functions at the bottom,
-- which are SECURITY DEFINER and enforce every rule themselves. Players are identified either
-- by a private token kept in their browser or, when Google sign-in is required, by their
-- Supabase auth user. Organizer actions need the organizer key stored in game_config.

-- ---------------------------------------------------------------- settings (one row)
create table public.game_config (
  id int primary key default 1 check (id = 1),
  title text not null default 'Secret Santa Arcade' check (char_length(title) between 1 and 80),
  blurb text not null default 'Ho ho ho! Pick a secret codename, build your wishlist, and wait for the big draw. Keep it secret, keep it fun.' check (char_length(blurb) <= 240),
  budget text not null default '$15' check (char_length(budget) <= 24),
  join_until date,
  gift_by date,                                   -- the event day; also the day the sealed real names unlock
  drawn boolean not null default false,
  drawn_at timestamptz,
  reveal_on date,                                 -- fixed to gift_by at the first draw, never moves afterwards
  revealed_at timestamptz,                        -- set when the organizer opens the sealed real names
  require_google boolean not null default false,
  organizer_key text not null default replace(gen_random_uuid()::text, '-', '')
);
insert into public.game_config (id) values (1);

-- ---------------------------------------------------------------- validation helpers
-- Only real Shopee addresses (https, fixed list of domains, short links). Used by the wishlist check.
create function public.shopee_url_ok(u text) returns boolean
language sql immutable set search_path = public as $$
  select char_length(u) <= 300 and u ~* '^https://([a-z0-9-]+\.)*(shopee\.(vn|sg|ph|tw|id|th|my|br|mx|cl|pl|es|fr|in|co\.id|co\.th|com|com\.vn|com\.my|com\.sg|com\.ph|com\.tw|com\.br|com\.mx|com\.co)|shp\.ee|shope\.ee)(/|\?|$)'
$$;

-- A wishlist is a JSON array of at most 10 items: {"t": "text 1-80 chars", "u": optional Shopee link}.
create function public.wishlist_ok(w jsonb) returns boolean
language sql immutable set search_path = public as $$
  select case when jsonb_typeof(w) = 'array' then
    jsonb_array_length(w) <= 10 and not exists (
      select 1 from jsonb_array_elements(w) e
      where jsonb_typeof(e) <> 'object'
         or char_length(coalesce(e ->> 't', '')) not between 1 and 80
         or (e ->> 'u' is not null and not public.shopee_url_ok(e ->> 'u'))
    )
  else false end
$$;

-- ---------------------------------------------------------------- players and matches
create table public.players (
  id uuid primary key default gen_random_uuid(),
  token uuid not null unique,                     -- private per-browser identity (anonymous mode)
  user_id uuid references auth.users (id) on delete set null,   -- Google identity, when linked
  codename text not null check (char_length(btrim(codename)) >= 1),
  real_name text not null check (char_length(btrim(real_name)) >= 1),   -- sealed: never returned to other players
  sprite int not null default 0 check (sprite between 0 and 20),
  color int not null default 0 check (color between 0 and 20),
  wishlist jsonb not null default '[]'::jsonb check (public.wishlist_ok(wishlist)),
  joined_at timestamptz not null default now()
);
create unique index players_codename_unique on public.players (lower(regexp_replace(codename, '\s+', '', 'g')));
create unique index players_user_id_unique on public.players (user_id) where user_id is not null;

create table public.assignments (
  giver_id uuid primary key references public.players (id) on delete cascade,
  receiver_id uuid not null references public.players (id) on delete cascade
);

-- Lock the tables: row level security on, no policies, and no direct privileges for the API roles.
alter table public.game_config enable row level security;
alter table public.players enable row level security;
alter table public.assignments enable row level security;
revoke all on public.game_config, public.players, public.assignments from anon, authenticated;

-- Private chat between a Santa and their giftee (one thread per assignment). Locked like the other tables.
create table public.chat_messages (
  id bigint generated always as identity primary key,
  giver_id uuid not null references public.assignments (giver_id) on delete cascade,
  from_giver boolean not null,
  body text not null check (char_length(btrim(body)) between 1 and 500),
  created_at timestamptz not null default now()
);
create index chat_messages_thread_idx on public.chat_messages (giver_id, id);
alter table public.chat_messages enable row level security;
revoke all on public.chat_messages from anon, authenticated;

-- ---------------------------------------------------------------- identity
-- Which player is calling? By device token, or by Google account. When Google is required the token is ignored.
create function public.me_id(p_token uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select id from public.players
  where (not (select require_google from public.game_config where id = 1) and token = p_token)
     or (auth.uid() is not null and user_id = auth.uid())
  order by (auth.uid() is not null and user_id = auth.uid()) desc
  limit 1
$$;

create function public.is_organizer(p_key text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.game_config where id = 1 and organizer_key = p_key)
$$;

-- ---------------------------------------------------------------- player-facing functions
-- Everything a page needs in one call. Never includes tokens, other players' real names or other players' matches.
create function public.get_state(p_token uuid) returns json
language plpgsql stable security definer set search_path = public as $$
declare me uuid; res json; cfg json; locked boolean;
begin
  select json_build_object('title', title, 'blurb', blurb, 'budget', budget, 'join_until', join_until, 'gift_by', gift_by, 'drawn', drawn, 'drawn_at', drawn_at, 'reveal_on', reveal_on, 'revealed_at', revealed_at, 'require_google', require_google),
         (require_google and auth.uid() is null)
    into cfg, locked from public.game_config where id = 1;
  if locked then
    return json_build_object('config', cfg, 'players', '[]'::json, 'player_count', null, 'me', null, 'me_real_name', null, 'assign', null, 'chat', null);
  end if;
  me := public.me_id(p_token);
  select json_build_object(
    'config', cfg,
    'players', coalesce((
      select json_agg(json_build_object('id', p.id, 'codename', p.codename, 'sprite', p.sprite, 'color', p.color, 'wishlist', p.wishlist, 'joined_at', p.joined_at) order by p.joined_at)
      from public.players p
      where p.id = me or p.id = (select a.receiver_id from public.assignments a where a.giver_id = me)
    ), '[]'::json),
    'player_count', (select count(*) from public.players),
    'me', me,
    'me_real_name', (select real_name from public.players where id = me),
    'assign', (select receiver_id from public.assignments where giver_id = me),
    'chat', json_build_object(
      'santa',  (select max(m.id) from public.chat_messages m where m.giver_id = me and not m.from_giver),
      'giftee', (select max(m.id) from public.chat_messages m join public.assignments a on a.giver_id = m.giver_id where a.receiver_id = me and m.from_giver)
    )
  ) into res;
  return res;
end $$;

-- The organizer's player list: codename, buddy, colour, join time. No real names, tokens, wishlists or matches.
create function public.admin_players(p_key text) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_organizer(p_key) then raise exception 'not_organizer'; end if;
  return coalesce((select json_agg(json_build_object('id', id, 'codename', codename, 'sprite', sprite, 'color', color, 'joined_at', joined_at) order by joined_at) from public.players), '[]'::json);
end $$;
revoke all on function public.admin_players(text) from public;
grant execute on function public.admin_players(text) to anon, authenticated;

create function public.join_game(p_token uuid, p_codename text, p_real_name text, p_sprite int, p_color int) returns uuid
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

create function public.update_profile(p_token uuid, p_codename text, p_real_name text, p_sprite int, p_color int) returns void
language plpgsql security definer set search_path = public as $$
declare code text := btrim(regexp_replace(p_codename, '\s+', ' ', 'g')); real text := btrim(regexp_replace(p_real_name, '\s+', ' ', 'g'));
begin
  if lower(regexp_replace(code, '\s', '', 'g')) = lower(regexp_replace(real, '\s', '', 'g')) then raise exception 'codename_is_real_name'; end if;
  update public.players set codename = code, real_name = real, sprite = p_sprite, color = p_color where id = public.me_id(p_token);
  if not found then raise exception 'not_joined'; end if;
end $$;

create function public.set_wishlist(p_token uuid, p_list jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.players set wishlist = p_list where id = public.me_id(p_token);
  if not found then raise exception 'not_joined'; end if;
end $$;

create function public.leave_game(p_token uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if (select drawn from public.game_config where id = 1 for update) then raise exception 'round_started'; end if;
  delete from public.players where id = public.me_id(p_token);
end $$;

-- Links an anonymous player to the Google account that just signed in (so they can use any device).
create function public.link_google(p_token uuid) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  if exists (select 1 from public.players where user_id = auth.uid()) then return true; end if;
  update public.players set user_id = auth.uid() where token = p_token and user_id is null;
  return found;
end $$;

-- ---------------------------------------------------------------- chat (Santa and giftee)
-- Internal: which thread does the caller mean? p_as = 'santa' (I am the giver) or 'giftee' (I am the receiver).
create function public.chat_thread(p_token uuid, p_as text) returns uuid
language plpgsql stable security definer set search_path = public as $$
declare me uuid; t uuid;
begin
  me := public.me_id(p_token);
  if me is null then raise exception 'not_joined'; end if;
  if p_as = 'santa' then
    select giver_id into t from public.assignments where giver_id = me;
  elsif p_as = 'giftee' then
    select giver_id into t from public.assignments where receiver_id = me;
  else
    raise exception 'bad_thread';
  end if;
  if t is null then raise exception 'no_match'; end if;
  return t;
end $$;
revoke all on function public.chat_thread(uuid, text) from public, anon, authenticated;

-- Messages in my thread newer than p_after (the latest 100 if there are more). 'mine' says who wrote it.
-- 'with' is the codename of the other person in the thread.
create function public.chat_get(p_token uuid, p_as text, p_after bigint default 0) returns json
language plpgsql stable security definer set search_path = public as $$
declare t uuid := public.chat_thread(p_token, p_as); mine_is_giver boolean := (p_as = 'santa'); res json;
begin
  select coalesce(json_agg(json_build_object('id', m.id, 'mine', (m.from_giver = mine_is_giver), 'body', m.body, 'at', m.created_at) order by m.id), '[]'::json)
    into res
  from (select * from public.chat_messages where giver_id = t and id > coalesce(p_after, 0) order by id desc limit 100) m;
  return json_build_object(
    'messages', res,
    'with', case when p_as = 'santa'
                 then (select p.codename from public.players p join public.assignments a on a.receiver_id = p.id where a.giver_id = t)
                 else (select p.codename from public.players p where p.id = t) end
  );
end $$;

-- Send a message (1 to 500 characters after trimming, at most 20 per minute per side).
create function public.chat_send(p_token uuid, p_as text, p_body text) returns json
language plpgsql security definer set search_path = public as $$
declare t uuid := public.chat_thread(p_token, p_as); g boolean := (p_as = 'santa'); b text := btrim(coalesce(p_body, '')); new_id bigint; sent_at timestamptz;
begin
  if (select count(*) from public.chat_messages where giver_id = t and from_giver = g and created_at > now() - interval '1 minute') >= 20 then
    raise exception 'slow_down';
  end if;
  insert into public.chat_messages (giver_id, from_giver, body) values (t, g, b) returning id, created_at into new_id, sent_at;
  return json_build_object('id', new_id, 'mine', true, 'body', b, 'at', sent_at);

-- ---------------------------------------------------------------- organizer functions (all need the organizer key)
create function public.admin_update_config(p_key text, p_title text, p_blurb text, p_budget text, p_join date, p_gift date) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_organizer(p_key) then raise exception 'not_organizer'; end if;
  if (select drawn from public.game_config where id = 1 for update) then
    update public.game_config set title = p_title, blurb = p_blurb, budget = p_budget where id = 1;   -- dates are locked after the draw
  else
    update public.game_config set title = p_title, blurb = p_blurb, budget = p_budget, join_until = p_join, gift_by = p_gift where id = 1;
  end if;
end $$;

create function public.admin_remove_player(p_key text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_organizer(p_key) then raise exception 'not_organizer'; end if;
  if (select drawn from public.game_config where id = 1 for update) then raise exception 'round_started'; end if;
  delete from public.players where id = p_id;
end $$;

-- The draw: shuffle everyone with the database's secure random generator, then each person gifts to the next
-- person in the shuffled circle. Nobody draws themselves, and with 3+ players nobody can swap with each other.
create function public.admin_draw(p_key text) returns int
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

create function public.admin_redo(p_key text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_organizer(p_key) then raise exception 'not_organizer'; end if;
  perform 1 from public.game_config where id = 1 for update;
  delete from public.assignments where true;
  update public.game_config set drawn = false, drawn_at = null where id = 1;
end $$;

-- Sealed real names: refused until the seal date (compared in the Vietnam time zone; change it here if needed).
create function public.admin_reveal(p_key text) returns json
language plpgsql security definer set search_path = public as $$
declare unlock date; res json;
begin
  if not public.is_organizer(p_key) then raise exception 'not_organizer'; end if;
  select reveal_on into unlock from public.game_config where id = 1;
  if unlock is null or (now() at time zone 'Asia/Ho_Chi_Minh')::date < unlock then raise exception 'still_sealed'; end if;
  update public.game_config set revealed_at = coalesce(revealed_at, now()) where id = 1;
  select coalesce(json_agg(json_build_object('codename', g.codename, 'real_name', g.real_name, 'gifts_to', r.codename) order by g.codename), '[]'::json) into res
  from public.players g
  left join public.assignments a on a.giver_id = g.id
  left join public.players r on r.id = a.receiver_id;
  return res;
end $$;

create function public.admin_set_require(p_key text, p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_organizer(p_key) then raise exception 'not_organizer'; end if;
  update public.game_config set require_google = p_on where id = 1;
end $$;

-- ---------------------------------------------------------------- who may call what
revoke all on function
  public.me_id(uuid), public.is_organizer(text), public.get_state(uuid),
  public.join_game(uuid, text, text, int, int), public.update_profile(uuid, text, text, int, int),
  public.set_wishlist(uuid, jsonb), public.leave_game(uuid), public.link_google(uuid),
  public.admin_update_config(text, text, text, text, date, date), public.admin_remove_player(text, uuid),
  public.admin_draw(text), public.admin_redo(text), public.admin_reveal(text), public.admin_set_require(text, boolean)
from public;
grant execute on function
  public.me_id(uuid), public.is_organizer(text), public.get_state(uuid),
  public.join_game(uuid, text, text, int, int), public.update_profile(uuid, text, text, int, int),
  public.set_wishlist(uuid, jsonb), public.leave_game(uuid), public.link_google(uuid),
  public.admin_update_config(text, text, text, text, date, date), public.admin_remove_player(text, uuid),
  public.admin_draw(text), public.admin_redo(text), public.admin_reveal(text), public.admin_set_require(text, boolean)
to anon, authenticated;

-- chat: the two functions the page may call (chat_thread stays internal)
revoke all on function public.chat_get(uuid, text, bigint), public.chat_send(uuid, text, text) from public;
grant execute on function public.chat_get(uuid, text, bigint), public.chat_send(uuid, text, text) to anon, authenticated;
