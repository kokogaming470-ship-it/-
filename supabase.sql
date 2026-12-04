-- لمّة: شغّل الملف ده كله مرة واحدة في Supabase > SQL Editor
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text unique not null check (username ~ '^[a-z0-9_]{3,20}$'),
  display_name text not null check (char_length(display_name) between 1 and 40),
  color text not null default '#7c5cff',
  avatar text,
  last_seen timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create table public.conversations (
  id uuid primary key default gen_random_uuid(),
  is_group boolean not null default false,
  name text check (char_length(name) <= 60),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table public.members (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  muted boolean not null default false,
  primary key (conversation_id, user_id)
);
create table public.messages (
  id bigint generated always as identity primary key,
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index on public.messages (conversation_id, created_at desc);
create index on public.members (user_id);

create or replace function public.is_member(cid uuid) returns boolean
language sql security definer stable set search_path = public as
$$ select exists (select 1 from public.members where conversation_id = cid and user_id = auth.uid()) $$;

-- إنشاء بروفايل تلقائي عند التسجيل
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, username, display_name, color)
  values (new.id,
          lower(new.raw_user_meta_data->>'username'),
          left(coalesce(nullif(new.raw_user_meta_data->>'display_name',''), new.raw_user_meta_data->>'username'), 40),
          coalesce(new.raw_user_meta_data->>'color', '#7c5cff'));
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

alter table public.profiles enable row level security;
alter table public.conversations enable row level security;
alter table public.members enable row level security;
alter table public.messages enable row level security;

create policy "profiles read" on public.profiles for select to authenticated using (true);
create policy "profiles update own" on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
create policy "conv read" on public.conversations for select to authenticated using (public.is_member(id));
create policy "conv delete creator" on public.conversations for delete to authenticated using (created_by = auth.uid());
create policy "members read" on public.members for select to authenticated using (public.is_member(conversation_id));
create policy "members update own" on public.members for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "members leave" on public.members for delete to authenticated using (user_id = auth.uid());
create policy "msg read" on public.messages for select to authenticated using (public.is_member(conversation_id));
create policy "msg insert" on public.messages for insert to authenticated with check (sender_id = auth.uid() and public.is_member(conversation_id));

-- صلاحيات على مستوى العمود: المستخدم يعدّل بس اللي يخصه
revoke all on public.profiles, public.conversations, public.members, public.messages from anon, authenticated;
grant select on public.profiles, public.conversations, public.members, public.messages to authenticated;
grant update (display_name, color, avatar) on public.profiles to authenticated;
grant update (muted) on public.members to authenticated;
grant delete on public.conversations, public.members to authenticated;
grant insert (conversation_id, body) on public.messages to authenticated;

create or replace function public.start_dm(other uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare cid uuid;
begin
  if auth.uid() is null or other = auth.uid() or not exists (select 1 from profiles where id = other) then
    raise exception 'invalid';
  end if;
  select c.id into cid from conversations c
   where not c.is_group
     and exists (select 1 from members m where m.conversation_id = c.id and m.user_id = auth.uid())
     and exists (select 1 from members m where m.conversation_id = c.id and m.user_id = other)
   limit 1;
  if cid is null then
    insert into conversations (is_group, created_by) values (false, auth.uid()) returning id into cid;
    insert into members (conversation_id, user_id) values (cid, auth.uid()), (cid, other);
  end if;
  return cid;
end $$;

create or replace function public.create_group(gname text, ids uuid[]) returns uuid
language plpgsql security definer set search_path = public as $$
declare cid uuid;
begin
  if auth.uid() is null or char_length(coalesce(gname,'')) < 1 or array_length(ids,1) is null or array_length(ids,1) > 99 then
    raise exception 'invalid';
  end if;
  insert into conversations (is_group, name, created_by) values (true, left(gname,60), auth.uid()) returning id into cid;
  insert into members (conversation_id, user_id) values (cid, auth.uid());
  insert into members (conversation_id, user_id)
    select cid, p.id from profiles p where p.id = any(ids) and p.id <> auth.uid() on conflict do nothing;
  return cid;
end $$;
revoke execute on function public.start_dm(uuid), public.create_group(text, uuid[]) from public, anon;
grant execute on function public.start_dm(uuid), public.create_group(text, uuid[]) to authenticated;


-- آخر ظهور: التطبيق بينده الدالة دي كل 45 ثانية
create or replace function public.touch_seen() returns void
language sql security definer set search_path = public as
$$ update public.profiles set last_seen = now() where id = auth.uid() $$;
revoke execute on function public.touch_seen() from public, anon;
grant execute on function public.touch_seen() to authenticated;

alter publication supabase_realtime add table public.messages, public.members;
