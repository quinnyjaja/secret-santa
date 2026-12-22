-- Private chat between each Secret Santa (the giver) and their giftee (the receiver).
-- Run on an existing Secret Santa database. The full schema.sql already includes this.
--
-- Privacy rules built into the functions:
--   * A thread belongs to one assignment. Only the giver and the receiver of that assignment can use it.
--   * Both sides see each other's CODENAME (never a real name or any account detail), so the chat is
--     between codenames. Nothing in a thread reveals who anyone really is.
--   * The organizer has no function to read chats. (Whoever owns the database account still can.)
--   * Redoing the draw deletes the assignments, and the chat messages go with them.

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
end $$;

-- get_state now also says, per thread, the id of the newest message written by the OTHER side
-- (so the page can show a "new message" dot without polling the chat).
create or replace function public.get_state(p_token uuid) returns json
language plpgsql stable security definer set search_path = public as $$
declare me uuid; res json; cfg json; locked boolean;
begin
  select json_build_object('title', title, 'blurb', blurb, 'budget', budget, 'join_until', join_until, 'gift_by', gift_by, 'drawn', drawn, 'drawn_at', drawn_at, 'reveal_on', reveal_on, 'revealed_at', revealed_at, 'require_google', require_google),
         (require_google and auth.uid() is null)
    into cfg, locked from public.game_config where id = 1;
  if locked then
    return json_build_object('config', cfg, 'players', '[]'::json, 'me', null, 'me_real_name', null, 'assign', null, 'chat', null);
  end if;
  me := public.me_id(p_token);
  select json_build_object(
    'config', cfg,
    'players', coalesce((select json_agg(json_build_object('id', id, 'codename', codename, 'sprite', sprite, 'color', color, 'wishlist', wishlist, 'joined_at', joined_at) order by joined_at) from public.players), '[]'::json),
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

revoke all on function public.chat_get(uuid, text, bigint), public.chat_send(uuid, text, text) from public;
grant execute on function public.chat_get(uuid, text, bigint), public.chat_send(uuid, text, text) to anon, authenticated;
