-- 微光聊天室 V3 / Supabase SQL setup
-- Run the entire file once in Supabase Dashboard > SQL Editor.
create extension if not exists pgcrypto;
create extension if not exists pg_cron;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '新朋友',
  avatar_emoji text not null default '☁️',
  created_at timestamptz not null default now()
);

create table if not exists public.rooms (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 48),
  is_group boolean not null default false,
  owner_id uuid not null references auth.users(id) on delete cascade,
  background text not null default '#fffdfa',
  created_at timestamptz not null default now()
);

create table if not exists public.room_members (
  room_id uuid not null references public.rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'member' check (role in ('owner','member')),
  joined_at timestamptz not null default now(),
  primary key(room_id,user_id)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 4000),
  created_at timestamptz not null default now()
);
create index if not exists messages_room_created_idx on public.messages(room_id,created_at);

create table if not exists public.message_reads (
  message_id uuid not null references public.messages(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  read_at timestamptz not null default now(),
  primary key(message_id,user_id)
);

create table if not exists public.room_invites (
  token text primary key,
  room_id uuid not null references public.rooms(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete cascade,
  expires_at timestamptz not null default now() + interval '7 days',
  max_uses integer not null default 30,
  uses integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.scheduled_messages (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 4000),
  scheduled_at timestamptz not null,
  created_at timestamptz not null default now()
);
create index if not exists scheduled_due_idx on public.scheduled_messages(scheduled_at);

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
begin
  insert into public.profiles(id,display_name)
  values(new.id,coalesce(nullif(new.raw_user_meta_data->>'display_name',''),split_part(new.email,'@',1)))
  on conflict(id) do nothing;
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
for each row execute procedure public.handle_new_user();

create or replace function public.is_room_member(p_room_id uuid)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
  select exists(select 1 from public.room_members rm where rm.room_id=p_room_id and rm.user_id=auth.uid());
$$;

create or replace function public.can_view_message(p_message_id uuid,p_room_id uuid,p_sender_id uuid)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
 select public.is_room_member(p_room_id) and (
   p_sender_id=auth.uid() or not exists(
     select 1 from public.message_reads mr
     where mr.message_id=p_message_id and mr.user_id=auth.uid()
       and mr.read_at < now()-interval '24 hours'
   )
 );
$$;

create or replace function public.create_room(p_name text,p_is_group boolean default false)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare rid uuid;
begin
 if auth.uid() is null then raise exception '請先登入'; end if;
 if length(trim(p_name)) not between 1 and 48 then raise exception '聊天室名稱需為 1 至 48 字'; end if;
 insert into public.rooms(name,is_group,owner_id) values(trim(p_name),coalesce(p_is_group,false),auth.uid()) returning id into rid;
 insert into public.room_members(room_id,user_id,role) values(rid,auth.uid(),'owner');
 return rid;
end $$;

create or replace function public.create_room_invite(p_room_id uuid)
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare t text;
begin
 if not public.is_room_member(p_room_id) then raise exception '你不是此聊天室成員'; end if;
 t:=encode(gen_random_bytes(24),'hex');
 insert into public.room_invites(token,room_id,created_by) values(t,p_room_id,auth.uid());
 return t;
end $$;

create or replace function public.join_room_with_invite(p_token text)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare inv public.room_invites%rowtype;
begin
 if auth.uid() is null then raise exception '請先登入'; end if;
 select * into inv from public.room_invites where token=p_token for update;
 if not found or inv.expires_at<now() or inv.uses>=inv.max_uses then raise exception '邀請連結已失效'; end if;
 if not exists(select 1 from public.room_members where room_id=inv.room_id and user_id=auth.uid()) then
   if not (select is_group from public.rooms where id=inv.room_id)
      and (select count(*) from public.room_members where room_id=inv.room_id) >= 2 then
     raise exception '這個雙人聊天室已經有兩位成員';
   end if;
   insert into public.room_members(room_id,user_id,role) values(inv.room_id,auth.uid(),'member');
   update public.room_invites set uses=uses+1 where token=p_token;
 end if;
 return inv.room_id;
end $$;

create or replace function public.mark_room_read(p_room_id uuid)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if not public.is_room_member(p_room_id) then raise exception '你不是此聊天室成員'; end if;
 insert into public.message_reads(message_id,user_id,read_at)
 select m.id,auth.uid(),now() from public.messages m
 where m.room_id=p_room_id and m.sender_id<>auth.uid()
 on conflict(message_id,user_id) do nothing;
end $$;

create or replace function public.publish_due_scheduled_messages()
returns integer language plpgsql security definer set search_path=public,pg_temp as $$
declare n integer;
begin
 with due as (
   delete from public.scheduled_messages
   where scheduled_at<=now()
   returning room_id,sender_id,body
 ), sent as (
   insert into public.messages(room_id,sender_id,body)
   select room_id,sender_id,body from due
   returning id
 )
 select count(*) into n from sent;
 return n;
end $$;

-- RLS
alter table public.profiles enable row level security;
alter table public.rooms enable row level security;
alter table public.room_members enable row level security;
alter table public.messages enable row level security;
alter table public.message_reads enable row level security;
alter table public.room_invites enable row level security;
alter table public.scheduled_messages enable row level security;

drop policy if exists "profiles visible to signed in users" on public.profiles;
create policy "profiles visible to signed in users" on public.profiles for select to authenticated using (true);
drop policy if exists "users update own profile" on public.profiles;
create policy "users update own profile" on public.profiles for update to authenticated using (id=auth.uid()) with check (id=auth.uid());

drop policy if exists "members read rooms" on public.rooms;
create policy "members read rooms" on public.rooms for select to authenticated using (public.is_room_member(id));
drop policy if exists "members update room background" on public.rooms;
create policy "members update room background" on public.rooms for update to authenticated using (public.is_room_member(id)) with check (public.is_room_member(id));
drop policy if exists "owner delete room" on public.rooms;
create policy "owner delete room" on public.rooms for delete to authenticated using (owner_id=auth.uid());

drop policy if exists "members read membership" on public.room_members;
create policy "members read membership" on public.room_members for select to authenticated using (public.is_room_member(room_id));
drop policy if exists "members read messages" on public.messages;
create policy "members read messages" on public.messages for select to authenticated using (public.can_view_message(id,room_id,sender_id));
drop policy if exists "members send messages" on public.messages;
create policy "members send messages" on public.messages for insert to authenticated with check (sender_id=auth.uid() and public.is_room_member(room_id));

drop policy if exists "users read own message reads" on public.message_reads;
create policy "users read own message reads" on public.message_reads for select to authenticated using (user_id=auth.uid());

drop policy if exists "members create scheduled messages" on public.scheduled_messages;
create policy "members create scheduled messages" on public.scheduled_messages for insert to authenticated with check (sender_id=auth.uid() and public.is_room_member(room_id) and scheduled_at>now());
drop policy if exists "users read own scheduled messages" on public.scheduled_messages;
create policy "users read own scheduled messages" on public.scheduled_messages for select to authenticated using (sender_id=auth.uid());
drop policy if exists "users cancel own scheduled messages" on public.scheduled_messages;
create policy "users cancel own scheduled messages" on public.scheduled_messages for delete to authenticated using (sender_id=auth.uid());

-- Grants required by the Data API
grant usage on schema public to authenticated;
grant select,update on public.profiles to authenticated;
grant select,update,delete on public.rooms to authenticated;
grant select on public.room_members to authenticated;
grant select,insert on public.messages to authenticated;
grant select on public.message_reads to authenticated;
grant select,insert,delete on public.scheduled_messages to authenticated;
grant execute on function public.create_room(text,boolean) to authenticated;
grant execute on function public.create_room_invite(uuid) to authenticated;
grant execute on function public.join_room_with_invite(text) to authenticated;
grant execute on function public.mark_room_read(uuid) to authenticated;

-- Add messages to Realtime publication (ignore if already present).
do $$ begin
  alter publication supabase_realtime add table public.messages;
exception when duplicate_object then null;
when undefined_object then null;
end $$;

-- Cloud scheduler: run once every minute. Check Dashboard > Integrations > Cron for job status.
select cron.schedule(
  'guang-chat-send-scheduled-messages',
  '* * * * *',
  $$ select public.publish_due_scheduled_messages(); $$
);


-- Lock down function execution. Security-definer helpers must not be callable by anonymous visitors.
revoke all on function public.handle_new_user() from public, anon, authenticated;
revoke all on function public.is_room_member(uuid) from public, anon;
revoke all on function public.can_view_message(uuid,uuid,uuid) from public, anon;
revoke all on function public.publish_due_scheduled_messages() from public, anon, authenticated;
revoke all on function public.create_room(text,boolean) from public, anon;
revoke all on function public.create_room_invite(uuid) from public, anon;
revoke all on function public.join_room_with_invite(text) from public, anon;
revoke all on function public.mark_room_read(uuid) from public, anon;
grant execute on function public.create_room(text,boolean) to authenticated;
grant execute on function public.create_room_invite(uuid) to authenticated;
grant execute on function public.join_room_with_invite(text) to authenticated;
grant execute on function public.mark_room_read(uuid) to authenticated;

-- Limit profile and room updates to the exact fields used by the app.
revoke update on public.profiles from authenticated;
grant update(display_name,avatar_emoji) on public.profiles to authenticated;
revoke update on public.rooms from authenticated;
grant update(background) on public.rooms to authenticated;

-- Policy helper functions are needed by authenticated RLS checks.
grant execute on function public.is_room_member(uuid) to authenticated;
grant execute on function public.can_view_message(uuid,uuid,uuid) to authenticated;
