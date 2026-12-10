-- The whole database for a new Supabase project. Run this in the SQL editor,
-- then rls_migration.sql, which sets who can read and change what.
-- Safe to re-run. A database made before vaults needs vault_migration.sql instead.

-- The shared catalog.
create table if not exists companies (
  id              uuid primary key default gen_random_uuid(),
  name            text not null unique,
  sector          text,
  domains         text[]  not null default '{}',  -- mail domains, e.g. {stripe.com}
  also_known_as   text[]  not null default '{}',  -- brands and former names
  website         text,
  website_source  text,
  careers_url     text,
  careers_source  text,
  logo_url        text,
  is_fresher      boolean not null default false,
  ledger_ids      text[]  not null default '{}',
  company_type    text,
  route_category  text,                           -- off_campus | route_unclear | on_campus_or_intern_only
  hiring_routes   text[]  not null default '{}',
  open_now        boolean not null default false,
  usually_opens   text,
  batches         text[]  not null default '{}',
  fresher_roles   text[]  not null default '{}'
);
create index if not exists companies_domains_idx on companies using gin (domains);
create index if not exists companies_is_fresher_idx on companies (name) where is_fresher;

-- Part-of-a-name search over also_known_as, which a PostgREST filter can't do.
create or replace function companies_known_as(q text)
returns setof companies language sql stable as $$
  select * from companies c
  where exists (select 1 from unnest(c.also_known_as) a where a ilike '%' || q || '%')
$$;

-- Where a company's fresher hiring was seen: a job post, an offer, a placement page.
create table if not exists company_sources (
  id            uuid primary key default gen_random_uuid(),
  company_id    uuid not null references companies (id) on delete cascade,
  ledger_id     text,
  route         text not null,
  role          text,
  location      text,
  batch         text,
  source_code   text,
  source_label  text,
  url           text,
  proof_url     text,
  posted_on     text,                             -- YYYY-MM-DD or YYYY-MM
  confidence    text,
  open_now      boolean not null default false,
  package_lpa   numeric,                          -- lakh INR a year
  package_text  text,
  is_valid      boolean not null default true,
  fingerprint   text,                             -- identifies an imported row
  edited_at     timestamptz,                      -- set by the app; re-imports skip the row
  created_at    timestamptz not null default now(),
  unique (company_id, fingerprint)
);
create index if not exists company_sources_company_idx on company_sources (company_id);

-- Vaults. Keys are stored only in sealed form.
create table if not exists vaults (
  id                  uuid primary key default gen_random_uuid(),
  code                text not null unique,
  owner_email         text not null unique,
  key_id              uuid,
  kdf_salt            text,
  kdf_rounds          int,
  sealed_key          text,
  pending_key_id      uuid,                       -- a private key change in progress
  pending_kdf_salt    text,
  pending_kdf_rounds  int,
  pending_sealed_key  text,
  recovery_salt       text,
  recovery_rounds     int,
  sealed_account_key  text,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);
create table if not exists vault_grants (
  account_email  text not null,
  vault_id       uuid not null references vaults (id) on delete cascade,
  key_id         uuid not null,
  sealed_key     text not null,
  created_at     timestamptz not null default now(),
  primary key (account_email, vault_id, key_id)
);

-- Contacts. The app seals the details into `sealed` and leaves the plain
-- columns empty.
create table if not exists recruiters (
  id             uuid primary key default gen_random_uuid(),
  company_id     uuid not null references companies (id) on delete cascade,
  vault_id       uuid references vaults (id),
  key_id         uuid,
  sealed         text,
  name           text,
  email          text,
  position       text,
  phone          text,
  greeting_name  text,
  is_valid       boolean not null default true,
  updated_at     timestamptz default now()
);
create index if not exists recruiters_vault_idx on recruiters (vault_id);

create table if not exists company_links (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null references companies (id) on delete cascade,
  vault_id    uuid not null references vaults (id) on delete cascade,
  key_id      uuid not null,
  sealed      text not null,
  updated_at  timestamptz not null default now(),
  unique (company_id, vault_id)
);
create index if not exists company_links_vault_idx on company_links (vault_id);

-- Each account's own rows.
create table if not exists profiles (
  email        text primary key,
  sealed       text,
  name         text,
  is_studying  boolean,
  college      text,
  is_working   boolean,
  company      text,
  position     text,
  resume_link  text,
  updated_at   timestamptz default now()
);
create table if not exists templates (
  id          uuid primary key default gen_random_uuid(),
  user_email  text not null,
  sealed      text,
  name        text,
  subject     text,
  content     text,
  updated_at  timestamptz default now()
);
create table if not exists mail_sends (
  id                uuid primary key default gen_random_uuid(),
  user_email        text not null,
  recruiter_id      uuid references recruiters (id) on delete cascade,
  sent_at           timestamptz default now(),
  sealed            text,
  sealed_reply      text,
  subject           text,
  body              text,
  gmail_message_id  text,
  gmail_thread_id   text,
  replied_at        timestamptz,
  reply_from        text,
  reply_snippet     text
);
create index if not exists mail_sends_thread_idx on mail_sends (user_email, gmail_thread_id);
create table if not exists tracked_companies (
  user_email  text,
  company_id  uuid references companies (id) on delete cascade,
  added_at    timestamptz default now(),
  primary key (user_email, company_id)
);
create table if not exists user_companies (
  user_email  text,
  company_id  uuid references companies (id) on delete cascade,
  added_at    timestamptz default now(),
  primary key (user_email, company_id)
);

notify pgrst, 'reload schema';
