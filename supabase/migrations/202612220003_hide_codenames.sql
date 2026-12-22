-- Hide other players' codenames. Only the organizer sees the full list.
-- Run on an existing Secret Santa database. The full schema.sql already includes this.
--
-- Before: get_state sent every player's codename, buddy and wishlist to every browser.
-- Now:    get_state sends only the caller's own entry and, after the draw, their giftee's entry
--         (the mission card needs it), plus the total number of players.
--         Codenames of the Santa and giftee in a chat still come from chat_get.
--         The organizer gets the full list from the new admin_players(key) function.

create or replace function public.get_state(p_token uuid) returns json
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

-- The organizer's player list: id, codename, buddy, colour, join time. No real names, tokens, wishlists or matches.
create function public.admin_players(p_key text) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_organizer(p_key) then raise exception 'not_organizer'; end if;
  return coalesce((select json_agg(json_build_object('id', id, 'codename', codename, 'sprite', sprite, 'color', color, 'joined_at', joined_at) order by joined_at) from public.players), '[]'::json);
end $$;
revoke all on function public.admin_players(text) from public;
grant execute on function public.admin_players(text) to anon, authenticated;
