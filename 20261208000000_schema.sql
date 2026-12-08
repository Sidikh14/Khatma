-- =====================================================================
-- Khatma : schéma de base de données (Supabase / PostgreSQL 15+)
-- Principes :
--   1. Un compte = un utilisateur Supabase Auth (mot de passe géré par Supabase, jamais par nous).
--   2. Toutes les tables sont protégées par RLS : chacun ne voit que ses données
--      et celles des cercles dont il est membre.
--   3. Les règles du cercle (une sourate = une seule personne) sont garanties PAR LA BASE
--      (clé primaire), pas seulement par l'app.
--   4. Pas de suivi des absences : on stocke les « je vais prier », jamais les « absent ».
--   5. Aucune position GPS stockée : les horaires de prière se calculent sur le téléphone.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------

create table public.sourates (
  number   smallint primary key check (number between 1 and 114),
  name_fr  text     not null,
  name_ar  text     not null,
  verses   smallint not null check (verses > 0)
);

create table public.profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  display_name text not null check (char_length(btrim(display_name)) between 1 and 40),
  locale       text not null default 'fr' check (locale in ('fr', 'ar', 'en', 'wo')),
  created_at   timestamptz not null default now()
);

create table public.user_settings (
  user_id             uuid primary key references public.profiles (id) on delete cascade,
  prayer_reminders    jsonb   not null default '{"fajr":true,"dhuhr":false,"asr":false,"maghrib":true,"isha":true}',
  reminder_offset_min smallint not null default 10 check (reminder_offset_min between 0 and 60),
  calc_method         text    not null default 'MWL',
  verse_of_day        boolean not null default true,
  verse_time          time    not null default '07:00',
  timezone            text    not null default 'UTC',
  updated_at          timestamptz not null default now()
);

create table public.push_tokens (
  token      text primary key,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  platform   text not null check (platform in ('ios', 'android')),
  updated_at timestamptz not null default now()
);
create index on public.push_tokens (user_id);

-- Progression personnelle (mode solo)
create table public.solo_progress (
  user_id uuid     not null references public.profiles (id) on delete cascade,
  sourate smallint not null references public.sourates (number),
  read_at timestamptz not null default now(),
  primary key (user_id, sourate)
);

-- Compteur de tasbih personnel, par jour et par dhikr
create table public.tasbih_daily (
  user_id uuid not null references public.profiles (id) on delete cascade,
  day     date not null,
  dhikr   text not null check (char_length(dhikr) between 1 and 40),
  count   integer not null default 0 check (count between 0 and 1000000),
  primary key (user_id, day, dhikr)
);

-- Cercles de lecture (wathie)
create table public.circles (
  id             uuid primary key default gen_random_uuid(),
  name           text not null check (char_length(btrim(name)) between 1 and 40),
  invite_code    text not null unique default upper(encode(extensions.gen_random_bytes(5), 'hex')),
  invite_enabled boolean not null default true,
  owner_id       uuid not null references public.profiles (id) on delete cascade,
  created_at     timestamptz not null default now()
);

create table public.circle_members (
  circle_id uuid not null references public.circles (id) on delete cascade,
  user_id   uuid not null references public.profiles (id) on delete cascade,
  role      text not null default 'member' check (role in ('owner', 'member')),
  joined_at timestamptz not null default now(),
  primary key (circle_id, user_id)
);
create index on public.circle_members (user_id);

-- Parts du cercle : la clé primaire (circle_id, sourate) garantit qu'une sourate
-- ne peut être prise (ou lue) que par UNE seule personne dans un cercle.
create table public.circle_parts (
  circle_id   uuid     not null references public.circles (id) on delete cascade,
  sourate     smallint not null references public.sourates (number),
  user_id     uuid references public.profiles (id) on delete set null, -- null = ancien membre
  status      text     not null check (status in ('reserved', 'done')),
  reserved_at timestamptz not null default now(),
  done_at     timestamptz,
  primary key (circle_id, sourate),
  check ((status = 'done') = (done_at is not null))
);
create index on public.circle_parts (circle_id, user_id);

