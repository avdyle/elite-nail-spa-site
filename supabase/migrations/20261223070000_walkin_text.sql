-- Editable walk-in note shown under the Call Now button on the homepage.
alter table public.site_settings
  add column if not exists walkin_text text not null default 'Walk-ins are welcome'
  check (char_length(walkin_text) <= 160);
