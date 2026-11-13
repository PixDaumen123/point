-- =====================================================================
-- POINT – Datenbank-Bauplan für Supabase (kostenloser Plan)
-- Einspielen: Supabase → SQL Editor → New query → alles einfügen → Run
--
-- Alle Spielregeln werden HIER auf dem Server durchgesetzt, nicht nur in
-- der Webseite. So kann niemand sie mit Tricks umgehen.
--
-- Zusätzlich in Supabase einstellen:
--   Authentication → Sign In / Providers → Email: "Confirm email" AN
--   Authentication → URL Configuration → Site URL = deine Netlify-Adresse
-- =====================================================================


-- ---------- Hilfsfunktionen ----------
create or replace function public.km(lat1 float8, lng1 float8, lat2 float8, lng2 float8)
returns float8 language sql immutable as $$
  select 2 * 6371 * asin(sqrt(
    power(sin(radians(lat2 - lat1) / 2), 2) +
    cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2)));
$$;

-- ---------- Profile ----------
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null check (char_length(name) between 2 and 30),
  bio text not null default '' check (char_length(bio) <= 200),
  joined date not null default current_date,
  verified boolean not null default false,      -- nur Server/Admin darf das setzen
  minor boolean not null default false,         -- 16/17 Jahre: Jugendschutz
  points int not null default 0,
  last_day date,
  streak int not null default 0,
  privacy boolean not null default false,       -- standardmäßig versteckt posten
  dm_from text not null default 'all' check (dm_from in ('all', 'friends')),
  hide_history boolean not null default false,
  avatar_url text check (avatar_url is null or avatar_url ~* '^https://'),
  cover text check (cover is null or char_length(cover) <= 300),
  links jsonb not null default '{}' check (jsonb_typeof(links) = 'object' and char_length(links::text) <= 1000),
  -- Werbefläche im Profil: {"name": "...", "text": "...", "url": "https://..."} – wird als "Anzeige" gekennzeichnet (§ 6 DDG)
  sponsor jsonb check (sponsor is null or (jsonb_typeof(sponsor) = 'object' and char_length(sponsor::text) <= 600
    and char_length(coalesce(sponsor->>'name', '')) between 2 and 40))
);

-- Beim Registrieren automatisch ein Profil anlegen. Geburtsjahr wird nur geprüft, nicht gespeichert.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  yr int := nullif(new.raw_user_meta_data->>'birth_year', '')::int;
  age int := extract(year from now())::int - coalesce(yr, 0);
begin
  if yr is null or age < 16 then
    raise exception 'Point ist erst ab 16 Jahren erlaubt.';
  end if;
  insert into public.profiles (id, name, minor, privacy, dm_from, hide_history)
  values (new.id, coalesce(nullif(trim(new.raw_user_meta_data->>'name'), ''), 'Neu'),
          age < 18, age < 18, case when age < 18 then 'friends' else 'all' end, age < 18);
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- Jugendschutz kann nicht abgeschaltet werden
create or replace function public.protect_profile() returns trigger language plpgsql as $$
begin
  if new.minor then new.privacy := true; new.dm_from := 'friends'; new.hide_history := true; end if;
  return new;
end $$;
drop trigger if exists profiles_protect on public.profiles;
create trigger profiles_protect before update on public.profiles for each row execute function public.protect_profile();

-- ---------- Punkte ----------
create table if not exists public.points_log (
  id bigserial primary key,
  uid uuid not null references public.profiles(id) on delete cascade,
  pts int not null, why text not null, key text,
  created_at timestamptz not null default now()
);
create index if not exists points_log_uid_idx on public.points_log (uid, created_at desc);

create or replace function public.add_points(p_uid uuid, p_pts int, p_why text, p_key text default null)
returns void language plpgsql security definer set search_path = public as $$
declare cap int; n int;
begin
  if p_uid is null or p_pts = 0 then return; end if;
  cap := case p_key when 'post' then 10 when 'event' then 5 when 'comment' then 20 when 'vote' then 30 when 'going' then 20 else null end;
  if cap is not null then
    select count(*) into n from points_log where uid = p_uid and key = p_key and created_at >= date_trunc('day', now());
    if n >= cap then return; end if;
  end if;
  insert into points_log (uid, pts, why, key) values (p_uid, p_pts, p_why, p_key);
  update profiles set points = greatest(0, points + p_pts) where id = p_uid;
end $$;
revoke execute on function public.add_points(uuid, int, text, text) from public, anon, authenticated;

-- Täglicher Besuch (+2, alle 7 Tage in Folge +10). Aufruf aus der Webseite: rpc('daily_visit')
create or replace function public.daily_visit() returns int
language plpgsql security definer set search_path = public as $$
declare p profiles;
begin
  select * into p from profiles where id = auth.uid();
  if not found or p.last_day = current_date then return coalesce(p.streak, 0); end if;
  update profiles set streak = case when last_day = current_date - 1 then streak + 1 else 1 end, last_day = current_date
    where id = auth.uid() returning * into p;
  perform add_points(p.id, 2, 'Täglicher Besuch');
  if p.streak % 7 = 0 then perform add_points(p.id, 10, p.streak || ' Tage in Folge'); end if;
  return p.streak;
end $$;

