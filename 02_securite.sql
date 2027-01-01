-- ═══════════════════════════════════════════════════════════════
-- SIGERO · Supabase · 02 — Sécurité (rôles, RLS, fonctions, stockage)
-- À exécuter après 01_schema.sql.
-- ═══════════════════════════════════════════════════════════════

-- ── Fonctions d'autorisation (schéma privé, non exposé à l'API) ─
create function private.mon_role() returns public.app_role language sql stable security definer set search_path = '' as $$
  select p.role from public.profiles p
  where p.id = (select auth.uid()) and p.statut = 'actif' and (p.acces_expire_le is null or p.acces_expire_le > now())
$$;
create function private.a_role(variadic r public.app_role[]) returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select private.mon_role()) = any(r), false)
$$;
create function private.est_staff() returns boolean language sql stable security definer set search_path = '' as $$
  select (select private.a_role('admin','direction','ingenieur','superviseur'))
$$;
revoke all on function private.mon_role() from public, anon;
revoke all on function private.a_role(public.app_role[]) from public, anon;
revoke all on function private.est_staff() from public, anon;
grant usage on schema private to authenticated;
grant execute on function private.mon_role() to authenticated;
grant execute on function private.a_role(public.app_role[]) to authenticated;
grant execute on function private.est_staff() to authenticated;

-- Un utilisateur ne peut pas modifier lui-même son rôle, son statut, son organisation ni la durée de son accès
create function private.proteger_profil() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is not null and not (select private.a_role('admin')) then
    if new.id <> old.id or new.role is distinct from old.role or new.statut is distinct from old.statut
       or new.organisation_id is distinct from old.organisation_id or new.acces_expire_le is distinct from old.acces_expire_le then
      raise exception 'Champ réservé à l''administrateur' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
create trigger profiles_protection before update on public.profiles for each row execute function private.proteger_profil();

-- ── Accès à l'API : aucune table pour le rôle anonyme ──────────
revoke all on all tables in schema public from anon;
grant select, insert, update, delete on all tables in schema public to authenticated;
revoke insert, update, delete on public.audit_log from authenticated;

do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table public.%I enable row level security', t);
  end loop;
end $$;

-- ── Profils et organisations ───────────────────────────────────
create policy profiles_lecture on public.profiles for select to authenticated
  using (id = (select auth.uid()) or (select private.a_role('admin','direction','superviseur')));
create policy profiles_maj_propre on public.profiles for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));
create policy profiles_admin on public.profiles for all to authenticated
  using ((select private.a_role('admin'))) with check ((select private.a_role('admin')));

create policy organisations_lecture on public.organisations for select to authenticated using ((select private.mon_role()) is not null);
create policy organisations_admin on public.organisations for all to authenticated
  using ((select private.a_role('admin'))) with check ((select private.a_role('admin')));

-- ── Référentiel et paramètres : lecture pour tout compte actif, écriture réservée ──
create policy axes_lecture on public.axes for select to authenticated using ((select private.mon_role()) is not null);
create policy axes_ecriture on public.axes for all to authenticated
  using ((select private.a_role('admin','direction','ingenieur'))) with check ((select private.a_role('admin','direction','ingenieur')));
create policy sections_ref_lecture on public.sections_reference for select to authenticated using ((select private.mon_role()) is not null);
create policy sections_ref_ecriture on public.sections_reference for all to authenticated
  using ((select private.a_role('admin','direction','ingenieur'))) with check ((select private.a_role('admin','direction','ingenieur')));
create policy parametres_lecture on public.parametres_etude for select to authenticated using ((select private.mon_role()) is not null);
create policy parametres_ecriture on public.parametres_etude for all to authenticated
  using ((select private.a_role('admin','direction'))) with check ((select private.a_role('admin','direction')));

-- ── Campagnes et mesures brutes : équipes techniques et opérateur de la campagne ──
create policy campagnes_lecture on public.campagnes for select to authenticated
  using ((select private.est_staff()) or operateur_id = (select auth.uid()));