-- Limite les essais de codes d'invitation (anti force brute)
create table public.join_attempts (
  user_id uuid not null references public.profiles (id) on delete cascade,
  at      timestamptz not null default now()
);
create index on public.join_attempts (user_id, at desc);

-- Objectifs collectifs (ex. 10 000 salawat)
create table public.dhikr_goals (
  id         uuid primary key default gen_random_uuid(),
  circle_id  uuid not null references public.circles (id) on delete cascade,
  dhikr      text not null check (char_length(btrim(dhikr)) between 1 and 40),
  target     integer not null check (target between 1 and 10000000),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);

create table public.dhikr_contributions (
  goal_id    uuid not null references public.dhikr_goals (id) on delete cascade,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  count      integer not null default 0 check (count >= 0),
  updated_at timestamptz not null default now(),
  primary key (goal_id, user_id)
);

-- Défis d'habitudes (Sunnah, adhkar...)
create table public.challenges (
  id         uuid primary key default gen_random_uuid(),
  circle_id  uuid not null references public.circles (id) on delete cascade,
  title      text not null check (char_length(btrim(title)) between 1 and 80),
  kind       text not null default 'daily' check (kind in ('daily', 'weekly', 'custom')),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);

create table public.challenge_checkins (
  challenge_id uuid not null references public.challenges (id) on delete cascade,
  user_id      uuid not null references public.profiles (id) on delete cascade,
  day          date not null,
  primary key (challenge_id, user_id, day)
);

-- « Qui va à la mosquée ? » : uniquement des signaux positifs, aucune trace des absences.
create table public.prayer_signals (
  id         uuid primary key default gen_random_uuid(),
  circle_id  uuid not null references public.circles (id) on delete cascade,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  prayer     text not null check (prayer in ('fajr', 'dhuhr', 'asr', 'maghrib', 'isha', 'jumuah')),
  mosque     text check (char_length(mosque) <= 80),
  note       text check (char_length(note) <= 140),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '3 hours'
);
create index on public.prayer_signals (circle_id, created_at desc);

create table public.prayer_signal_replies (
  signal_id  uuid not null references public.prayer_signals (id) on delete cascade,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (signal_id, user_id)
);

-- ---------------------------------------------------------------------
-- 2. Fonctions utilitaires (utilisées par les politiques RLS)
-- ---------------------------------------------------------------------

create function public.is_circle_member(p_circle uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.circle_members m
    where m.circle_id = p_circle and m.user_id = (select auth.uid())
  )
$$;

create function public.shares_circle_with(p_user uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.circle_members a
    join public.circle_members b on a.circle_id = b.circle_id
    where a.user_id = (select auth.uid()) and b.user_id = p_user
  )
$$;

-- À la création d'un compte : profil + réglages vides (compteurs à zéro).
create function public.handle_new_user()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    left(coalesce(nullif(btrim(new.raw_user_meta_data ->> 'display_name'), ''), 'Membre'), 40)
  );
  insert into public.user_settings (user_id) values (new.id);
  return new;
end
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------
-- 3. Fonctions métier (RPC) : toutes les écritures sensibles passent par ici
-- ---------------------------------------------------------------------

create function public.create_circle(p_name text)
returns public.circles
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_circle public.circles;
begin
  if v_uid is null then raise exception 'not_authenticated' using errcode = '28000'; end if;
  if (select count(*) from public.circles where owner_id = v_uid) >= 10 then
    raise exception 'too_many_circles';
  end if;
  insert into public.circles (name, owner_id) values (btrim(p_name), v_uid) returning * into v_circle;
  insert into public.circle_members (circle_id, user_id, role) values (v_circle.id, v_uid, 'owner');
  return v_circle;
end
$$;