-- ---------- Posts (Meldungen + Veranstaltungen) ----------
create table if not exists public.posts (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  kind text not null default 'news' check (kind in ('news', 'event')),
  title text check (title is null or char_length(title) between 3 and 80),
  text text not null check (char_length(text) between 3 and 500),
  event_at timestamptz,
  lat float8 not null check (lat between -90 and 90),
  lng float8 not null check (lng between -180 and 180),
  gps boolean not null default false,
  anon boolean not null default false,
  sensitive boolean not null default false,
  media_url text, media_type text check (media_type in ('image', 'video')),
  link_url text check (link_url is null or (link_url ~* '^https?://' and char_length(link_url) <= 500)),  -- YouTube, X-Post, Artikel …
  recorded_at timestamptz,                      -- Zeitpunkt der Aufnahme (in Point aufgenommen, ggf. später geteilt)
  in_app boolean not null default false,        -- "in Point aufgenommen"
  is_ad boolean not null default false,         -- enthält Werbung/Sponsoring (§ 6 DDG)
  hidden boolean not null default false,        -- nach 3 Meldungen bis zur Prüfung ausgeblendet
  penalized boolean not null default false,
  created_at timestamptz not null default now(),
  check (kind = 'news' or (title is not null and event_at is not null))
);
create index if not exists posts_created_idx on public.posts (created_at desc);
create index if not exists posts_event_idx on public.posts (event_at) where kind = 'event';
create index if not exists posts_uid_idx on public.posts (uid, created_at desc);

create or replace function public.before_post() returns trigger
language plpgsql security definer set search_path = public as $$
declare p profiles; a float8; d float8;
begin
  select * into p from profiles where id = new.uid;
  new.created_at := now(); new.hidden := false; new.penalized := false;
  -- Spam-Schutz: höchstens 1 Post pro Minute
  if exists (select 1 from posts where uid = new.uid and created_at > now() - interval '60 seconds') then
    raise exception 'Spam-Schutz: Bitte warte eine Minute.';
  end if;
  -- Aufnahmen: Zeitpunkt darf nicht in der Zukunft und höchstens 30 Tage alt sein
  if new.recorded_at is not null and (new.recorded_at > now() + interval '1 minute' or new.recorded_at < now() - interval '30 days') then
    raise exception 'Aufnahmezeitpunkt ungültig.';
  end if;
  if new.recorded_at is null then new.in_app := false; end if;
  if new.kind = 'event' then
    new.anon := false; new.gps := false; new.sensitive := false; new.recorded_at := null; new.in_app := false;
    if new.event_at < now() then raise exception 'Veranstaltungen müssen in der Zukunft liegen.'; end if;
  else
    new.title := null; new.event_at := null;
    if p.minor then new.anon := true; end if;   -- Jugendschutz
    if new.anon then                           -- Ort verschleiern: der genaue Ort wird nie gespeichert
      a := random() * 2 * pi(); d := 600 * (0.4 + 0.6 * random());
      new.lat := new.lat + d * cos(a) / 111320;
      new.lng := new.lng + d * sin(a) / (111320 * cos(radians(new.lat)));
    end if;
  end if;
  return new;
end $$;
drop trigger if exists posts_before on public.posts;
create trigger posts_before before insert on public.posts for each row execute function public.before_post();

create or replace function public.after_post() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.kind = 'event' then perform add_points(new.uid, 3, 'Veranstaltung eingetragen', 'event');
  else perform add_points(new.uid, 5, 'Meldung gepostet', 'post'); end if;
  return new;
end $$;
drop trigger if exists posts_after on public.posts;
create trigger posts_after after insert on public.posts for each row execute function public.after_post();

-- ---------- Kommentare ----------
create table if not exists public.comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  uid uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  text text not null check (char_length(text) between 1 and 300),
  created_at timestamptz not null default now()
);
create index if not exists comments_post_idx on public.comments (post_id);
create or replace function public.after_comment() returns trigger
language plpgsql security definer set search_path = public as $$
begin perform add_points(new.uid, 1, 'Kommentar', 'comment'); return new; end $$;
drop trigger if exists comments_after on public.comments;
create trigger comments_after after insert on public.comments for each row execute function public.after_comment();

-- ---------- Abstimmen ("Bin vor Ort – stimmt" / "Stimmt nicht") ----------
create table if not exists public.votes (
  post_id uuid not null references public.posts(id) on delete cascade,
  uid uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  v smallint not null check (v in (-1, 1)),
  vlat float8, vlng float8,                     -- Standort des Abstimmenden: nur zur Prüfung, wird danach gelöscht
  created_at timestamptz not null default now(),
  primary key (post_id, uid)
);
create or replace function public.before_vote() returns trigger
language plpgsql security definer set search_path = public as $$
declare p posts; voter profiles;
begin
  select * into p from posts where id = new.post_id;
  select * into voter from profiles where id = new.uid;
  if not voter.verified then raise exception 'Abstimmen dürfen nur verifizierte Nutzer.'; end if;
  if p.kind <> 'news' then raise exception 'Nur Meldungen können bestätigt werden.'; end if;
  if p.uid = new.uid then raise exception 'Eigene Posts kannst du nicht bewerten.'; end if;
  if coalesce(p.recorded_at, p.created_at) < now() - interval '24 hours' then raise exception 'Abstimmen ist nur in den ersten 24 Stunden möglich.'; end if;
  if new.vlat is null or km(new.vlat, new.vlng, p.lat, p.lng) > 2 then
    raise exception 'Du musst höchstens 2 km entfernt sein, um abzustimmen.';
  end if;
  new.vlat := null; new.vlng := null;           -- Standort nicht speichern
  return new;
end $$;
drop trigger if exists votes_before on public.votes;
create trigger votes_before before insert on public.votes for each row execute function public.before_vote();

