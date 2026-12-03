-- Kharcha Book cloud sync (opt-in per phone).
-- Entries and settings are kept per Google email. The app never reads these tables directly:
-- RLS is on with no policies, and the app goes through sync_entries(), which checks the
-- Google sign-in token with Google (via _g_email) or a private per-user sync key.

create sequence if not exists public.entries_rev_seq;

create table if not exists public.sync_keys (
  email      text primary key check (email = lower(email) and email like '%@%'),
  key        text not null unique check (key ~ '^[a-f0-9]{64}$'),
  created_at timestamptz not null default now(),
  last_sync  timestamptz
);

create table if not exists public.entries (
  email      text not null check (email = lower(email) and email like '%@%'),
  id         text not null check (length(id) between 1 and 100),
  data       jsonb not null check (jsonb_typeof(data) = 'object' and pg_column_size(data) < 16000),
  updated_at bigint not null default 0,          -- app's updatedAt (ms); newest wins
  deleted    boolean not null default false,     -- in the app's Recently deleted
  purged     boolean not null default false,     -- deleted for good (tombstone)
  rev        bigint not null default nextval('public.entries_rev_seq'),  -- change cursor
  created_at timestamptz not null default now(),
  primary key (email, id)
);
create index if not exists entries_email_rev on public.entries (email, rev);

create table if not exists public.entry_settings (
  email      text primary key check (email = lower(email) and email like '%@%'),
  data       jsonb not null check (jsonb_typeof(data) = 'object' and pg_column_size(data) < 200000),
  updated_at bigint not null default 0,
  rev        bigint not null default nextval('public.entries_rev_seq')
);

alter table public.sync_keys      enable row level security;
alter table public.entries        enable row level security;
alter table public.entry_settings enable row level security;
revoke all on public.sync_keys, public.entries, public.entry_settings from anon, authenticated;

create or replace function public._ms(v jsonb)
returns bigint language sql immutable set search_path = public as $$
  select case when jsonb_typeof(v) = 'number' and (v::text)::numeric between 0 and 1e15
              then floor((v::text)::numeric)::bigint
              when jsonb_typeof(v) = 'string' and v #>> '{}' ~ '^\d{1,15}(\.\d+)?$'
              then floor((v #>> '{}')::numeric)::bigint
              else 0 end
$$;

-- Push changed entries (and settings), pull everything changed since p_since.
-- Sign in with p_token (Google access token) once; it returns a key to use after that.
create or replace function public.sync_entries(
  p_token    text  default null,
  p_key      text  default null,
  p_items    jsonb default '[]'::jsonb,
  p_settings jsonb default null,
  p_since    bigint default 0)
returns jsonb
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  e text; k text; it jsonb; lim int := 1000;
  out_items jsonb; out_set jsonb; maxrev bigint; n int; more boolean;
begin
  if coalesce(p_token, '') <> '' then
    e := _g_email(p_token);
    insert into sync_keys(email, key) values (e, encode(gen_random_bytes(32), 'hex'))
      on conflict (email) do nothing;
  elsif p_key ~ '^[a-f0-9]{64}$' then
    select email into e from sync_keys where key = p_key;
  end if;
  if e is null then raise exception 'bad key'; end if;
  update sync_keys set last_sync = now() where email = e returning key into k;

  if p_items is not null and jsonb_typeof(p_items) = 'array' then
    if jsonb_array_length(p_items) > 500 then raise exception 'too many items'; end if;
    for it in select value from jsonb_array_elements(p_items) loop
      continue when jsonb_typeof(it) <> 'object' or coalesce(it->>'id', '') = '';
      insert into entries as x (email, id, data, updated_at, deleted, purged)
        values (e, it->>'id', it, _ms(it->'updatedAt'),
                coalesce(it->>'deleted', '') = 'true', coalesce(it->>'purged', '') = 'true')
      on conflict (email, id) do update
        set data = excluded.data, updated_at = excluded.updated_at,
            deleted = excluded.deleted, purged = excluded.purged,
            rev = nextval('public.entries_rev_seq')
        where x.updated_at < excluded.updated_at;
    end loop;
  end if;

  if p_settings is not null and jsonb_typeof(p_settings) = 'object' then
    insert into entry_settings as x (email, data, updated_at)
      values (e, p_settings, _ms(p_settings->'_u'))
    on conflict (email) do update
      set data = excluded.data, updated_at = excluded.updated_at,
          rev = nextval('public.entries_rev_seq')
      where x.updated_at < excluded.updated_at;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('d', data, 'u', updated_at, 'r', rev) order by rev), '[]'::jsonb),
         max(rev), count(*)
    into out_items, maxrev, n
    from (select data, updated_at, rev from entries
           where email = e and rev > coalesce(p_since, 0) order by rev limit lim) s;
  more := n >= lim;
  select jsonb_build_object('d', data, 'u', updated_at, 'r', rev) into out_set
    from entry_settings where email = e and rev > coalesce(p_since, 0);

  return jsonb_build_object(
    'email', e, 'key', k, 'items', out_items, 'settings', out_set, 'more', more,
    'rev', case when more then maxrev
                else greatest(coalesce(maxrev, 0), coalesce((out_set->>'r')::bigint, 0), coalesce(p_since, 0)) end);
end $$;

revoke all on function public.sync_entries(text, text, jsonb, jsonb, bigint) from public;
grant execute on function public.sync_entries(text, text, jsonb, jsonb, bigint) to anon, authenticated;

-- For the owner's assistant only (run with the database's own role, never from the app):
-- add one entry for a user who has cloud sync on. It reaches the phone on its next sync.
--   select kb_add_entry('someone@gmail.com',
--     '{"date":"2026-12-03","amount":118,"cat":"<category id>","desc":"Rapido bike"}');
create or replace function public.kb_add_entry(p_email text, p_entry jsonb)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  e text := lower(trim(p_email));
  now_ms bigint := floor(extract(epoch from clock_timestamp()) * 1000)::bigint;
  i text; d jsonb;
begin
  if not exists (select 1 from sync_keys where email = e) then
    raise exception 'cloud sync is not on for %', e; end if;
  if jsonb_typeof(p_entry) <> 'object' or coalesce(p_entry->>'date', '') !~ '^\d{4}-\d{2}-\d{2}$'
     or jsonb_typeof(p_entry->'amount') <> 'number' or (p_entry->>'amount')::numeric <= 0
     or coalesce(p_entry->>'desc', '') = '' then
    raise exception 'need date (YYYY-MM-DD), amount (> 0) and desc'; end if;
  i := coalesce(nullif(p_entry->>'id', ''), 'cl' || to_hex(now_ms) || substr(md5(random()::text), 1, 6));
  d := jsonb_build_object('type', 'expense', 'status', 'posted', 'tags', '[]'::jsonb, 'notes', '',
                          'source', 'Claude', 'createdAt', now_ms)
       || (p_entry - 'id' - 'updatedAt' - 'deleted' - 'purged')
       || jsonb_build_object('id', i, 'updatedAt', now_ms);
  insert into entries as x (email, id, data, updated_at)
    values (e, i, d, now_ms)
  on conflict (email, id) do update
    set data = excluded.data, updated_at = excluded.updated_at, deleted = false, purged = false,
        rev = nextval('public.entries_rev_seq');
  return d;
end $$;

revoke all on function public.kb_add_entry(text, jsonb) from public, anon, authenticated;
revoke all on function public._ms(jsonb) from public, anon, authenticated;
