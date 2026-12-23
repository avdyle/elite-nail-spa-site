-- Notes on bookings: customers may add one when requesting, the owner can edit it.
alter table public.bookings
  add column if not exists notes text
  check (notes is null or char_length(notes) <= 1000);

drop function if exists public.request_booking(text, text, bigint[], date, int, bigint);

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
  if v_notes is not null and char_length(v_notes) > 500 then
    raise exception 'invalid_notes' using errcode = 'P0001';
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

revoke all on function public.request_booking(text, text, bigint[], date, int, bigint, text) from public;
grant execute on function public.request_booking(text, text, bigint[], date, int, bigint, text) to anon, authenticated;
