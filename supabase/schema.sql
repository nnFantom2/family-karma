-- FAMILY KARMA: Supabase schema
-- Run once in Supabase SQL Editor. Never put the service_role key in the website.
create extension if not exists pgcrypto;

create type public.member_status as enum ('pending','approved','rejected');
create type public.member_role as enum ('member','admin');
create type public.submission_status as enum ('pending','approved','rejected');

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null check (char_length(display_name) between 2 and 24),
  avatar_id smallint not null default 0 check (avatar_id between 0 and 28),
  role public.member_role not null default 'member',
  status public.member_status not null default 'pending',
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references public.profiles(id)
);

create table public.tasks (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  description text not null default '',
  points integer not null check (points between 1 and 100),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.submissions (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.profiles(id) on delete cascade,
  task_id uuid references public.tasks(id) on delete set null,
  note text not null default '',
  status public.submission_status not null default 'pending',
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references public.profiles(id)
);

-- Immutable score ledger: score is calculated from events, not edited directly.
create table public.score_events (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.profiles(id) on delete cascade,
  points integer not null check (points between -100 and 100),
  reason text not null check (char_length(reason) between 2 and 240),
  submission_id uuid references public.submissions(id) on delete set null,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now()
);

create table public.gifts (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  description text not null default '',
  points_required integer not null check (points_required >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create or replace function public.is_admin()
returns boolean language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin' and status = 'approved'
  );
$$;

create or replace function public.member_score(member uuid)
returns bigint language sql stable security definer
set search_path = public
as $$
  select coalesce(sum(points),0) from public.score_events where member_id = member;
$$;

-- New signups become pending members. Admin approval is required before leaderboard visibility.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer
set search_path = public
as $$
declare
  chosen_name text;
  chosen_avatar integer;
begin
  chosen_name := coalesce(nullif(trim(new.raw_user_meta_data->>'display_name'),''), split_part(new.email,'@',1));
  chosen_avatar := coalesce((new.raw_user_meta_data->>'avatar_id')::integer,0);
  insert into public.profiles(id,display_name,avatar_id)
  values(new.id,left(chosen_name,24),greatest(0,least(28,chosen_avatar)));
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_family_karma on auth.users;
create trigger on_auth_user_created_family_karma
after insert on auth.users
for each row execute procedure public.handle_new_user();

alter table public.profiles enable row level security;
alter table public.tasks enable row level security;
alter table public.submissions enable row level security;
alter table public.score_events enable row level security;
alter table public.gifts enable row level security;

-- Profiles: all approved family members can see each other; users can see their own pending profile.
create policy "profiles visible to family" on public.profiles
for select to authenticated
using (status = 'approved' or id = auth.uid() or public.is_admin());

create policy "users can request membership" on public.profiles
for insert to authenticated
with check (id = auth.uid() and role = 'member' and status = 'pending');

create policy "members can update own pending name and avatar" on public.profiles
for update to authenticated
using (id = auth.uid() and status = 'pending' and role = 'member')
with check (id = auth.uid() and status = 'pending' and role = 'member');

create policy "admins manage profiles" on public.profiles
for all to authenticated
using (public.is_admin()) with check (public.is_admin());

create policy "approved members read active tasks" on public.tasks
for select to authenticated
using ((active and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='approved')) or public.is_admin());
create policy "admins manage tasks" on public.tasks
for all to authenticated using (public.is_admin()) with check (public.is_admin());

create policy "members read own submissions" on public.submissions
for select to authenticated
using (member_id=auth.uid() or public.is_admin());
create policy "approved members create submissions" on public.submissions
for insert to authenticated
with check (member_id=auth.uid() and status='pending' and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='approved'));
create policy "admins review submissions" on public.submissions
for update to authenticated using (public.is_admin()) with check (public.is_admin());

create policy "approved members read score ledger" on public.score_events
for select to authenticated
using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='approved') or public.is_admin());
create policy "admins write score events" on public.score_events
for insert to authenticated with check (public.is_admin() and created_by=auth.uid());
-- No update/delete policies: score history is append-only.

create policy "approved members read gifts" on public.gifts
for select to authenticated
using ((active and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='approved')) or public.is_admin());
create policy "admins manage gifts" on public.gifts
for all to authenticated using (public.is_admin()) with check (public.is_admin());

