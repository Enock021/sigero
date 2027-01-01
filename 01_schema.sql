-- ═══════════════════════════════════════════════════════════════
-- SIGERO · Supabase · 01 — Schéma (types, tables, index, triggers)
-- À exécuter en premier, dans l'éditeur SQL du projet Supabase.
-- ═══════════════════════════════════════════════════════════════
create schema if not exists private;
create extension if not exists postgis with schema extensions;
create extension if not exists btree_gist with schema extensions;

-- ── Types ──────────────────────────────────────────────────────
create type public.app_role as enum ('admin','direction','ingenieur','superviseur','agent','laboratoire','entreprise','bailleur','lecteur');
create type public.statut_compte as enum ('en_attente','actif','suspendu');
create type public.org_type as enum ('maitrise_ouvrage','gestionnaire','entreprise','laboratoire','bailleur','bureau_etudes','commune');
create type public.action_type as enum ('entretien_courant','surveillance','entretien_surface','entretien_surface_surveillance','rechargement','substitution');
create type public.priorite as enum ('P1','P2','P3');
create type public.statut_decision as enum ('proposee','validee','a_reexaminer','rejetee');
create type public.statut_qa as enum ('en_cours','conforme','avertissements','rejetee');

create function private.set_updated_at() returns trigger language plpgsql set search_path = '' as $$
begin new.updated_at = now(); return new; end $$;

-- ── Acteurs ────────────────────────────────────────────────────
create table public.organisations (
  id uuid primary key default gen_random_uuid(),
  nom text not null unique,
  type public.org_type not null,
  created_at timestamptz not null default now()
);

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  nom text not null default '',
  prenom text not null default '',
  telephone text,
  zone text,
  equipe text,
  organisation_id uuid references public.organisations(id) on delete set null,
  role public.app_role not null default 'lecteur',      -- accordé par un administrateur
  role_demande public.app_role,                          -- simple demande faite à l'inscription
  statut public.statut_compte not null default 'en_attente',
  acces_expire_le timestamptz,                           -- accès limité dans le temps
  derniere_connexion timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.profiles (organisation_id);
create trigger profiles_updated before update on public.profiles for each row execute function private.set_updated_at();

-- Création automatique du profil à l'inscription (compte « en attente », rôle minimal)
create function private.handle_new_user() returns trigger language plpgsql security definer set search_path = '' as $$
declare m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
begin
  insert into public.profiles (id, nom, prenom, telephone, zone, equipe, role_demande)
  values (new.id, upper(coalesce(m->>'nom','')), coalesce(m->>'prenom',''), m->>'telephone', m->>'zone', m->>'equipe',
    case when m->>'role_demande' in ('agent','superviseur','ingenieur','laboratoire','entreprise','bailleur') then (m->>'role_demande')::public.app_role end);
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users for each row execute function private.handle_new_user();

-- ── Référentiel ────────────────────────────────────────────────
create table public.axes (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  libelle text not null,
  categorie text not null check (categorie in ('nationale','departementale','communale')),
  region text,
  gestionnaire_id uuid references public.organisations(id) on delete set null,
  longueur_km numeric(8,2),
  geom extensions.geometry(MultiLineString, 4326),
  created_at timestamptz not null default now()
);
create index on public.axes (gestionnaire_id);
create index on public.axes using gist (geom);

create table public.sections_reference (
  id uuid primary key default gen_random_uuid(),
  axe_id uuid not null references public.axes(id) on delete cascade,
  pk_debut numeric(8,3) not null,
  pk_fin numeric(8,3) not null,
  structure text check (structure in ('souple','bitumineuse_epaisse','semi_rigide','mixte','inverse','rigide')),
  classe_portance text check (classe_portance in ('PF1','PF2','PF3','PF4')),
  annee_construction smallint,
  trafic_mja integer,
  cam numeric(4,2),
  croissance_pct numeric(4,1),
  duree_ans smallint,
  geom extensions.geometry(LineString, 4326),
  created_at timestamptz not null default now(),
  constraint pk_ordre check (pk_fin > pk_debut),
  constraint pas_de_chevauchement exclude using gist (axe_id with =, numrange(pk_debut, pk_fin) with &&)
);
create index on public.sections_reference using gist (geom);

create table public.parametres_etude (
  id uuid primary key default gen_random_uuid(),
  version integer not null unique,
  libelle text not null,
  source text not null,
  valeurs jsonb not null,
  actif boolean not null default false,
  approuve_par uuid references public.profiles(id) on delete set null,
  approuve_le timestamptz,
  created_at timestamptz not null default now()
);
create unique index un_seul_jeu_actif on public.parametres_etude ((true)) where actif;
create index on public.parametres_etude (approuve_par);

