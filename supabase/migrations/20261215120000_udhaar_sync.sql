-- Kharcha Book 1.22.0: udhaar (money lent and borrowed) syncs record by record.
-- Before this, udhaar only travelled inside the whole settings blob (entry_settings), where the
-- newest blob wins as a whole. Now each udhaar record has its own row, newest updatedAt wins per
-- record, and the owner's assistant can add, part-settle, settle and delete udhaar with kb_udhaar_*.

create table if not exists public.udhaar (
  email      text not null check (email = lower(email) and email like '%@%'),
  id         text not null check (length(id) between 1 and 100),
  data       jsonb not null check (jsonb_typeof(data) = 'object' and pg_column_size(data) < 16000),
  updated_at bigint not null default 0,
  rev        bigint not null default nextval('public.entries_rev_seq'),
  created_at timestamptz not null default now(),
  primary key (email, id)
);
create index if not exists udhaar_email_rev on public.udhaar (email, rev);
alter table public.udhaar enable row level security;
revoke all on public.udhaar from anon, authenticated;

-- Seed from the udhaar already inside synced settings blobs.
insert into public.udhaar (email, id, data, updated_at)
select s.email, u.key, u.value || jsonb_build_object('id', u.key),
       greatest(public._ms(u.value->'updatedAt'), public._ms(u.value->'createdAt'), 1)
  from public.entry_settings s,
       jsonb_each(case when jsonb_typeof(s.data->'udhaar') = 'object' then s.data->'udhaar' else '{}'::jsonb end) u
 where jsonb_typeof(u.value) = 'object'
on conflict (email, id) do nothing;

-- App: push changed udhaar records, pull everything changed since p_since. Uses the sync key
-- that sync_entries() hands out, so it runs right after sync_entries in the same sync.
create or replace function public.sync_udhaar(
  p_key   text,
  p_items jsonb default '[]'::jsonb,
  p_since bigint default 0)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare e text; it jsonb; lim int := 1000; out_items jsonb; maxrev bigint; n int;
begin
  if p_key ~ '^[a-f0-9]{64}$' then select email into e from sync_keys where key = p_key; end if;
  if e is null then raise exception 'bad key'; end if;
  if p_items is not null and jsonb_typeof(p_items) = 'array' then
    if jsonb_array_length(p_items) > 500 then raise exception 'too many items'; end if;
    for it in select value from jsonb_array_elements(p_items) loop
      continue when jsonb_typeof(it) <> 'object' or coalesce(it->>'id', '') = '';
      insert into udhaar as x (email, id, data, updated_at)
        values (e, it->>'id', it, _ms(it->'updatedAt'))
      on conflict (email, id) do update
        set data = excluded.data, updated_at = excluded.updated_at, rev = nextval('public.entries_rev_seq')
        where x.updated_at < excluded.updated_at;
    end loop;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('d', data, 'u', updated_at, 'r', rev) order by rev), '[]'::jsonb),
         max(rev), count(*)
    into out_items, maxrev, n
    from (select data, updated_at, rev from udhaar
           where email = e and rev > coalesce(p_since, 0) order by rev limit lim) s;
  return jsonb_build_object('email', e, 'items', out_items, 'more', n >= lim,
                            'rev', greatest(coalesce(maxrev, 0), coalesce(p_since, 0)));
end $$;
revoke all on function public.sync_udhaar(text, jsonb, bigint) from public;
grant execute on function public.sync_udhaar(text, jsonb, bigint) to anon, authenticated;

-- ---------- For the owner's assistant only (database role, never from the app) ----------

create or replace function public._kb_now_ms() returns bigint language sql volatile set search_path = public as
$$ select floor(extract(epoch from clock_timestamp()) * 1000)::bigint $$;

create or replace function public._kb_ud_left(d jsonb) returns numeric language sql immutable set search_path = public as $$
  select case when coalesce(d->>'done', '') = 'true' then 0
              else greatest(0, coalesce((d->>'amount')::numeric, 0) - coalesce((
                select sum(coalesce((p.value->>'amount')::numeric, 0))
                  from jsonb_each(case when jsonb_typeof(d->'pays') = 'object' then d->'pays' else '{}'::jsonb end) p), 0)) end
$$;

-- Find one open udhaar by id, or by person name (case-insensitive; exact name first, then partial).
create or replace function public._kb_ud_find(p_email text, p_who text, p_dir text default null)
returns text language plpgsql stable set search_path = public as $$
declare e text := lower(trim(p_email)); w text := lower(trim(p_who)); ids text[];
begin
  if exists (select 1 from udhaar where email = e and id = trim(p_who)) then return trim(p_who); end if;
  select array_agg(id order by updated_at desc) into ids from udhaar
   where email = e and coalesce(data->>'removed', '') <> 'true' and _kb_ud_left(data) > 0
     and (p_dir is null or coalesce(data->>'dir', 'gave') = p_dir)
     and lower(trim(data->>'person')) = w;
  if ids is null then
    select array_agg(id order by updated_at desc) into ids from udhaar
     where email = e and coalesce(data->>'removed', '') <> 'true' and _kb_ud_left(data) > 0
       and (p_dir is null or coalesce(data->>'dir', 'gave') = p_dir)
       and lower(data->>'person') like '%' || w || '%';
  end if;
  if ids is null then raise exception 'no open udhaar for "%"', p_who; end if;
  if array_length(ids, 1) > 1 then
    raise exception 'more than one open udhaar matches "%": use one of these ids: %', p_who, array_to_string(ids, ', ');
  end if;
  return ids[1];
end $$;