insert into public.tasks(title,description,points) values
('Помоги по дому','Без напоминаний и просьб',10),
('Поддержи брата или сестру','Помоги кому-нибудь из семьи',8),
('Сдержи обещание','Сделай то, что обещал',5),
('Добрый поступок дня','Удиви семью хорошим поступком',5)
on conflict do nothing;

insert into public.gifts(title,description,points_required) values
('Маленький сюрприз','Первый подарок за старания',30),
('Особенный подарок','Для тех, кто действительно постарался',75),
('Главный подарок сезона','Награда лидеру семейного сезона',120)
on conflict do nothing;

-- После регистрации своего аккаунта назначьте его администратором:
-- update public.profiles set role='admin', status='approved' where id='ВАШ_AUTH_USER_UUID';


-- Private gift wishlists: visible only to the author and the administrator.
create table if not exists public.wishlists (
  member_id uuid primary key references public.profiles(id) on delete cascade,
  wishes text not null default '' check (char_length(wishes) <= 1200),
  updated_at timestamptz not null default now()
);
alter table public.wishlists enable row level security;
revoke all on public.wishlists from anon, authenticated;
grant select, insert, update on public.wishlists to authenticated;
create policy "members and admin read wishlists" on public.wishlists
for select to authenticated using (member_id=auth.uid() or public.is_admin());
create policy "approved members create own wishlist" on public.wishlists
for insert to authenticated with check (member_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='approved'));
create policy "approved members update own wishlist" on public.wishlists
for update to authenticated using (member_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='approved'))
with check (member_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='approved'));


-- RLS query-planning improvements: cache auth helpers once per statement.
drop policy if exists "approved members read gifts" on public.gifts;
create policy "approved members read gifts" on public.gifts
for select to authenticated
using ((active and exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.status='approved')) or (select public.is_admin()));

drop policy if exists "members can update own pending profile" on public.profiles;
create policy "members can update own pending profile" on public.profiles
for update to authenticated
using (id=(select auth.uid()) and status='pending' and role='member')
with check (id=(select auth.uid()) and status='pending' and role='member');

drop policy if exists "profiles visible to family" on public.profiles;
create policy "profiles visible to family" on public.profiles
for select to authenticated
using (status='approved' or id=(select auth.uid()) or (select public.is_admin()));

drop policy if exists "admins write score events" on public.score_events;
create policy "admins write score events" on public.score_events
for insert to authenticated
with check ((select public.is_admin()) and created_by=(select auth.uid()));

drop policy if exists "approved members read score ledger" on public.score_events;
create policy "approved members read score ledger" on public.score_events
for select to authenticated
using (exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.status='approved') or (select public.is_admin()));

drop policy if exists "approved members create submissions" on public.submissions;
create policy "approved members create submissions" on public.submissions
for insert to authenticated
with check (member_id=(select auth.uid()) and status='pending' and exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.status='approved'));

drop policy if exists "members read own submissions" on public.submissions;
create policy "members read own submissions" on public.submissions
for select to authenticated
using (member_id=(select auth.uid()) or (select public.is_admin()));

drop policy if exists "approved members read active tasks" on public.tasks;
create policy "approved members read active tasks" on public.tasks
for select to authenticated
using ((active and exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.status='approved')) or (select public.is_admin()));

create index if not exists profile_change_requests_reviewed_by_idx on public.profile_change_requests(reviewed_by);
create index if not exists profiles_reviewed_by_idx on public.profiles(reviewed_by);
create index if not exists score_events_created_by_idx on public.score_events(created_by);
create index if not exists submissions_reviewed_by_idx on public.submissions(reviewed_by);
create index if not exists submissions_task_id_idx on public.submissions(task_id);


-- Least-privilege admin policies. The admin UI only needs profile updates;
-- task and gift management is split by operation instead of broad FOR ALL.
drop policy if exists "admins manage gifts" on public.gifts;
create policy "admins insert gifts" on public.gifts for insert to authenticated with check ((select public.is_admin()));
create policy "admins update gifts" on public.gifts for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));
create policy "admins delete gifts" on public.gifts for delete to authenticated using ((select public.is_admin()));

drop policy if exists "admins manage tasks" on public.tasks;
create policy "admins insert tasks" on public.tasks for insert to authenticated with check ((select public.is_admin()));
create policy "admins update tasks" on public.tasks for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));
create policy "admins delete tasks" on public.tasks for delete to authenticated using ((select public.is_admin()));

drop policy if exists "admins manage profiles" on public.profiles;
create policy "admins update profiles" on public.profiles for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));
drop policy if exists "members can update own pending profile" on public.profiles;