create policy campagnes_ajout on public.campagnes for insert to authenticated
  with check ((select private.a_role('admin','direction','ingenieur','superviseur','agent')) and operateur_id = (select auth.uid()));
create policy campagnes_staff on public.campagnes for all to authenticated
  using ((select private.est_staff())) with check ((select private.est_staff()));

do $$ declare t text; begin
  foreach t in array array['mesures_deflexion','mesures_surface','mesures_gpr'] loop
    execute format('create policy %I on public.%I for select to authenticated using (campagne_id in (select id from public.campagnes))', t||'_lecture', t);
    execute format('create policy %I on public.%I for insert to authenticated with check ((select private.est_staff()) or campagne_id in (select id from public.campagnes where operateur_id = (select auth.uid())))', t||'_ajout', t);
    execute format('create policy %I on public.%I for all to authenticated using ((select private.est_staff())) with check ((select private.est_staff()))', t||'_staff', t);
  end loop;
end $$;

-- ── Résultats : bailleurs et lecteurs ne voient que les sections dont la décision est validée ──
create policy sections_lecture on public.sections_homogenes for select to authenticated
  using ((select private.est_staff())
         or campagne_id in (select id from public.campagnes)
         or ((select private.a_role('bailleur','lecteur')) and exists (select 1 from public.decisions d where d.section_id = sections_homogenes.id and d.statut = 'validee')));
create policy sections_staff on public.sections_homogenes for all to authenticated
  using ((select private.est_staff())) with check ((select private.est_staff()));
create policy indicateurs_lecture on public.indicateurs for select to authenticated
  using (section_id in (select id from public.sections_homogenes));
create policy indicateurs_staff on public.indicateurs for all to authenticated
  using ((select private.est_staff())) with check ((select private.est_staff()));

create policy decisions_lecture on public.decisions for select to authenticated
  using ((select private.est_staff()) or ((select private.a_role('bailleur','lecteur')) and statut = 'validee'));
create policy decisions_ajout on public.decisions for insert to authenticated
  with check ((select private.est_staff()) and statut = 'proposee');
create policy decisions_maj on public.decisions for update to authenticated
  using ((select private.est_staff())) with check ((select private.est_staff()));
create policy decisions_suppression on public.decisions for delete to authenticated using ((select private.a_role('admin')));

-- ── Terrain ────────────────────────────────────────────────────
create policy verif_lecture on public.verifications_terrain for select to authenticated
  using ((select private.est_staff()) or agent_id = (select auth.uid()));
create policy verif_ajout on public.verifications_terrain for insert to authenticated
  with check ((select private.a_role('admin','direction','ingenieur','superviseur','agent')) and agent_id = (select auth.uid()));
create policy verif_staff on public.verifications_terrain for all to authenticated
  using ((select private.est_staff())) with check ((select private.est_staff()));

create policy releves_lecture on public.releves_terrain for select to authenticated
  using ((select private.est_staff()) or agent_id = (select auth.uid()));
create policy releves_ajout on public.releves_terrain for insert to authenticated
  with check ((select private.a_role('admin','direction','ingenieur','superviseur','agent')) and agent_id = (select auth.uid()));
create policy releves_staff on public.releves_terrain for all to authenticated
  using ((select private.est_staff())) with check ((select private.est_staff()));

-- ── Laboratoire, travaux, programmation ───────────────────────
create policy essais_lecture on public.essais_labo for select to authenticated
  using ((select private.est_staff()) or created_by = (select auth.uid()));
create policy essais_ajout on public.essais_labo for insert to authenticated
  with check ((select private.a_role('admin','direction','ingenieur','superviseur','laboratoire')) and created_by = (select auth.uid()));
create policy essais_staff on public.essais_labo for all to authenticated
  using ((select private.est_staff())) with check ((select private.est_staff()));

do $$ declare t text; begin
  foreach t in array array['travaux','programmes','programme_lignes'] loop
    execute format('create policy %I on public.%I for all to authenticated using ((select private.est_staff())) with check ((select private.est_staff()))', t||'_staff', t);
  end loop;
