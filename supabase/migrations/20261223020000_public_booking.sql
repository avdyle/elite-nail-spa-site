-- Public booking: two functions the website's visitors may call.
-- Visitors still cannot read or write any table directly. These functions run with
-- the owner's rights, check everything on the server, and return only what is needed.

create or replace function public.booking_availability(p_day date)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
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
  p_staff_id  bigint default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name   text := btrim(coalesce(p_name, ''));
  v_phone  text := btrim(coalesce(p_phone, ''));
  v_digits text := regexp_replace(v_phone, '\D', '', 'g');
  v_n      int;
  v_dur    int;
  v_start  timestamptz;
  v_end    timestamptz;
  v_dow    int;
  v_open   int := 540;
  v_close  int;
  v_staff  bigint;
  v_staff_name text;
  v_id     uuid;
  v_floor  date := greatest((now() at time zone 'America/New_York')::date, date '2027-01-01');
begin
  if char_length(v_name) < 1 or char_length(v_name) > 120 then
    raise exception 'invalid_name' using errcode = 'P0001';
  end if;
  if char_length(v_phone) > 30 or char_length(v_digits) not between 10 and 11 then
    raise exception 'invalid_phone' using errcode = 'P0001';
  end if;
  if p_services is null or cardinality(p_services) < 1 or cardinality(p_services) > 12 then
    raise exception 'invalid_services' using errcode = 'P0001';
  end if;
  if p_day is null or p_start_min is null or p_start_min % 30 <> 0 then
    raise exception 'invalid_time' using errcode = 'P0001';
  end if;
  if p_day < v_floor then
    raise exception 'date_unavailable' using errcode = 'P0001';
  end if;
  if p_day > (now() at time zone 'America/New_York')::date + 365 then
    raise exception 'date_unavailable' using errcode = 'P0001';
  end if;

  v_dow := extract(dow from p_day)::int;
  v_close := case v_dow when 0 then 1020 when 6 then 1140 else 1170 end;
  if p_start_min < v_open or p_start_min >= v_close then
    raise exception 'outside_hours' using errcode = 'P0001';
  end if;

  v_start := (p_day::timestamp + make_interval(mins => p_start_min)) at time zone 'America/New_York';
  if v_start <= now() then
    raise exception 'in_the_past' using errcode = 'P0001';
  end if;

  -- price and length come from the services table, never from the visitor
  select count(*), coalesce(sum(duration_min), 0)
    into v_n, v_dur
  from public.services
  where id = any (select distinct unnest(p_services)) and active;
  if v_n <> (select count(distinct x) from unnest(p_services) x) then
    raise exception 'invalid_services' using errcode = 'P0001';
  end if;
  v_dur := greatest(30, v_dur);
  v_end := v_start + make_interval(mins => v_dur);

  -- spam limits: a few open requests per phone number, and an overall hourly cap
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

  -- one booking at a time per day, so two visitors cannot take the same slot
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

  insert into public.bookings (client_name, staff_id, starts_at, ends_at, status)
  values (v_name, v_staff, v_start, v_end, 'pending')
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

revoke all on function public.booking_availability(date) from public;
revoke all on function public.request_booking(text, text, bigint[], date, int, bigint) from public;
grant execute on function public.booking_availability(date) to anon, authenticated;
grant execute on function public.request_booking(text, text, bigint[], date, int, bigint) to anon, authenticated;