-- ── Campagnes d'auscultation (déflectographe, SCANROAD) ───────
create table public.campagnes (
  id uuid primary key default gen_random_uuid(),
  axe_id uuid not null references public.axes(id) on delete restrict,
  instrument text not null check (instrument in ('deflectographe','scanroad','deflectographe_scanroad','fwd','autre')),
  date_campagne date not null,
  operateur_id uuid references public.profiles(id) on delete set null,
  organisation_id uuid references public.organisations(id) on delete set null,
  temperature_c numeric(4,1),
  calibration_ref text,
  parametres_equipement jsonb not null default '{}',      -- unités, εr du GPR, coefficient de température, pas de mesure
  fichier_path text,                                      -- fichier brut conservé dans le stockage
  fichier_sha256 text,
  statut_qa public.statut_qa not null default 'en_cours',
  qa jsonb not null default '{}',
  created_at timestamptz not null default now()
);
create index on public.campagnes (axe_id);
create index on public.campagnes (operateur_id);
create index on public.campagnes (organisation_id);

create table public.mesures_deflexion (
  campagne_id uuid not null references public.campagnes(id) on delete cascade,
  pk numeric(8,3) not null,
  voie smallint not null default 1,
  deflexion_cmm numeric(6,1) not null check (deflexion_cmm > 0),   -- 1/100 mm
  rayon_courbure_m numeric(7,1),
  temperature_c numeric(4,1),
  geom extensions.geometry(Point, 4326),
  primary key (campagne_id, pk, voie)
);
create table public.mesures_surface (
  campagne_id uuid not null references public.campagnes(id) on delete cascade,
  pk numeric(8,3) not null,
  fissuration_pct numeric(5,2),
  ornierage_mm numeric(5,1),
  iri_m_km numeric(5,2),
  macrotexture_mm numeric(4,2),
  geom extensions.geometry(Point, 4326),
  primary key (campagne_id, pk)
);
create table public.mesures_gpr (
  campagne_id uuid not null references public.campagnes(id) on delete cascade,
  pk numeric(8,3) not null,
  epaisseur_cm numeric(6,1),
  epaisseur_conception_cm numeric(6,1),
  couches jsonb,
  primary key (campagne_id, pk)
);

-- ── Analyse et décision ────────────────────────────────────────
create table public.sections_homogenes (
  id uuid primary key default gen_random_uuid(),
  campagne_id uuid not null references public.campagnes(id) on delete cascade,
  axe_id uuid not null references public.axes(id) on delete restrict,
  parametres_id uuid references public.parametres_etude(id) on delete set null,
  pk_debut numeric(8,3) not null,
  pk_fin numeric(8,3) not null,
  longueur_m numeric(9,1) not null,
  n_mesures integer not null,
  defl_moyenne numeric(6,1),
  defl_ecart_type numeric(6,2),
  defl_caracteristique numeric(6,1),
  rayon_moyen_m numeric(7,1),
  fissuration_moy numeric(5,2),
  ornierage_moy numeric(5,1),
  iri_moy numeric(5,2),
  deficit_epaisseur_pct numeric(5,1),
  geom extensions.geometry(LineString, 4326),
  created_at timestamptz not null default now()
);
create index on public.sections_homogenes (campagne_id);
create index on public.sections_homogenes (axe_id);
create index on public.sections_homogenes (parametres_id);
create index on public.sections_homogenes using gist (geom);

create table public.indicateurs (
  section_id uuid primary key references public.sections_homogenes(id) on delete cascade,
  irm smallint not null check (irm between 0 and 100),
  irm_classe text generated always as (case when irm < 30 then 'BON' when irm < 50 then 'REGULIER' when irm < 70 then 'MAUVAIS' else 'CRITIQUE' end) stored,
  composantes jsonb not null default '{}',
  created_at timestamptz not null default now()
);

create table public.decisions (
  id uuid primary key default gen_random_uuid(),
  section_id uuid not null references public.sections_homogenes(id) on delete cascade,
  parametres_id uuid references public.parametres_etude(id) on delete set null,
  action_proposee public.action_type not null,
  action_retenue public.action_type,
  priorite public.priorite not null,
  epaisseur_renfort_cm numeric(4,1),                       -- indicatif, à confirmer par le calcul de dimensionnement
  motifs text[] not null default '{}',
  controle_requis boolean not null default false,
  controle_motif text,
  verdict_terrain text check (verdict_terrain in ('confirme','conteste')),
  statut public.statut_decision not null default 'proposee',
  valide_par uuid references public.profiles(id) on delete set null,
  valide_le timestamptz,
  commentaire text,
  avis_ia text,                                            -- avis d'aide, jamais décisionnel
  created_at timestamptz not null default now(),
  constraint validee_a_une_action check (statut <> 'validee' or action_retenue is not null),
  constraint validee_apres_controle check (statut <> 'validee' or not controle_requis or verdict_terrain is not null),
  constraint validee_sans_contestation check (statut <> 'validee' or verdict_terrain is distinct from 'conteste')
);
create index on public.decisions (section_id);
create index on public.decisions (parametres_id);
create index on public.decisions (valide_par);
create index on public.decisions (statut);

-- Règles de validation appliquées côté base : qui valide, quand, et verdict obligatoire
create function private.decision_avant_maj() returns trigger language plpgsql set search_path = '' as $$
begin
  if new.statut <> 'proposee' and old.statut = 'proposee' then
    new.valide_par := (select auth.uid());
    new.valide_le := now();
  end if;
  if new.statut = 'validee' and new.controle_requis and new.verdict_terrain is null then
    raise exception 'Verdict du contrôle terrain requis pour cette section';
  end if;
  return new;
