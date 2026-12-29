-- 003: Eşleştirme güvenilirliği ve lobi sayaçları
-- 1) Rakip ararken sayfayı kapatan oyuncu kuyrukta "hayalet" kalıyordu ve sonraki oyuncu onunla eşleşiyordu.
--    Artık aranan oyuncu birkaç saniyede bir "buradayım" der; 20 saniyedir ses vermeyenle eşleşilmez.
-- 2) lobby_stats(): hangi masada, hangi sürede kaç oyuncu bekliyor / oynuyor.
-- Supabase > SQL Editor'a TAMAMINI yapıştırıp bir kez çalıştırın. Tekrar çalıştırmak zararsızdır.

alter table public.queue add column if not exists seen timestamptz not null default now();

create or replace function public.join_queue(p_room smallint, p_time int default 60) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  me profiles; opp record; v_fee bigint; gid uuid; w uuid; b uuid;
begin
  if auth.uid() is null then raise exception 'giriş gerekli'; end if;
  if p_time not in (15, 30, 60, 120) then raise exception 'geçersiz süre'; end if;
  select * into me from profiles where id = auth.uid() for update;
  delete from queue where seen < now() - interval '60 seconds';          -- terk edilmiş aramaları temizle
  select id into gid from games where status = 'active' and auth.uid() in (white, black) limit 1;
  if gid is not null then return gid; end if;            -- zaten oyunda
  select fee into v_fee from rooms where id = p_room;
  if v_fee is null then raise exception 'geçersiz masa'; end if;
  if me.gold < v_fee then raise exception 'yetersiz altın'; end if;

  -- bekleyen biri varsa: Elo farkı bekledikçe genişler (100 + saniye başına 10 puan)
  select q.user_id into opp from queue q join profiles p on p.id = q.user_id
   where q.user_id <> me.id and q.room = p_room and q.move_time = p_time and p.gold >= v_fee
     and q.seen > now() - interval '20 seconds'
     and abs(q.elo - me.elo) <= 100 + 10 * extract(epoch from (now() - q.since))::int
   order by q.since limit 1 for update of q skip locked;

  if found then
    delete from queue where user_id in (me.id, opp.user_id);
    update profiles set gold = gold - v_fee where id in (me.id, opp.user_id);
    if random() < 0.5 then w := me.id; b := opp.user_id; else w := opp.user_id; b := me.id; end if;
    insert into games (white, black, board, room, fee, move_time, deadline)
    values (w, b, initial_board(), p_room, v_fee, p_time, now() + make_interval(secs => p_time))
    returning id into gid;
    return gid;
  end if;

  insert into queue (user_id, elo, room, move_time, seen) values (me.id, me.elo, p_room, p_time, now())
  on conflict (user_id) do update set elo = excluded.elo, room = excluded.room,
    move_time = excluded.move_time, since = now(), seen = now();
  return null;
end $$;

create or replace function public.queue_ping() returns void
language sql security definer set search_path = public as $$
  update queue set seen = now() where user_id = auth.uid();
$$;

create or replace function public.lobby_stats()
returns table (room smallint, move_time int, waiting bigint, playing bigint)
language sql stable security definer set search_path = public as $$
  select r.id, t.mt,
    (select count(*) from queue q where q.room = r.id and q.move_time = t.mt
       and q.seen > now() - interval '20 seconds'),
    (select count(*) * 2 from games g where g.room = r.id and g.move_time = t.mt and g.status = 'active')
  from rooms r cross join (values (15), (30), (60), (120)) as t(mt)
  order by r.id, t.mt;
$$;

create or replace function public.sweep_timeouts() returns int
language plpgsql security definer set search_path = public as $$
declare g record; n int := 0;
begin
  delete from queue where seen < now() - interval '2 minutes';
  for g in select id, turn from games where status = 'active' and deadline < now() - interval '3 seconds' loop
    perform settle(g.id, case when g.turn = 1 then 'black' else 'white' end);
    n := n + 1;
  end loop;
  return n;
end $$;

revoke all on function public.queue_ping(), public.lobby_stats() from public, anon;
grant execute on function public.queue_ping(), public.lobby_stats() to authenticated;
revoke all on function public.sweep_timeouts() from public, anon, authenticated;
grant execute on function public.sweep_timeouts() to service_role;
