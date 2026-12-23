-- Owner-editable settings, opening hours and closed dates.
-- The website and the booking functions read these tables, so changing a row changes the site.

create table if not exists public.site_settings (
  id int primary key default 1 check (id = 1),
  business_name text not null default '' check (char_length(business_name) <= 120),
  phone         text not null default '' check (char_length(phone) <= 40),
  email         text not null default '' check (char_length(email) <= 160),
  address_line1 text not null default '' check (char_length(address_line1) <= 160),
  address_line2 text not null default '' check (char_length(address_line2) <= 160),
  hero_eyebrow  text not null default '' check (char_length(hero_eyebrow) <= 160),
  hero_title    text not null default '' check (char_length(hero_title) <= 160),
  hero_text     text not null default '' check (char_length(hero_text) <= 600),
  about_1       text not null default '' check (char_length(about_1) <= 1200),
  about_2       text not null default '' check (char_length(about_2) <= 1200),
  booking_opens_on date not null default date '2027-01-01',
  max_days_ahead int not null default 365 check (max_days_ahead between 1 and 730),
  updated_at timestamptz not null default now()
);

create table if not exists public.business_hours (
  dow int primary key check (dow between 0 and 6),   -- 0 = Sunday
  open_min int not null check (open_min between 480 and 1260 and open_min % 30 = 0),
  close_min int not null check (close_min between 480 and 1260 and close_min % 30 = 0),
  closed boolean not null default false,
  check (close_min > open_min)
);

create table if not exists public.closures (
  on_date date primary key,
  reason text check (reason is null or char_length(reason) <= 200)
);

insert into public.site_settings
  (id, business_name, phone, email, address_line1, address_line2, hero_eyebrow, hero_title, hero_text, about_1, about_2)
values (1, 'Elite Nail & Spa', '410-571-8511', '', '167 Jennifer Rd', 'Annapolis, MD 21401',
  'Nail spa · 167 Jennifer Rd, Annapolis',
  'Clean, quiet, beautifully finished.',
  'Manicures, pedicures and gel work. Pick your services, choose a time, and you are booked in under a minute.',
  'Family-owned and proudly serving Annapolis since 2012 at 167-K Jennifer Road. We created a welcoming space where clients feel valued, relaxed and pampered.',
  'Cleanliness and comfort come first, with thoroughly sanitized tools and a peaceful spa setting. Our close-knit team takes pride in precise nail care and sincere service, and many clients return for the people as much as the nails.')
on conflict (id) do nothing;

insert into public.business_hours (dow, open_min, close_min) values
  (0, 540, 1020), (1, 540, 1170), (2, 540, 1170), (3, 540, 1170), (4, 540, 1170), (5, 540, 1170), (6, 540, 1140)
on conflict (dow) do nothing;

alter table public.site_settings enable row level security;
alter table public.business_hours enable row level security;
alter table public.closures enable row level security;

create policy "anyone reads settings" on public.site_settings for select to anon, authenticated using (true);
create policy "owner edits settings" on public.site_settings for update to authenticated
  using ((select private.is_owner())) with check ((select private.is_owner()));
create policy "anyone reads hours" on public.business_hours for select to anon, authenticated using (true);
create policy "owner adds hours" on public.business_hours for insert to authenticated with check ((select private.is_owner()));
create policy "owner edits hours" on public.business_hours for update to authenticated
  using ((select private.is_owner())) with check ((select private.is_owner()));
create policy "owner reads closures" on public.closures for select to authenticated using ((select private.is_owner()));
create policy "owner adds closures" on public.closures for insert to authenticated with check ((select private.is_owner()));
create policy "owner edits closures" on public.closures for update to authenticated
  using ((select private.is_owner())) with check ((select private.is_owner()));
create policy "owner removes closures" on public.closures for delete to authenticated using ((select private.is_owner()));

revoke all on public.site_settings, public.business_hours, public.closures from anon, authenticated;
grant select on public.site_settings, public.business_hours to anon, authenticated;
grant update on public.site_settings to authenticated;
grant insert, update on public.business_hours to authenticated;
grant select, insert, update, delete on public.closures to authenticated;

-- Visitors get closed dates through a function (the reason stays private).
create or replace function public.closed_dates(p_from date, p_to date)
returns date[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(on_date order by on_date), '{}')
  from public.closures
  where on_date between p_from and least(p_to, p_from + 400);
$$;
revoke all on function public.closed_dates(date, date) from public;
grant execute on function public.closed_dates(date, date) to anon, authenticated;

create or replace function public.booking_availability(p_day date)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'open_min',  (select h.open_min  from public.business_hours h where h.dow = extract(dow from p_day)::int),
    'close_min', (select h.close_min from public.business_hours h where h.dow = extract(dow from p_day)::int),
    'closed',    coalesce((select h.closed from public.business_hours h where h.dow = extract(dow from p_day)::int), true)
                 or exists (select 1 from public.closures c where c.on_date = p_day),
    'staff', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', s.id,
        'name', s.name,
        'off', exists (select 1 from public.time_off t
                       where t.staff_id = s.id and p_day between t.starts_on and t.ends_on)
      ) order by s.id)
      from public.staff s
      where s.active and s.bookable
    ), '[]'::jsonb),
    'busy', coalesce((
      select jsonb_agg(jsonb_build_object(
        'staff_id', b.staff_id,
        'start_min', (extract(epoch from ((b.starts_at at time zone 'America/New_York') - p_day::timestamp)) / 60)::int,
        'end_min',   (extract(epoch from ((b.ends_at   at time zone 'America/New_York') - p_day::timestamp)) / 60)::int
      ))
      from public.bookings b
      where b.status not in ('cancelled', 'no_show')
        and not b.is_test
        and b.staff_id is not null
        and (b.starts_at at time zone 'America/New_York')::date = p_day
    ), '[]'::jsonb)
  );