create or replace function public.after_vote() returns trigger
language plpgsql security definer set search_path = public as $$
declare p posts; c int; d int;
begin
  select * into p from posts where id = new.post_id;
  perform add_points(new.uid, 1, 'Abgestimmt', 'vote');
  if new.v > 0 then perform add_points(p.uid, 2, 'Dein Post wurde bestätigt');
  else perform add_points(p.uid, -2, 'Deinem Post wurde widersprochen'); end if;
  select count(*) filter (where v > 0), count(*) filter (where v < 0) into c, d from votes where post_id = p.id;
  if d >= 3 and d > c and not p.penalized then
    update posts set penalized = true where id = p.id;
    perform add_points(p.uid, -10, 'Post ist umstritten');
  end if;
  return new;
end $$;
drop trigger if exists votes_after on public.votes;
create trigger votes_after after insert on public.votes for each row execute function public.after_vote();

-- ---------- "Ich gehe hin" ----------
create table if not exists public.going (
  post_id uuid not null references public.posts(id) on delete cascade,
  uid uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  primary key (post_id, uid)
);
create or replace function public.after_going() returns trigger
language plpgsql security definer set search_path = public as $$
begin perform add_points(new.uid, 1, 'Veranstaltung zugesagt', 'going'); return new; end $$;
drop trigger if exists going_after on public.going;
create trigger going_after after insert on public.going for each row execute function public.after_going();

-- ---------- Follower, Freunde, Blockieren ----------
-- Folgen = Abo mit Ablaufdatum (90 Tage). Verlängern ist kostenlos, so zählen nur aktive Follower.
create table if not exists public.follows (
  a uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  b uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '90 days',
  primary key (a, b), check (a <> b)
);
create index if not exists follows_b_idx on public.follows (b, expires_at);
create or replace function public.follow_term() returns trigger language plpgsql as $$
begin
  if tg_op = 'UPDATE' then new.a := old.a; new.b := old.b; new.created_at := old.created_at; end if;
  new.expires_at := now() + interval '12 months';   -- Laufzeit legt immer der Server fest
  return new;
