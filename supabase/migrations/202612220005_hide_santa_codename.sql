-- A giftee must never learn who their Secret Santa is. chat_get used to return the Santa's codename to the giftee.

create or replace function public.chat_get(p_token uuid, p_as text, p_after bigint default 0) returns json
language plpgsql stable security definer set search_path = public as $$
declare t uuid := public.chat_thread(p_token, p_as); mine_is_giver boolean := (p_as = 'santa'); res json;
begin
  select coalesce(json_agg(json_build_object('id', m.id, 'mine', (m.from_giver = mine_is_giver), 'body', m.body, 'at', m.created_at) order by m.id), '[]'::json)
    into res
  from (select * from public.chat_messages where giver_id = t and id > coalesce(p_after, 0) order by id desc limit 100) m;
  -- 'with' is the other person's codename. A Santa learns their giftee's codename; a giftee is NEVER told who their Santa is.
  return json_build_object(
    'messages', res,
    'with', case when p_as = 'santa'
                 then (select p.codename from public.players p join public.assignments a on a.receiver_id = p.id where a.giver_id = t)
                 else null end
  );
end $$;