create or replace function public._kb_ud_put(p_email text, p_id text, p_data jsonb)
returns jsonb language plpgsql set search_path = public as $$
declare t bigint := _kb_now_ms(); d jsonb := p_data || jsonb_build_object('id', p_id, 'updatedAt', t);
begin
  insert into udhaar as x (email, id, data, updated_at) values (lower(trim(p_email)), p_id, d, t)
  on conflict (email, id) do update set data = excluded.data, updated_at = excluded.updated_at,
    rev = nextval('public.entries_rev_seq');
  return d || jsonb_build_object('left', _kb_ud_left(d));
end $$;

-- Open (and, with p_all, settled) udhaar of a user, with what is still left.
create or replace function public.kb_udhaar_list(p_email text, p_all boolean default false)
returns table (id text, person text, dir text, amount numeric, returned numeric, left_amount numeric,
               date text, due text, note text, settled boolean)
language sql stable set search_path = public as $$
  select u.id, u.data->>'person', coalesce(u.data->>'dir', 'gave'), (u.data->>'amount')::numeric,
         (u.data->>'amount')::numeric - _kb_ud_left(u.data),
         _kb_ud_left(u.data), u.data->>'date', nullif(u.data->>'due', ''), nullif(u.data->>'note', ''),
         _kb_ud_left(u.data) = 0
    from udhaar u
   where u.email = lower(trim(p_email)) and coalesce(u.data->>'removed', '') <> 'true'
     and (p_all or _kb_ud_left(u.data) > 0)
   order by u.data->>'date' desc
$$;

-- Add: p_dir 'gave' (I lent money, to get back) or 'took' (I borrowed, to pay back).
create or replace function public.kb_udhaar_add(p_email text, p_person text, p_amount numeric,
  p_dir text default 'gave', p_date date default null, p_due date default null, p_note text default '')
returns jsonb language plpgsql set search_path = public as $$
declare e text := lower(trim(p_email)); t bigint := _kb_now_ms(); i text;
begin
  if not exists (select 1 from sync_keys where email = e) then raise exception 'cloud sync is not on for %', e; end if;
  if coalesce(trim(p_person), '') = '' then raise exception 'need a person'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'amount must be > 0'; end if;
  if p_dir not in ('gave', 'took') then raise exception 'p_dir must be gave or took'; end if;
  i := 'cu' || to_hex(t) || substr(md5(random()::text), 1, 6);
  return _kb_ud_put(e, i, jsonb_build_object('person', trim(p_person), 'dir', p_dir, 'amount', round(p_amount, 2),
    'date', to_char(coalesce(p_date, (now() at time zone 'Asia/Kolkata')::date), 'YYYY-MM-DD'),
    'due', coalesce(to_char(p_due, 'YYYY-MM-DD'), ''), 'note', coalesce(p_note, ''),
    'pays', '{}'::jsonb, 'done', false, 'createdAt', t, 'source', 'Claude'));
end $$;

-- Part (or full) money back: records a payment; when nothing is left it shows as settled.
create or replace function public.kb_udhaar_pay(p_email text, p_who text, p_amount numeric,
  p_date date default null, p_dir text default null)
returns jsonb language plpgsql set search_path = public as $$
declare e text := lower(trim(p_email)); i text := _kb_ud_find(p_email, p_who, p_dir); d jsonb; l numeric; pid text;
begin
  if p_amount is null or p_amount <= 0 then raise exception 'amount must be > 0'; end if;
  select data into d from udhaar where email = e and id = i;
  l := _kb_ud_left(d);
  pid := 'cp' || to_hex(_kb_now_ms()) || substr(md5(random()::text), 1, 4);
  d := jsonb_set(d, '{pays}', coalesce(case when jsonb_typeof(d->'pays') = 'object' then d->'pays' end, '{}'::jsonb)
         || jsonb_build_object(pid, jsonb_build_object('id', pid, 'amount', round(least(p_amount, l), 2),
              'date', to_char(coalesce(p_date, (now() at time zone 'Asia/Kolkata')::date), 'YYYY-MM-DD'))));
  return _kb_ud_put(e, i, d);
end $$;

-- Fully settled (all money back / paid back).
create or replace function public.kb_udhaar_settle(p_email text, p_who text, p_dir text default null)
returns jsonb language plpgsql set search_path = public as $$
declare e text := lower(trim(p_email)); i text := _kb_ud_find(p_email, p_who, p_dir); d jsonb;
begin
  select data into d from udhaar where email = e and id = i;
  return _kb_ud_put(e, i, d || jsonb_build_object('done', true,
    'doneAt', to_char((now() at time zone 'Asia/Kolkata')::date, 'YYYY-MM-DD')));
end $$;

-- Delete (entered by mistake). Kept as a tombstone so it does not come back from a phone.
create or replace function public.kb_udhaar_delete(p_email text, p_who text, p_dir text default null)
returns jsonb language plpgsql set search_path = public as $$
declare e text := lower(trim(p_email)); i text := _kb_ud_find(p_email, p_who, p_dir); d jsonb;
begin
  select data into d from udhaar where email = e and id = i;
  return _kb_ud_put(e, i, d || jsonb_build_object('removed', true));
end $$;

revoke all on function public._kb_now_ms(), public._kb_ud_left(jsonb), public._kb_ud_find(text, text, text),
  public._kb_ud_put(text, text, jsonb), public.kb_udhaar_list(text, boolean),
  public.kb_udhaar_add(text, text, numeric, text, date, date, text),
  public.kb_udhaar_pay(text, text, numeric, date, text), public.kb_udhaar_settle(text, text, text),
  public.kb_udhaar_delete(text, text, text)
  from public, anon, authenticated;
