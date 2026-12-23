-- SUA CABINE — Supabase schema
-- Execute no SQL Editor do projeto Supabase (ou aplique como migration).

create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  first_name text not null default '',
  last_name text not null default '',
  email text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.saved_photos (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  file_path text not null unique,
  file_name text not null,
  created_at timestamptz not null default now()
);

create index if not exists saved_photos_user_created_idx
  on public.saved_photos (user_id, created_at desc);

alter table public.profiles enable row level security;
alter table public.saved_photos enable row level security;

drop policy if exists "Users can view own profile" on public.profiles;
create policy "Users can view own profile"
  on public.profiles for select to authenticated
  using ((select auth.uid()) = id);

drop policy if exists "Users can update own profile" on public.profiles;
create policy "Users can update own profile"
  on public.profiles for update to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

drop policy if exists "Users can view own saved photos" on public.saved_photos;
create policy "Users can view own saved photos"
  on public.saved_photos for select to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists "Users can add own saved photos" on public.saved_photos;
create policy "Users can add own saved photos"
  on public.saved_photos for insert to authenticated
  with check ((select auth.uid()) = user_id);

drop policy if exists "Users can delete own saved photos" on public.saved_photos;
create policy "Users can delete own saved photos"
  on public.saved_photos for delete to authenticated
  using ((select auth.uid()) = user_id);

-- O perfil é criado automaticamente a partir dos metadados enviados no signUp.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, first_name, last_name, email)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'first_name', ''),
    coalesce(new.raw_user_meta_data ->> 'last_name', ''),
    new.email
  )
  on conflict (id) do update
    set first_name = excluded.first_name,
        last_name = excluded.last_name,
        email = excluded.email;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

-- Mantém o e-mail do perfil sincronizado se ele for alterado pelo Auth.
create or replace function public.handle_user_email_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.email is distinct from old.email then
    update public.profiles set email = new.email where id = new.id;
  end if;
  return new;
end;
$$;

drop trigger if exists on_auth_user_email_updated on auth.users;
create trigger on_auth_user_email_updated
  after update of email on auth.users
  for each row execute procedure public.handle_user_email_update();

-- Bucket privado. Os objetos devem ficar dentro da pasta cujo nome é o UUID do usuário.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('saved-photos', 'saved-photos', false, 20971520, array['image/png','image/jpeg'])
on conflict (id) do update set public = false;

drop policy if exists "Users can view own saved photo objects" on storage.objects;
create policy "Users can view own saved photo objects"
  on storage.objects for select to authenticated
  using (bucket_id = 'saved-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "Users can upload own saved photo objects" on storage.objects;
create policy "Users can upload own saved photo objects"
  on storage.objects for insert to authenticated
  with check (bucket_id = 'saved-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "Users can delete own saved photo objects" on storage.objects;
create policy "Users can delete own saved photo objects"
  on storage.objects for delete to authenticated
  using (bucket_id = 'saved-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