-- Rejoindre avec un code. Retourne l'id du cercle, ou null si le code est invalide.
create function public.join_circle(p_code text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_id  uuid;
begin
  if v_uid is null then raise exception 'not_authenticated' using errcode = '28000'; end if;

  if (select count(*) from public.join_attempts
       where user_id = v_uid and at > now() - interval '1 hour') >= 10 then
    raise exception 'too_many_attempts';
  end if;

  select id into v_id from public.circles
   where invite_code = upper(btrim(p_code)) and invite_enabled;

  if v_id is null then
    insert into public.join_attempts (user_id) values (v_uid);
    return null;
  end if;

  if (select count(*) from public.circle_members where circle_id = v_id) >= 100 then
    raise exception 'circle_full';
  end if;

  insert into public.circle_members (circle_id, user_id) values (v_id, v_uid)
  on conflict do nothing;
  return v_id;
end
$$;

-- Le propriétaire peut changer le code d'invitation (par exemple s'il a fuité).
create function public.regenerate_invite(p_circle uuid)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_code text := upper(encode(extensions.gen_random_bytes(5), 'hex'));
begin
  update public.circles set invite_code = v_code
   where id = p_circle and owner_id = auth.uid();
  if not found then raise exception 'owner_only'; end if;
  return v_code;
end
$$;