end $$;
create trigger decisions_avant_maj before update on public.decisions for each row execute function private.decision_avant_maj();

create table public.verifications_terrain (
  id uuid primary key default gen_random_uuid(),
  decision_id uuid not null references public.decisions(id) on delete cascade,
  agent_id uuid not null default auth.uid() references public.profiles(id) on delete restrict,
  photo_path text,
  irm_photo smallint check (irm_photo between 0 and 100),
  verdict text check (verdict in ('confirme','conteste')),
  analyse_ia jsonb,
  geom extensions.geometry(Point, 4326),
  created_at timestamptz not null default now()
);
create index on public.verifications_terrain (decision_id);
create index on public.verifications_terrain (agent_id);

-- ── Relevés d'agents (photo géolocalisée, WhatsApp) — repris de SIGERO v5 ──
create table public.releves_terrain (
  id uuid primary key default gen_random_uuid(),
  axe_id uuid references public.axes(id) on delete set null,
  label text not null,
  geom extensions.geometry(Point, 4326) not null,
  irm smallint not null check (irm between 0 and 100),
  irm_classe text generated always as (case when irm < 30 then 'BON' when irm < 50 then 'REGULIER' when irm < 70 then 'MAUVAIS' else 'CRITIQUE' end) stored,
  type_degradation text,
  severite text,
  urgence text,
  km numeric(8,2),
  equipe text,
  obs text,
  photo_path text,
  ai_analyse jsonb,
  ai_reco text,
  agent_id uuid not null default auth.uid() references public.profiles(id) on delete restrict,
  valide boolean not null default false,
  valide_par uuid references public.profiles(id) on delete set null,
  date_releve date not null default current_date,
  created_at timestamptz not null default now()
);
create index on public.releves_terrain (axe_id);
create index on public.releves_terrain (agent_id);
create index on public.releves_terrain (valide_par);
create index on public.releves_terrain using gist (geom);
create index on public.releves_terrain using gist ((geom::extensions.geography));

-- ── Laboratoire, travaux, programmation ───────────────────────
create table public.essais_labo (
  id uuid primary key default gen_random_uuid(),
  section_id uuid references public.sections_homogenes(id) on delete set null,
  type_essai text not null,
  norme text,
  laboratoire_id uuid references public.organisations(id) on delete set null,
  materiau text,
  resultats jsonb not null,
  conformite text check (conformite in ('conforme','non_conforme','a_verifier')),
  ai_analyse jsonb,
  date_essai date,
  created_by uuid not null default auth.uid() references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now()
);
create index on public.essais_labo (section_id);
create index on public.essais_labo (laboratoire_id);
create index on public.essais_labo (created_by);

create table public.travaux (
  id uuid primary key default gen_random_uuid(),
  axe_id uuid not null references public.axes(id) on delete cascade,
  pk_debut numeric(8,3) not null,
  pk_fin numeric(8,3) not null,
  type text not null,
  annee smallint not null,
  entreprise_id uuid references public.organisations(id) on delete set null,
  cout_fcfa bigint,
  created_at timestamptz not null default now(),
  constraint travaux_pk_ordre check (pk_fin > pk_debut)
);
create index on public.travaux (axe_id);
create index on public.travaux (entreprise_id);

create table public.programmes (
  id uuid primary key default gen_random_uuid(),
  annee smallint not null,
  budget_mfcfa numeric(12,1) not null,
  cree_par uuid not null default auth.uid() references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now()
);
create index on public.programmes (cree_par);
create table public.programme_lignes (
  programme_id uuid not null references public.programmes(id) on delete cascade,
  decision_id uuid not null references public.decisions(id) on delete cascade,
  cout_mfcfa numeric(12,2) not null,
  score numeric(8,2),
  retenue boolean not null default false,
  primary key (programme_id, decision_id)
);
create index on public.programme_lignes (decision_id);

-- ── Journal d'audit (alimenté uniquement par les triggers) ────
create table public.audit_log (
  id bigint generated always as identity primary key,
  user_id uuid,
  action text not null,
  table_name text not null,
  row_id text,
  avant jsonb,
  apres jsonb,
  created_at timestamptz not null default now()
);
create index on public.audit_log (created_at desc);
create index on public.audit_log (user_id);

create function private.log_change() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.audit_log (user_id, action, table_name, row_id, avant, apres)
  values ((select auth.uid()), tg_op, tg_table_name, coalesce(to_jsonb(new)->>'id', to_jsonb(old)->>'id'),
          case when tg_op <> 'INSERT' then to_jsonb(old) end, case when tg_op <> 'DELETE' then to_jsonb(new) end);
  return coalesce(new, old);
end $$;

do $$ declare t text; begin
  foreach t in array array['profiles','axes','sections_reference','parametres_etude','campagnes','decisions','releves_terrain','verifications_terrain','essais_labo','programmes'] loop
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function private.log_change()', 'audit_'||t, t);
  end loop;
end $$;