end $$;
drop trigger if exists follows_term on public.follows;
create trigger follows_term before insert or update on public.follows for each row execute function public.follow_term();
create table if not exists public.friends (
  a uuid not null default auth.uid() references public.profiles(id) on delete cascade,   -- wer angefragt hat
  b uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'ok')),
  primary key (a, b), check (a <> b)
);
create table if not exists public.blocks (
  a uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  b uuid not null references public.profiles(id) on delete cascade,
  primary key (a, b)
);
create or replace function public.are_friends(x uuid, y uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from friends where status = 'ok' and ((a = x and b = y) or (a = y and b = x)));
$$;
create or replace function public.is_blocked(x uuid, y uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from blocks where (a = x and b = y) or (a = y and b = x));
$$;
create or replace function public.can_dm(sender uuid, recipient uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select not is_blocked(sender, recipient) and exists (
    select 1 from profiles r where r.id = recipient
      and ((not r.minor and r.dm_from = 'all') or are_friends(sender, recipient)));
$$;

-- ---------- Privatnachrichten ----------
create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  sender uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  recipient uuid not null references public.profiles(id) on delete cascade,
  text text not null check (char_length(text) between 1 and 1000),
  post_id uuid references public.posts(id) on delete set null,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists messages_pair_idx on public.messages (recipient, sender, created_at);

-- ---------- Meldungen (Moderation, DSA) ----------
create table if not exists public.reports (
  id bigserial primary key,
  reporter uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  post_id uuid references public.posts(id) on delete cascade,
  target_user uuid references public.profiles(id) on delete cascade,
  reason text not null, details text check (char_length(details) <= 500),
  created_at timestamptz not null default now(),
  check (post_id is not null or target_user is not null)
);
create unique index if not exists reports_once on public.reports (reporter, post_id) where post_id is not null;
create or replace function public.after_report() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.post_id is not null and (select count(distinct reporter) from reports where post_id = new.post_id) >= 3 then
    update posts set hidden = true where id = new.post_id;
  end if;
  return new;
end $$;
drop trigger if exists reports_after on public.reports;
create trigger reports_after after insert on public.reports for each row execute function public.after_report();

-- ---------- Aufrufe (Views) ----------
-- Jede Person (bzw. ohne Konto: eine zufällige Gerätekennung) zählt einmal pro Post.
create table if not exists public.post_views (
  post_id uuid not null references public.posts(id) on delete cascade,
  viewer text not null,
  created_at timestamptz not null default now(),
  primary key (post_id, viewer)
);
create or replace function public.view_post(p_post uuid, p_device text default null) returns void
language plpgsql security definer set search_path = public as $$
declare v text; dev text := left(regexp_replace(coalesce(p_device, ''), '[^a-zA-Z0-9]', '', 'g'), 40);
begin
  if auth.uid() is not null then v := auth.uid()::text;
  elsif char_length(dev) >= 8 then v := 'd:' || dev;
  else return; end if;
  if exists (select 1 from posts where id = p_post and uid = auth.uid()) then return; end if;   -- eigene Posts zählen nicht
  insert into post_views (post_id, viewer) values (p_post, v) on conflict do nothing;
end $$;
grant execute on function public.view_post(uuid, text) to anon, authenticated;

-- ---------- Werbung ----------
-- Sponsor-Fläche im Profil: Einblendungen und Klicks als Nachweis für den Nutzer
create table if not exists public.sponsor_stats (
  profile_id uuid primary key references public.profiles(id) on delete cascade,
  imp bigint not null default 0, clicks bigint not null default 0
);
create or replace function public.track_sponsor(p_profile uuid, p_kind text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_profile = auth.uid() or p_kind not in ('imp', 'click') then return; end if;
  if not exists (select 1 from profiles where id = p_profile and sponsor is not null) then return; end if;
  insert into sponsor_stats (profile_id, imp, clicks) values (p_profile, (p_kind = 'imp')::int, (p_kind = 'click')::int)
  on conflict (profile_id) do update set imp = sponsor_stats.imp + excluded.imp, clicks = sponsor_stats.clicks + excluded.clicks;
end $$;
grant execute on function public.track_sponsor(uuid, text) to anon, authenticated;

-- Lokale Anzeigen im Feed (Einnahmen für Point). Anlegen nur durch dich im Table Editor.
create table if not exists public.ads (
  id uuid primary key default gen_random_uuid(),
  advertiser text not null, title text not null, text text not null default '', url text check (url is null or url ~* '^https://'),
  lat float8, lng float8, radius_km float8,     -- leer = überall
  house boolean not null default false,          -- Eigenwerbung "Hier könnte Ihre Anzeige stehen"
  active boolean not null default true, starts_at timestamptz, ends_at timestamptz,
  imp bigint not null default 0, clicks bigint not null default 0,
  created_at timestamptz not null default now()
);
create or replace view public.ads_active as
select id, advertiser, title, text, url, lat, lng, radius_km, house from public.ads
where active and now() >= coalesce(starts_at, '-infinity') and now() < coalesce(ends_at, 'infinity');
grant select on public.ads_active to anon, authenticated;
create or replace function public.track_ad(p_ad uuid, p_kind text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_kind = 'imp' then update ads set imp = imp + 1 where id = p_ad;
  elsif p_kind = 'click' then update ads set clicks = clicks + 1 where id = p_ad; end if;
end $$;
grant execute on function public.track_ad(uuid, text) to anon, authenticated;

-- Werbe-Anfragen von Geschäften ("Lokal werben auf Point")
create table if not exists public.ad_requests (
  id bigserial primary key,
  company text not null check (char_length(company) between 2 and 80),
  email text not null check (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  place text check (char_length(place) <= 120), message text check (char_length(message) <= 500),
  created_at timestamptz not null default now()
);

-- Abo-Statistik für den Creator-Bereich (nur eigene Zahlen)
create or replace function public.my_follow_stats() returns table (active bigint, expired bigint)
language sql stable security definer set search_path = public as $$
  select count(*) filter (where expires_at > now()), count(*) filter (where expires_at <= now()) from follows where b = auth.uid();
$$;

-- =====================================================================
-- ZUGRIFFSREGELN (Row Level Security)
-- =====================================================================
alter table public.profiles enable row level security;
alter table public.points_log enable row level security;
alter table public.posts enable row level security;
alter table public.comments enable row level security;
alter table public.votes enable row level security;
alter table public.going enable row level security;
alter table public.follows enable row level security;
alter table public.friends enable row level security;
alter table public.blocks enable row level security;
alter table public.messages enable row level security;
alter table public.reports enable row level security;
alter table public.post_views enable row level security;      -- nur über view_post()
alter table public.sponsor_stats enable row level security;
alter table public.ads enable row level security;             -- öffentlich nur über ads_active
alter table public.ad_requests enable row level security;

-- Profile: jeder darf lesen, nur eigene, harmlose Felder ändern
drop policy if exists "profiles read" on public.profiles;
create policy "profiles read" on public.profiles for select using (true);
drop policy if exists "profiles update own" on public.profiles;
create policy "profiles update own" on public.profiles for update using (id = auth.uid()) with check (id = auth.uid());
revoke update on public.profiles from anon, authenticated;
grant update (name, bio, privacy, dm_from, hide_history, avatar_url, cover, links, sponsor) on public.profiles to authenticated;

drop policy if exists "points own" on public.points_log;
create policy "points own" on public.points_log for select using (uid = auth.uid());

-- Posts: Rohtabelle nur für eigene Posts lesbar. Alle anderen lesen über die Ansicht "feed" (versteckt anonyme Autoren).
drop policy if exists "posts read own" on public.posts;
create policy "posts read own" on public.posts for select using (uid = auth.uid());
drop policy if exists "posts insert" on public.posts;
create policy "posts insert" on public.posts for insert to authenticated with check (uid = auth.uid());
drop policy if exists "posts delete own" on public.posts;
create policy "posts delete own" on public.posts for delete using (uid = auth.uid());

drop policy if exists "comments read" on public.comments;
create policy "comments read" on public.comments for select using (
  not is_blocked(auth.uid(), uid) and exists (select 1 from posts p where p.id = post_id and not p.hidden));
drop policy if exists "comments insert" on public.comments;
create policy "comments insert" on public.comments for insert to authenticated with check (uid = auth.uid());
drop policy if exists "comments delete own" on public.comments;
create policy "comments delete own" on public.comments for delete using (uid = auth.uid());

drop policy if exists "votes read own" on public.votes;
create policy "votes read own" on public.votes for select using (uid = auth.uid());
drop policy if exists "votes insert" on public.votes;
create policy "votes insert" on public.votes for insert to authenticated with check (uid = auth.uid());

drop policy if exists "going read" on public.going;
create policy "going read" on public.going for select using (true);
drop policy if exists "going insert" on public.going;
create policy "going insert" on public.going for insert to authenticated with check (uid = auth.uid());
drop policy if exists "going delete" on public.going;
create policy "going delete" on public.going for delete using (uid = auth.uid());

drop policy if exists "follows read" on public.follows;
create policy "follows read" on public.follows for select using (true);
drop policy if exists "follows write" on public.follows;
create policy "follows write" on public.follows for insert to authenticated with check (a = auth.uid() and not is_blocked(a, b));
drop policy if exists "follows renew" on public.follows;
create policy "follows renew" on public.follows for update using (a = auth.uid()) with check (a = auth.uid());
drop policy if exists "follows delete" on public.follows;
create policy "follows delete" on public.follows for delete using (a = auth.uid());

drop policy if exists "friends read" on public.friends;
create policy "friends read" on public.friends for select using (a = auth.uid() or b = auth.uid() or status = 'ok');
drop policy if exists "friends request" on public.friends;
create policy "friends request" on public.friends for insert to authenticated with check (a = auth.uid() and status = 'pending' and not is_blocked(a, b));
drop policy if exists "friends accept" on public.friends;
create policy "friends accept" on public.friends for update using (b = auth.uid()) with check (b = auth.uid());
drop policy if exists "friends delete" on public.friends;
create policy "friends delete" on public.friends for delete using (a = auth.uid() or b = auth.uid());

drop policy if exists "blocks own" on public.blocks;
create policy "blocks own" on public.blocks for all using (a = auth.uid()) with check (a = auth.uid());

drop policy if exists "messages read" on public.messages;
create policy "messages read" on public.messages for select using (sender = auth.uid() or recipient = auth.uid());
drop policy if exists "messages send" on public.messages;
create policy "messages send" on public.messages for insert to authenticated with check (sender = auth.uid() and can_dm(sender, recipient));
drop policy if exists "messages mark read" on public.messages;
create policy "messages mark read" on public.messages for update using (recipient = auth.uid());

drop policy if exists "sponsor stats own" on public.sponsor_stats;
create policy "sponsor stats own" on public.sponsor_stats for select using (profile_id = auth.uid());
drop policy if exists "ad requests insert" on public.ad_requests;
create policy "ad requests insert" on public.ad_requests for insert to anon, authenticated with check (true);

drop policy if exists "reports insert" on public.reports;
create policy "reports insert" on public.reports for insert to authenticated with check (reporter = auth.uid());

-- =====================================================================
-- ÖFFENTLICHE ANSICHTEN
-- =====================================================================
-- Feed: alle sichtbaren Posts mit Zählern. Bei versteckten Posts wird der Autor ausgeblendet.
create or replace view public.feed as
select p.id, p.kind, p.title, p.text, p.event_at, p.lat, p.lng, p.gps, p.anon, p.sensitive, p.media_url, p.media_type, p.created_at,
  p.link_url, p.recorded_at, p.in_app, p.is_ad,
  case when p.anon then null else p.uid end as uid,
  case when p.anon then null else pr.name end as author,
  case when p.anon then null else pr.avatar_url end as author_avatar,
  pr.verified as author_verified,
  (pr.verified and (p.kind = 'event' or p.gps)) as verified_post,
  (select count(*) from votes v where v.post_id = p.id and v.v > 0) as confirms,
  (select count(*) from votes v where v.post_id = p.id and v.v < 0) as disputes,
  (select count(*) from comments c where c.post_id = p.id) as comments,
  (select count(*) from going g where g.post_id = p.id) as going,
  (select count(*) from post_views w where w.post_id = p.id) as views
from public.posts p join public.profiles pr on pr.id = p.uid
where not p.hidden;
grant select on public.feed to anon, authenticated;

-- Profil-Kennzahlen als Ampel (ohne genaue Zahlen nach außen)
create or replace view public.profile_stats as
select pr.id,
  (select count(*) from follows f where f.b = pr.id and f.expires_at > now()) as followers,
  case when n >= 50 then 'green' when n >= 10 then 'yellow' else 'red' end as activity,
  case when c + d < 5 then 'grey' when c::float / (c + d) >= .8 then 'green' when c::float / (c + d) >= .5 then 'yellow' else 'red' end as trust
from public.profiles pr
cross join lateral (
  select count(*) as n,
    coalesce(sum((select count(*) from votes v where v.post_id = p.id and v.v > 0)), 0) as c,
    coalesce(sum((select count(*) from votes v where v.post_id = p.id and v.v < 0)), 0) as d
  from posts p where p.uid = pr.id and p.kind = 'news') s;
grant select on public.profile_stats to anon, authenticated;

-- Rangliste (ohne Jugendliche)
create or replace view public.leaderboard as
select id, name, points, verified, rank() over (order by points desc) as rank
from public.profiles where not minor order by points desc limit 100;
grant select on public.leaderboard to anon, authenticated;

-- =====================================================================
-- LIVE-UPDATES & SPEICHER FÜR FOTOS/VIDEOS
-- =====================================================================
alter publication supabase_realtime add table public.posts, public.comments, public.votes, public.going, public.messages, public.friends;

insert into storage.buckets (id, name, public, file_size_limit)
values ('media', 'media', true, 52428800) on conflict (id) do nothing;
drop policy if exists "media read" on storage.objects;
create policy "media read" on storage.objects for select using (bucket_id = 'media');
drop policy if exists "media upload own folder" on storage.objects;
create policy "media upload own folder" on storage.objects for insert to authenticated
  with check (bucket_id = 'media' and (storage.foldername(name))[1] = auth.uid()::text);

-- Konto löschen (DSGVO): Aufruf aus der Webseite rpc('delete_my_account')
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = public as $$
begin delete from auth.users where id = auth.uid(); end $$;   -- alles andere wird per "on delete cascade" mitgelöscht

-- Verifizieren: nur vom Server (Edge Function nach SMS-Prüfung) oder von dir im Table Editor:
--   update profiles set verified = true where id = '...';

-- =====================================================================
-- SICHERHEIT (Empfehlungen des Supabase-Sicherheitschecks)
-- =====================================================================
revoke execute on function public.after_comment(), public.after_going(), public.after_post(), public.after_report(),
  public.after_vote(), public.before_post(), public.before_vote(), public.handle_new_user(),
  public.protect_profile(), public.follow_term() from public, anon, authenticated;
revoke execute on function public.delete_my_account(), public.daily_visit(), public.my_follow_stats() from public, anon;
grant execute on function public.delete_my_account(), public.daily_visit(), public.my_follow_stats() to authenticated;
alter function public.protect_profile() set search_path = public;
alter function public.follow_term() set search_path = public;
alter function public.km(float8, float8, float8, float8) set search_path = public;
-- Hinweis: Die Ansichten feed, profile_stats, leaderboard und ads_active laufen absichtlich mit den Rechten
-- des Erstellers, damit z. B. Autoren versteckter Posts geschützt bleiben. Die Warnung im Sicherheitscheck ist bekannt.

-- =====================================================================
-- VERIFIZIERTE NAMEN: echter Vorname + feste Nummer (Mesut1, Mesut2 …)
-- Freischalten: update profiles set first_name = 'Mesut', verified = true where id = '…';
-- =====================================================================
alter table public.profiles add column if not exists first_name text
  check (first_name is null or first_name ~ '^[A-Za-zÀ-ÖØ-öø-ÿ][A-Za-zÀ-ÖØ-öø-ÿ\- ]{1,29}$');
alter table public.profiles add column if not exists handle text unique;
create table if not exists public.name_counters (name_key text primary key, last int not null default 0);
alter table public.name_counters enable row level security;
create or replace function public.assign_handle() returns trigger
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if new.verified then
    if new.first_name is null then raise exception 'Für die Verifizierung wird der echte Vorname benötigt.'; end if;
    new.first_name := initcap(trim(new.first_name));
    if old.verified and old.handle is not null and old.first_name = new.first_name then new.handle := old.handle;
    else
      insert into name_counters (name_key, last) values (lower(new.first_name), 1)
      on conflict (name_key) do update set last = name_counters.last + 1 returning last into n;
      new.handle := replace(new.first_name, ' ', '') || n;
    end if;
  else new.handle := null; end if;
  return new;
end $$;
revoke execute on function public.assign_handle() from public, anon, authenticated;
drop trigger if exists profiles_handle on public.profiles;
create trigger profiles_handle before update of verified, first_name on public.profiles for each row execute function public.assign_handle();
-- feed- und leaderboard-Ansicht zeigen coalesce(handle, name) (siehe Migration "verified_handles")

-- =====================================================================
-- v6: Kommentare nur für Mitglieder, Mein Ort, offizielle Konten, Push, Orte
-- (live eingespielt am 08.11.2026; hier zur Dokumentation)
-- =====================================================================
alter policy "comments read" on public.comments to authenticated;

create table if not exists public.user_places (            -- nur für die Person selbst lesbar, auf ~1 km gerundet
  uid uuid primary key default auth.uid() references public.profiles(id) on delete cascade,
  lat float8 not null, lng float8 not null, radius_km int not null default 15 check (radius_km between 1 and 200),
  label text check (char_length(label) <= 80), notify boolean not null default false, updated_at timestamptz not null default now());
-- Trigger round_place() rundet lat/lng auf 2 Nachkommastellen; Policy "places own" (alles nur eigene Zeile)

alter table public.profiles add column if not exists badge text check (badge is null or badge in ('official', 'authority', 'press'));
alter table public.profiles add column if not exists badge_title text;
-- Abzeichen vergeben (nur Admin):
--   update profiles set badge = 'official', badge_title = 'Bürgermeister von Hofheim am Taunus' where id = '…';
-- Anträge: Tabelle official_requests (Nutzer dürfen nur einfügen)

-- Push: push_subscriptions (nur eigene), notifications_sent (intern),
--   private.app_config (vapid_public, vapid_private, cron_secret – Werte NICHT im Code),
--   Funktionen push_config/push_candidates/mark_pushed/drop_push (nur service_role), push_public_key (öffentlich)
-- Regeln für Benachrichtigungen: Post im Umkreis, nicht älter als 6 h, entweder offizielles Konto (2 h) oder
--   ≥ 3 Kommentare/Abstimmungen in der letzten Stunde; jeder Post nur einmal; höchstens 5 pro Person und Tag.
-- Edge Function "notify" (verify_jwt = false, geschützt per x-cron-secret), Zeitplan:
--   select cron.schedule('point-notify', '*/5 * * * *', $$ select net.http_post(url := 'https://bhjrajfbdxfafvmxjvoq.supabase.co/functions/v1/notify',
--     headers := jsonb_build_object('Content-Type','application/json','x-cron-secret',(select value from private.app_config where key='cron_secret')),
--     body := '{}'::jsonb, timeout_milliseconds := 30000) $$);

-- Orte (Hochschulen, Sehenswürdigkeiten) aus Wikidata (CC0): Tabelle places, Ansicht map_places (rank >= 0),
--   Import über private.wd_import(sparql, kind) mit der http-Erweiterung.
-- Feed-Ansicht liefert zusätzlich author_badge und author_badge_title.

-- =====================================================================
-- v7: Livecams statt Hochschulen/Sehenswürdigkeiten
-- Tabelle webcams (öffentlich lesbar): aus Wikidata (Eigenschaft P4238 „Webcam-URL“), Import über private.import_webcams()
-- Hochschulen/Sehenswürdigkeiten (places) werden in der Webseite nicht mehr angezeigt.
-- =====================================================================

-- =====================================================================
-- v8: 🪙 Points als Währung (Guthaben, Hervorheben, Werbefläche, Anzeigen)
--     Livecams entfernt (Tabelle webcams wird nicht mehr genutzt)
-- =====================================================================
alter table profiles add column if not exists balance int not null default 0;
alter table profiles add column if not exists sponsor_until timestamptz;
alter table posts add column if not exists boost_until timestamptz;
alter table ads add column if not exists uid uuid references profiles(id) on delete cascade;
update profiles set balance = points where balance = 0 and points > 0;
-- Guthaben ist privat: nur über my_wallet() lesbar
revoke select on profiles from anon, authenticated;
grant select (id,name,first_name,handle,bio,joined,verified,minor,points,avatar_url,cover,links,sponsor,sponsor_until,privacy,dm_from,hide_history,badge,badge_title) on profiles to anon, authenticated;

create or replace function public.add_points(p_uid uuid, p_pts integer, p_why text, p_key text default null)
 returns void language plpgsql security definer set search_path to 'public' as $$
declare cap int; n int;
begin
  if p_uid is null or p_pts = 0 then return; end if;
  cap := case p_key when 'post' then 10 when 'event' then 5 when 'comment' then 20 when 'vote' then 30 when 'going' then 20 else null end;
  if cap is not null then
    select count(*) into n from points_log where uid = p_uid and key = p_key and created_at >= date_trunc('day', now());
    if n >= cap then return; end if;
  end if;
  insert into points_log (uid, pts, why, key) values (p_uid, p_pts, p_why, p_key);
  update profiles set points = greatest(0, points + p_pts), balance = greatest(0, balance + p_pts) where id = p_uid;
end $$;

create or replace function public.spend_points(p_amount integer, p_why text)
 returns integer language plpgsql security definer set search_path to 'public' as $$
declare nb int;
begin
  if auth.uid() is null then raise exception 'Bitte anmelden.'; end if;
  if p_amount <= 0 then raise exception 'Ungültiger Betrag.'; end if;
  update profiles set balance = balance - p_amount where id = auth.uid() and balance >= p_amount returning balance into nb;
  if nb is null then raise exception 'Nicht genug Points.'; end if;
  insert into points_log (uid, pts, why, key) values (auth.uid(), -p_amount, p_why, 'spend');
  return nb;
end $$;
revoke execute on function spend_points(int, text) from public, anon, authenticated;

create or replace function public.my_wallet()
 returns table(balance integer, points integer) language sql stable security definer set search_path to 'public' as $$
  select balance, points from profiles where id = auth.uid();
$$;
revoke execute on function my_wallet() from public, anon; grant execute on function my_wallet() to authenticated;

create or replace function public.boost_post(p_post uuid)
 returns timestamptz language plpgsql security definer set search_path to 'public' as $$
declare t timestamptz;
begin
  if not exists (select 1 from posts where id = p_post and uid = auth.uid() and not hidden) then raise exception 'Nur eigene Posts können hervorgehoben werden.'; end if;
  perform spend_points(50, 'Post hervorgehoben (3 Std.)');
  update posts set boost_until = greatest(coalesce(boost_until, now()), now()) + interval '3 hours' where id = p_post returning boost_until into t;
  return t;
end $$;

create or replace function public.activate_sponsor()
 returns timestamptz language plpgsql security definer set search_path to 'public' as $$
declare t timestamptz;
begin
  perform spend_points(100, 'Werbefläche im Profil (30 Tage)');
  update profiles set sponsor_until = greatest(coalesce(sponsor_until, now()), now()) + interval '30 days' where id = auth.uid() returning sponsor_until into t;
  return t;
end $$;

create or replace function public.buy_ad(p_title text, p_text text, p_url text, p_lat double precision, p_lng double precision, p_radius_km integer, p_days integer)
 returns uuid language plpgsql security definer set search_path to 'public' as $$
declare me profiles; cost int; aid uuid;
begin
  select * into me from profiles where id = auth.uid();
  if me.id is null then raise exception 'Bitte anmelden.'; end if;
  if not me.verified then raise exception 'Anzeigen können nur verifizierte Konten schalten.'; end if;
  if char_length(coalesce(p_title, '')) not between 3 and 60 or char_length(coalesce(p_text, '')) > 160 then raise exception 'Titel 3–60 Zeichen, Text höchstens 160 Zeichen.'; end if;
  if p_url is not null and p_url !~* '^https://' then raise exception 'Der Link muss mit https:// beginnen.'; end if;
  if p_radius_km not in (5, 10, 25) or p_days not between 1 and 7 then raise exception 'Ungültiger Umkreis oder Laufzeit.'; end if;
  cost := p_days * case when p_radius_km = 25 then 100 else 50 end;
  perform spend_points(cost, 'Anzeige: ' || p_title || ' (' || p_days || ' Tag' || case when p_days > 1 then 'e' else '' end || ')');
  insert into ads (advertiser, title, text, url, lat, lng, radius_km, house, active, starts_at, ends_at, uid)
  values (coalesce(me.handle, me.name), p_title, coalesce(p_text, ''), p_url, round(p_lat::numeric, 3), round(p_lng::numeric, 3), p_radius_km, false, true, now(), now() + make_interval(days => p_days), auth.uid())
  returning id into aid;
  return aid;
end $$;
revoke execute on function boost_post(uuid), activate_sponsor(), buy_ad(text,text,text,double precision,double precision,int,int) from public, anon;
grant execute on function boost_post(uuid), activate_sponsor(), buy_ad(text,text,text,double precision,double precision,int,int) to authenticated;
-- feed-View: boost_until ergänzt (siehe Live-Datenbank)

-- v9: ⚠ Amtliche Warnungen (NINA) + Autobahn-Meldungen, Import alle 10 Min. per pg_cron
-- Tabelle public.alerts (Lesen nur Einträge der letzten 30 Min.), Funktionen private.import_nina(), private.import_autobahn() – siehe Live-Datenbank
-- select cron.schedule('point-alerts', '*/10 * * * *', $$select private.import_nina(); select private.import_autobahn();$$);

-- =====================================================================
-- v10 (10.11.2026): Polizeimeldungen, Fragen, Ecken & Live-Ticker, Danke-Stimmen, Orte folgen,
--      Tageszusammenfassung, Point-Journalisten, Verwaltung. Live eingespielt; hier zur Dokumentation.
-- =====================================================================
-- 🚓 Polizei/Feuerwehr/Zoll: private.import_police() liest alle 5 Min. https://www.presseportal.de/rss/polizei.rss2
--    und legt Zeilen in alerts an (source = 'police', kind = police|fire|customs, origin = Dienststelle, severity = Gemeinde).
--    Ortszuordnung über private.gazetteer (Gemeinden und Kreise aus Wikidata, private.import_gazetteer('Q262166','town') / ('Q106658','district')).
--    Vermisstenmeldungen und Fahndungen werden nicht übernommen. Sichtbar 24 Std. (Policy "alerts read").
--    select cron.schedule('point-police', '*/5 * * * *', 'select private.import_police()');
--    OFFEN: Aufräumen nach 48 Std. (delete from alerts where source = 'police' and starts_at < now() - interval '48 hours') – braucht Bestätigung in Supabase.
-- ❓ Fragen: posts.question (boolean). Trigger before_post: kein GPS/keine Aufnahme, höchstens 5 pro Tag; before_vote lehnt Abstimmen ab.
--    before_post setzt außerdem boost_until zurück (Hervorheben nur über boost_post()).
-- 💬 Ecken: Tabellen corners (kind topic|ticker), corner_posts, corner_writes, corner_requests; Ansicht corner_list.
--    Schreiben: nur verifiziert, volljährig, alle 30 Min. je Ecke (Trigger before_corner_post). Lesen: alle.
--    create_corner(...) nur für admin / offizielle Konten / Point-Journalisten; close_corner(id).
--    🔴 Live-Ticker automatisch: private.auto_corners() (≥ 5 Meldungen von ≥ 3 Konten in 60 Min. im Umkreis von 1,5 km).
--    select cron.schedule('point-corners', '*/5 * * * *', 'select private.auto_corners()');
-- 💛 Danke-Stimmen: Tabelle thanks, give_thanks(post) (10 pro Monat, nur verifiziert, nicht für eigene Posts), my_thanks(), thanks_top();
--    thanks_months (Creator-Topf und Spende je Monat – trägt der Betreiber ein).
-- 📍 Orte folgen: place_follows (höchstens 10 je Konto). 📰 Tageszusammenfassung: digests_sent.
--    push_candidates(): Umkreis + abonnierte Orte, Fragen im Umkreis von 3 km, „Heute in …“ um 19 Uhr; mark_pushed(uid, null) = Zusammenfassung.
-- ✔ verify_requests (Vormerkung), 📰 journalist_requests, profiles.journalist / journalist_region / admin, official_requests.status.
-- 🛠 Verwaltung (nur profiles.admin = true): admin_inbox(), admin_verify(uid, vorname, ok), admin_journalist(uid, ok, region),
--    admin_official(id, ok), admin_corner_request(id, ok), admin_hide('post'|'corner_post'|'corner', id).
--    Verwaltungskonto freischalten (nur der Betreiber):  update profiles set admin = true where handle = 'Mesut1';
-- ✉ Privatnachrichten abgeschaltet: alter policy "messages send" on messages with check (false);
--    Wieder einschalten: alter policy "messages send" on messages with check ((sender = auth.uid()) and can_dm(sender, recipient));
-- feed-Ansicht: zusätzlich question, thanks, author_journalist; verified_post gilt auch für Fragen verifizierter Konten.

-- =====================================================================
-- v11 (14.11.2026): Handy-Ansicht, Clips, Avatare, Ranglisten je Bundesland. Live eingespielt; hier zur Dokumentation.
-- =====================================================================
-- profiles.state (Bundesland, aus der Region; öffentlich) und profiles.avatar_cfg (Avatar-Baukasten, jsonb) – beide vom Mitglied änderbar.
-- ❤ post_likes (post_id, uid): ein Like je Konto und Post, nicht für eigene Posts (Trigger before_like). feed-Ansicht: zusätzlich likes.
-- 🎬 Clips = Video-Posts der letzten 7 Tage. Sichtbar, wenn Entfernung zur eigenen Region <= Reichweite:
--    0 ❤ = 15 km · 3 = 30 · 10 = 60 · 25 = 120 · 60 = 250 · 150 = 500 · 400 = ganz Deutschland · 1000 = weltweit (Berechnung in der Webseite).
-- 🏆 leaderboard_state (Rang je Bundesland), thanks_top_state(bundesland).
-- Aufräumen der Polizeimeldungen nach 48 Std.: private.cleanup_police() (läuft im Zeitplan point-police).