$$;

create or replace function public.request_booking(
  p_name      text,
  p_phone     text,
  p_services  bigint[],
  p_day       date,
  p_start_min int,
  p_staff_id  bigint default null,
  p_notes     text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name   text := btrim(coalesce(p_name, ''));
  v_phone  text := btrim(coalesce(p_phone, ''));
  v_notes  text := nullif(btrim(coalesce(p_notes, '')), '');
  v_digits text := regexp_replace(v_phone, '\D', '', 'g');
  v_n      int;
  v_dur    int;
  v_start  timestamptz;
  v_end    timestamptz;
  v_open   int;
  v_close  int;
  v_closed boolean;
  v_staff  bigint;
  v_staff_name text;
  v_id     uuid;
  v_today  date := (now() at time zone 'America/New_York')::date;
  v_opens  date;
  v_max    int;
  v_floor  date;
begin
  select booking_opens_on, max_days_ahead into v_opens, v_max from public.site_settings where id = 1;
  v_floor := greatest(v_today, coalesce(v_opens, date '2027-01-01'));
  v_max := coalesce(v_max, 365);

  if char_length(v_name) < 1 or char_length(v_name) > 120 then
    raise exception 'invalid_name' using errcode = 'P0001';
  end if;
  if char_length(v_phone) > 30 or char_length(v_digits) not between 10 and 11 then
    raise exception 'invalid_phone' using errcode = 'P0001';
  end if;
  if v_notes is not null and char_length(v_notes) > 500 then
    raise exception 'invalid_notes' using errcode = 'P0001';
  end if;
  if p_services is null or cardinality(p_services) < 1 or cardinality(p_services) > 12 then
    raise exception 'invalid_services' using errcode = 'P0001';
  end if;
  if p_day is null or p_start_min is null or p_start_min % 30 <> 0 then
    raise exception 'invalid_time' using errcode = 'P0001';
  end if;
  if p_day < v_floor or p_day > v_today + v_max then
    raise exception 'date_unavailable' using errcode = 'P0001';
  end if;

  select h.open_min, h.close_min, h.closed into v_open, v_close, v_closed
  from public.business_hours h where h.dow = extract(dow from p_day)::int;
  if v_open is null or v_closed or exists (select 1 from public.closures c where c.on_date = p_day) then
    raise exception 'closed_day' using errcode = 'P0001';
  end if;
  if p_start_min < v_open or p_start_min >= v_close then
    raise exception 'outside_hours' using errcode = 'P0001';
  end if;

  v_start := (p_day::timestamp + make_interval(mins => p_start_min)) at time zone 'America/New_York';
  if v_start <= now() then
    raise exception 'in_the_past' using errcode = 'P0001';
  end if;

  select count(*), coalesce(sum(duration_min), 0)
    into v_n, v_dur
  from public.services
  where id = any (select distinct unnest(p_services)) and active;
  if v_n <> (select count(distinct x) from unnest(p_services) x) then
    raise exception 'invalid_services' using errcode = 'P0001';
  end if;
  v_dur := greatest(30, v_dur);
  v_end := v_start + make_interval(mins => v_dur);

  if (select count(*) from public.booking_contacts c
        join public.bookings b on b.id = c.booking_id
       where regexp_replace(coalesce(c.phone, ''), '\D', '', 'g') = v_digits
         and b.status in ('pending', 'confirmed') and b.starts_at > now() and not b.is_test) >= 5 then
    raise exception 'too_many_requests' using errcode = 'P0001';
  end if;
  if (select count(*) from public.bookings
       where created_at > now() - interval '1 hour' and not is_test) >= 60 then
    raise exception 'too_many_requests' using errcode = 'P0001';
  end if;

  perform pg_advisory_xact_lock(hashtext('booking:' || p_day::text));

  select s.id, s.name into v_staff, v_staff_name
  from public.staff s
  where s.active and s.bookable
    and (p_staff_id is null or s.id = p_staff_id)
    and not exists (select 1 from public.time_off t
                    where t.staff_id = s.id and p_day between t.starts_on and t.ends_on)
    and not exists (select 1 from public.bookings b
                    where b.staff_id = s.id
                      and b.status not in ('cancelled', 'no_show') and not b.is_test
                      and b.starts_at < v_end and v_start < b.ends_at)
  order by s.id
  limit 1;

  if v_staff is null then
    raise exception 'slot_taken' using errcode = 'P0001';
  end if;

  insert into public.bookings (client_name, staff_id, starts_at, ends_at, status, notes)
  values (v_name, v_staff, v_start, v_end, 'pending', v_notes)
  returning id into v_id;

  insert into public.booking_services (booking_id, service_id, price_cents, duration_min)
  select v_id, s.id, s.price_cents, s.duration_min
  from public.services s
  where s.id = any (select distinct unnest(p_services));

  insert into public.booking_contacts (booking_id, phone, sms_consent)
  values (v_id, v_phone, false);

  return jsonb_build_object('id', v_id, 'staff_name', v_staff_name,
                            'day', p_day, 'start_min', p_start_min, 'duration_min', v_dur);
end;
$$;
