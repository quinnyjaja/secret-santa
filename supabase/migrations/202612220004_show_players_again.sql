-- Undo 202612220003_hide_codenames: every player sees the full party list again.
-- (The page now has a Hide/Show button instead, which only changes what is displayed on that device.)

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

drop function if exists public.admin_players(text);