create function public.leave_circle(p_circle uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_role text;
  v_next uuid;
begin
  if v_uid is null then raise exception 'not_authenticated' using errcode = '28000'; end if;
  select role into v_role from public.circle_members
   where circle_id = p_circle and user_id = v_uid;
  if not found then raise exception 'not_member'; end if;

  -- Les sourates réservées sont libérées ; les sourates lues restent comptées (anonymisées).
  delete from public.circle_parts
   where circle_id = p_circle and user_id = v_uid and status = 'reserved';
  update public.circle_parts set user_id = null
   where circle_id = p_circle and user_id = v_uid;

  delete from public.circle_members where circle_id = p_circle and user_id = v_uid;

  if v_role = 'owner' then
    select user_id into v_next from public.circle_members
     where circle_id = p_circle order by joined_at limit 1;
    if v_next is null then
      delete from public.circles where id = p_circle;
    else
      update public.circle_members set role = 'owner' where circle_id = p_circle and user_id = v_next;
      update public.circles set owner_id = v_next where id = p_circle;
    end if;
  end if;
end
$$;

-- Réserver une sourate : échoue si quelqu'un l'a déjà prise ou lue.
create function public.reserve_part(p_circle uuid, p_sourate smallint)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'not_authenticated' using errcode = '28000'; end if;
  if not public.is_circle_member(p_circle) then raise exception 'not_member'; end if;
  if (select count(*) from public.circle_parts
       where circle_id = p_circle and user_id = v_uid and status = 'reserved') >= 30 then
    raise exception 'too_many_reserved';
  end if;
  insert into public.circle_parts (circle_id, sourate, user_id, status)
  values (p_circle, p_sourate, v_uid, 'reserved');
exception
  when unique_violation then
    raise exception 'already_taken';
end
$$;

create function public.complete_part(p_circle uuid, p_sourate smallint)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  update public.circle_parts
     set status = 'done', done_at = now()
   where circle_id = p_circle and sourate = p_sourate
     and user_id = auth.uid() and status = 'reserved';
  if not found then raise exception 'not_your_reserved_part'; end if;
end
$$;

create function public.undo_part(p_circle uuid, p_sourate smallint)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  update public.circle_parts
     set status = 'reserved', done_at = null
   where circle_id = p_circle and sourate = p_sourate
     and user_id = auth.uid() and status = 'done';
  if not found then raise exception 'not_your_done_part'; end if;
end
$$;

create function public.release_part(p_circle uuid, p_sourate smallint)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  delete from public.circle_parts
   where circle_id = p_circle and sourate = p_sourate
     and user_id = auth.uid() and status = 'reserved';
  if not found then raise exception 'not_your_reserved_part'; end if;
end
$$;

-- Répartition équitable des sourates libres entre les membres, selon le nombre de versets.
-- Réservé au propriétaire du cercle. Retourne le nombre de versets répartis.
create function public.balance_circle(p_circle uuid)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_members uuid[];
  v_n       integer;
  v_total   integer;
  v_acc     integer := 0;
  v_k       integer;
  r         record;
begin
  if v_uid is null then raise exception 'not_authenticated' using errcode = '28000'; end if;
  if not exists (select 1 from public.circle_members
                  where circle_id = p_circle and user_id = v_uid and role = 'owner') then
    raise exception 'owner_only';
  end if;

  perform 1 from public.circles where id = p_circle for update;  -- évite les collisions

  select array_agg(user_id order by joined_at, user_id) into v_members
    from public.circle_members where circle_id = p_circle;
  v_n := array_length(v_members, 1);

  select coalesce(sum(s.verses), 0) into v_total
    from public.sourates s
   where not exists (select 1 from public.circle_parts p
                      where p.circle_id = p_circle and p.sourate = s.number);
  if v_total = 0 then return 0; end if;

  for r in
    select s.number, s.verses from public.sourates s
     where not exists (select 1 from public.circle_parts p
                        where p.circle_id = p_circle and p.sourate = s.number)
     order by s.number
  loop
    v_k := least(v_n - 1, floor(v_acc::numeric / (v_total::numeric / v_n))::integer);
    insert into public.circle_parts (circle_id, sourate, user_id, status)
    values (p_circle, r.number, v_members[v_k + 1], 'reserved');
    v_acc := v_acc + r.verses;
  end loop;

  return v_total;
end
$$;

-- Ajouter des dhikr à l'objectif collectif (par paquets, pour limiter les appels).
create function public.add_dhikr(p_goal uuid, p_delta integer)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_circle uuid;
  v_total  integer;
begin
  if v_uid is null then raise exception 'not_authenticated' using errcode = '28000'; end if;
  if p_delta < 1 or p_delta > 500 then raise exception 'invalid_delta'; end if;
  select circle_id into v_circle from public.dhikr_goals where id = p_goal;
  if v_circle is null or not public.is_circle_member(v_circle) then
    raise exception 'not_member';
  end if;
  insert into public.dhikr_contributions (goal_id, user_id, count)
  values (p_goal, v_uid, p_delta)
  on conflict (goal_id, user_id)
  do update set count = public.dhikr_contributions.count + excluded.count, updated_at = now()
  returning public.dhikr_contributions.count into v_total;
  return v_total;
end
$$;

-- Suppression du compte et des données personnelles.
-- Les cercles dont tu es propriétaire passent au plus ancien membre (ou sont supprimés s'ils sont vides).
create function public.delete_my_account()
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_next uuid;
  r      record;
begin
  if v_uid is null then raise exception 'not_authenticated' using errcode = '28000'; end if;

  delete from public.circle_parts where user_id = v_uid and status = 'reserved';

  for r in select id from public.circles where owner_id = v_uid loop
    select user_id into v_next from public.circle_members
     where circle_id = r.id and user_id <> v_uid order by joined_at limit 1;
    if v_next is null then
      delete from public.circles where id = r.id;
    else
      update public.circles set owner_id = v_next where id = r.id;
      update public.circle_members set role = 'owner' where circle_id = r.id and user_id = v_next;
    end if;
  end loop;

  delete from auth.users where id = v_uid;  -- supprime en cascade profil, réglages, progression solo...
end
$$;

-- ---------------------------------------------------------------------
-- 4. Vues de progression (respectent la RLS de l'utilisateur)
-- ---------------------------------------------------------------------

create view public.circle_progress with (security_invoker = true) as
select p.circle_id,
       coalesce(sum(s.verses) filter (where p.status = 'done'), 0)::integer     as verses_done,
       coalesce(sum(s.verses) filter (where p.status = 'reserved'), 0)::integer as verses_reserved,
       (count(*) filter (where p.status = 'done'))::integer                      as sourates_done
  from public.circle_parts p
  join public.sourates s on s.number = p.sourate
 group by p.circle_id;

create view public.circle_member_progress with (security_invoker = true) as
select p.circle_id,
       p.user_id,
       coalesce(sum(s.verses) filter (where p.status = 'done'), 0)::integer     as verses_done,
       coalesce(sum(s.verses) filter (where p.status = 'reserved'), 0)::integer as verses_reserved
  from public.circle_parts p
  join public.sourates s on s.number = p.sourate
 group by p.circle_id, p.user_id;

-- ---------------------------------------------------------------------
-- 5. Row Level Security
-- ---------------------------------------------------------------------

alter table public.sourates              enable row level security;
alter table public.profiles              enable row level security;
alter table public.user_settings         enable row level security;
alter table public.push_tokens           enable row level security;
alter table public.solo_progress         enable row level security;
alter table public.tasbih_daily          enable row level security;
alter table public.circles               enable row level security;
alter table public.circle_members        enable row level security;
alter table public.circle_parts          enable row level security;
alter table public.join_attempts         enable row level security;  -- aucune politique : inaccessible directement
alter table public.dhikr_goals           enable row level security;
alter table public.dhikr_contributions   enable row level security;
alter table public.challenges            enable row level security;
alter table public.challenge_checkins    enable row level security;
alter table public.prayer_signals        enable row level security;
alter table public.prayer_signal_replies enable row level security;

-- Référentiel : lecture seule
create policy "sourates: lecture" on public.sourates
  for select to authenticated using (true);

-- Profils : le sien, et ceux des personnes qui partagent un cercle avec toi
create policy "profils: lecture" on public.profiles
  for select to authenticated
  using (id = (select auth.uid()) or public.shares_circle_with(id));
create policy "profils: modification du sien" on public.profiles
  for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

-- Réglages, jetons de notification, progression solo, tasbih : strictement personnels
create policy "reglages: lecture" on public.user_settings
  for select to authenticated using (user_id = (select auth.uid()));
create policy "reglages: modification" on public.user_settings
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

create policy "push: lecture" on public.push_tokens
  for select to authenticated using (user_id = (select auth.uid()));
create policy "push: ajout" on public.push_tokens
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy "push: modification" on public.push_tokens
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy "push: suppression" on public.push_tokens
  for delete to authenticated using (user_id = (select auth.uid()));

create policy "solo: lecture" on public.solo_progress
  for select to authenticated using (user_id = (select auth.uid()));
create policy "solo: ajout" on public.solo_progress
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy "solo: retrait" on public.solo_progress
  for delete to authenticated using (user_id = (select auth.uid()));

create policy "tasbih: lecture" on public.tasbih_daily
  for select to authenticated using (user_id = (select auth.uid()));
create policy "tasbih: ajout" on public.tasbih_daily
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy "tasbih: modification" on public.tasbih_daily
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- Cercles : visibles par les membres ; modifiés ou supprimés par le propriétaire.
-- Création, adhésion et départ passent uniquement par les fonctions create_circle / join_circle / leave_circle.
create policy "cercles: lecture" on public.circles
  for select to authenticated using (public.is_circle_member(id));
create policy "cercles: modification par le proprietaire" on public.circles
  for update to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "cercles: suppression par le proprietaire" on public.circles
  for delete to authenticated using (owner_id = (select auth.uid()));

create policy "membres: lecture" on public.circle_members
  for select to authenticated using (public.is_circle_member(circle_id));

-- Parts : lecture par les membres ; AUCUNE écriture directe (voir reserve_part, complete_part, ...)
create policy "parts: lecture" on public.circle_parts
  for select to authenticated using (public.is_circle_member(circle_id));

create policy "objectifs: lecture" on public.dhikr_goals
  for select to authenticated using (public.is_circle_member(circle_id));
create policy "objectifs: creation" on public.dhikr_goals
  for insert to authenticated
  with check (public.is_circle_member(circle_id) and created_by = (select auth.uid()));
create policy "objectifs: suppression" on public.dhikr_goals
  for delete to authenticated using (created_by = (select auth.uid()));

create policy "contributions: lecture" on public.dhikr_contributions
  for select to authenticated
  using (exists (select 1 from public.dhikr_goals g
                  where g.id = goal_id and public.is_circle_member(g.circle_id)));

create policy "defis: lecture" on public.challenges
  for select to authenticated using (public.is_circle_member(circle_id));
create policy "defis: creation" on public.challenges
  for insert to authenticated
  with check (public.is_circle_member(circle_id) and created_by = (select auth.uid()));
create policy "defis: suppression" on public.challenges
  for delete to authenticated using (created_by = (select auth.uid()));

create policy "pointages: lecture" on public.challenge_checkins
  for select to authenticated
  using (exists (select 1 from public.challenges c
                  where c.id = challenge_id and public.is_circle_member(c.circle_id)));
create policy "pointages: ajout" on public.challenge_checkins
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and day between current_date - 1 and current_date + 1
    and exists (select 1 from public.challenges c
                 where c.id = challenge_id and public.is_circle_member(c.circle_id))
  );
create policy "pointages: retrait" on public.challenge_checkins
  for delete to authenticated using (user_id = (select auth.uid()));

create policy "signaux: lecture" on public.prayer_signals
  for select to authenticated using (public.is_circle_member(circle_id));
create policy "signaux: ajout" on public.prayer_signals
  for insert to authenticated
  with check (user_id = (select auth.uid()) and public.is_circle_member(circle_id));
create policy "signaux: suppression" on public.prayer_signals
  for delete to authenticated using (user_id = (select auth.uid()));

create policy "reponses: lecture" on public.prayer_signal_replies
  for select to authenticated
  using (exists (select 1 from public.prayer_signals s
                  where s.id = signal_id and public.is_circle_member(s.circle_id)));
create policy "reponses: ajout" on public.prayer_signal_replies
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (select 1 from public.prayer_signals s
                 where s.id = signal_id and public.is_circle_member(s.circle_id))
  );
create policy "reponses: retrait" on public.prayer_signal_replies
  for delete to authenticated using (user_id = (select auth.uid()));

-- ---------------------------------------------------------------------
-- 6. Privilèges : on retire tout, puis on donne le strict nécessaire
-- ---------------------------------------------------------------------

revoke all on all tables    in schema public from anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;
alter default privileges in schema public revoke all on tables    from anon, authenticated;
alter default privileges in schema public revoke execute on functions from public, anon;

grant select on public.sourates, public.circle_members, public.circle_parts,
                public.dhikr_contributions, public.circle_progress,
                public.circle_member_progress to authenticated;
grant select on public.profiles to authenticated;
grant update (display_name, locale) on public.profiles to authenticated;
grant select on public.user_settings to authenticated;
grant update (prayer_reminders, reminder_offset_min, calc_method, verse_of_day, verse_time, timezone, updated_at)
  on public.user_settings to authenticated;
grant select, insert, update, delete on public.push_tokens to authenticated;
grant select, insert, delete on public.solo_progress to authenticated;
grant select, insert, update on public.tasbih_daily to authenticated;
grant select, delete on public.circles to authenticated;
grant update (name, invite_enabled) on public.circles to authenticated;
grant select, insert, delete on public.dhikr_goals, public.challenges,
                                public.challenge_checkins, public.prayer_signals,
                                public.prayer_signal_replies to authenticated;

grant execute on function public.is_circle_member(uuid),
                          public.shares_circle_with(uuid),
                          public.create_circle(text),
                          public.join_circle(text),
                          public.regenerate_invite(uuid),
                          public.leave_circle(uuid),
                          public.reserve_part(uuid, smallint),
                          public.complete_part(uuid, smallint),
                          public.undo_part(uuid, smallint),
                          public.release_part(uuid, smallint),
                          public.balance_circle(uuid),
                          public.add_dhikr(uuid, integer),
                          public.delete_my_account()
  to authenticated;
grant execute on function public.handle_new_user() to supabase_auth_admin;

-- ---------------------------------------------------------------------
-- 7. Temps réel : la progression du cercle se met à jour sur tous les téléphones
-- ---------------------------------------------------------------------

alter publication supabase_realtime add table
  public.circle_parts, public.dhikr_contributions, public.challenge_checkins,
  public.prayer_signals, public.prayer_signal_replies;
