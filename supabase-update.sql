-- ونس v4: شغّل الملف ده كله مرة واحدة في Supabase > SQL Editor > Run
-- (آمن لو شغلته أكتر من مرة)

-- 1) الملفات والصور والفيديوهات في الرسائل
alter table public.messages add column if not exists kind text not null default 'text';
alter table public.messages add column if not exists file_path text;
alter table public.messages add column if not exists file_name text;
alter table public.messages add column if not exists file_size bigint;
alter table public.messages add column if not exists mime text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'messages_kind_check') then
    alter table public.messages add constraint messages_kind_check check (kind in ('text','image','video','file'));
  end if;
end $$;

drop policy if exists "msg insert" on public.messages;
create policy "msg insert" on public.messages for insert to authenticated
  with check (sender_id = auth.uid() and public.is_member(conversation_id)
              and (file_path is null or file_path like conversation_id::text || '/%'));
grant insert (conversation_id, body, kind, file_path, file_name, file_size, mime) on public.messages to authenticated;

-- 2) الكتم بمدة
alter table public.members add column if not exists muted_until timestamptz;
grant update (muted, muted_until) on public.members to authenticated;

-- 3) تخزين الملفات (مجاني، حد 25 ميجا للملف، خاص: الأعضاء بس)
insert into storage.buckets (id, name, public, file_size_limit)
values ('attachments', 'attachments', false, 26214400)
on conflict (id) do update set public = false, file_size_limit = 26214400;

drop policy if exists "att read" on storage.objects;
drop policy if exists "att insert" on storage.objects;
create policy "att read" on storage.objects for select to authenticated
  using (bucket_id = 'attachments' and public.is_member(((storage.foldername(name))[1])::uuid));
create policy "att insert" on storage.objects for insert to authenticated
  with check (bucket_id = 'attachments' and public.is_member(((storage.foldername(name))[1])::uuid));
