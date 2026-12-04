-- شغّل الملف ده بس لو كنت شغلت supabase.sql القديم قبل كده (إضافة آخر ظهور)
alter table public.profiles add column if not exists last_seen timestamptz not null default now();

-- آخر ظهور: التطبيق بينده الدالة دي كل 45 ثانية
create or replace function public.touch_seen() returns void
language sql security definer set search_path = public as
$$ update public.profiles set last_seen = now() where id = auth.uid() $$;
revoke execute on function public.touch_seen() from public, anon;
grant execute on function public.touch_seen() to authenticated;