end $$;

create policy audit_lecture on public.audit_log for select to authenticated using ((select private.a_role('admin','direction')));

-- ── Vues et fonctions d'API (toutes soumises aux règles RLS de l'appelant) ──
create view public.v_sections_decision with (security_invoker = true) as
  select s.id as section_id, s.axe_id, a.code as axe, s.pk_debut, s.pk_fin, s.longueur_m, s.defl_caracteristique,
         i.irm, i.irm_classe, d.id as decision_id, d.action_proposee, d.action_retenue, d.priorite, d.statut,
         d.controle_requis, d.valide_le
  from public.sections_homogenes s
  join public.axes a on a.id = s.axe_id
  left join public.indicateurs i on i.section_id = s.id
  left join public.decisions d on d.section_id = s.id;
grant select on public.v_sections_decision to authenticated;
revoke all on public.v_sections_decision from anon;

create function public.valider_decision(p_id uuid, p_action public.action_type, p_verdict text default null, p_commentaire text default null)
returns public.decisions language plpgsql set search_path = '' as $$
declare d public.decisions;
begin
  if p_verdict is not null and p_verdict not in ('confirme','conteste') then raise exception 'Verdict invalide'; end if;
  update public.decisions
     set action_retenue = p_action, verdict_terrain = p_verdict, commentaire = p_commentaire,
         statut = (case when p_verdict = 'conteste' then 'a_reexaminer' else 'validee' end)::public.statut_decision
   where id = p_id returning * into d;
  if not found then raise exception 'Décision introuvable ou accès refusé'; end if;
  return d;
end $$;

create function public.statistiques_reseau() returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'sections', count(*), 'km', round(coalesce(sum(s.longueur_m), 0) / 1000, 2),
    'bon', count(*) filter (where i.irm < 30), 'regulier', count(*) filter (where i.irm between 30 and 49),
    'mauvais', count(*) filter (where i.irm between 50 and 69), 'critique', count(*) filter (where i.irm >= 70))
  from public.sections_homogenes s join public.indicateurs i on i.section_id = s.id
$$;

create function public.releves_proches(p_lat double precision, p_lng double precision, p_rayon_m double precision default 50000)
returns setof public.releves_terrain language sql stable set search_path = '' as $$
  select * from public.releves_terrain r
  where extensions.st_dwithin(r.geom::extensions.geography, extensions.st_setsrid(extensions.st_makepoint(p_lng, p_lat), 4326)::extensions.geography, p_rayon_m)
  order by r.irm desc
$$;

revoke execute on function public.valider_decision(uuid, public.action_type, text, text) from public, anon;
revoke execute on function public.statistiques_reseau() from public, anon;
revoke execute on function public.releves_proches(double precision, double precision, double precision) from public, anon;
grant execute on function public.valider_decision(uuid, public.action_type, text, text) to authenticated;
grant execute on function public.statistiques_reseau() to authenticated;
grant execute on function public.releves_proches(double precision, double precision, double precision) to authenticated;

-- ── Stockage privé : photos de terrain et fichiers bruts de campagne ──
insert into storage.buckets (id, name, public) values ('photos-terrain','photos-terrain',false), ('fichiers-campagne','fichiers-campagne',false)
  on conflict (id) do nothing;
create policy sigero_depot on storage.objects for insert to authenticated
  with check (bucket_id in ('photos-terrain','fichiers-campagne') and (storage.foldername(name))[1] = (select auth.uid())::text
              and (select private.a_role('admin','direction','ingenieur','superviseur','agent')));
create policy sigero_lecture on storage.objects for select to authenticated
  using (bucket_id in ('photos-terrain','fichiers-campagne') and ((storage.foldername(name))[1] = (select auth.uid())::text or (select private.est_staff())));
create policy sigero_remplacement on storage.objects for update to authenticated
  using (bucket_id in ('photos-terrain','fichiers-campagne') and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id in ('photos-terrain','fichiers-campagne') and (storage.foldername(name))[1] = (select auth.uid())::text);
