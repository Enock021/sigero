-- ═══════════════════════════════════════════════════════════════
-- SIGERO · Supabase · 03 — Données initiales
-- À exécuter après 02_securite.sql.
-- ═══════════════════════════════════════════════════════════════
insert into public.organisations (nom, type) values
  ('DGTP', 'maitrise_ouvrage'), ('SIRAT SA', 'gestionnaire'), ('MCA-Bénin Régional', 'maitrise_ouvrage'),
  ('LNBTP', 'laboratoire'), ('BAD', 'bailleur'), ('GEC — Godwin Engineering & Consulting', 'bureau_etudes')
on conflict (nom) do nothing;

insert into public.axes (code, libelle, categorie, longueur_km, gestionnaire_id) values
  ('RN1-A','RN1 — Cotonou → Porto-Novo','nationale',42,(select id from public.organisations where nom='DGTP')),
  ('RN1-B','RN1 — Porto-Novo → Kraké','nationale',28,(select id from public.organisations where nom='DGTP')),
  ('RN2-A','RN2 — Cotonou → Bohicon','nationale',110,(select id from public.organisations where nom='DGTP')),
  ('RN2-B','RN2 — Bohicon → Abomey','nationale',14,(select id from public.organisations where nom='DGTP')),
  ('RN3-A','RN3 — Bohicon → Parakou','nationale',160,(select id from public.organisations where nom='DGTP')),
  ('RN3-B','RN3 — Parakou → Kandi','nationale',220,(select id from public.organisations where nom='DGTP')),
  ('RN4','RN4 — Cotonou → Abomey-Calavi','nationale',18,(select id from public.organisations where nom='DGTP')),
  ('RN6-A','RN6 — Parakou → Natitingou','nationale',180,(select id from public.organisations where nom='DGTP')),
  ('RN6-B','RN6 — Natitingou → Tanguiéta','nationale',68,(select id from public.organisations where nom='DGTP')),
  ('RD-LOK','RD — Lokossa → Athiémé','departementale',30,(select id from public.organisations where nom='SIRAT SA')),
  ('RD-ABO','RD — Abomey → Aplahoué','departementale',55,(select id from public.organisations where nom='SIRAT SA')),
  ('RD-KAN','RD — Kandi → Malanville','departementale',90,(select id from public.organisations where nom='SIRAT SA'))
on conflict (code) do nothing;

-- Version 1 des paramètres d'étude : VALEURS D'EXEMPLE à remplacer par celles du CCTP / rapport d'étude
insert into public.parametres_etude (version, libelle, source, valeurs, actif) values
  (1, 'Version 1 — valeurs d''exemple', 'Exemple : à remplacer par les valeurs de l''étude',
   '{"k":2,"d1":50,"d2":80,"d3":130,"r1":150,"f1":10,"f2":30,"o1":15,"o2":25,"i1":4,"e1":15,"wS":50,"wF":20,"wO":15,"wI":10,"wE":5}', true)
on conflict (version) do nothing;

-- Premier administrateur : créez d'abord votre compte via l'application, puis exécutez cette ligne
-- en remplaçant l'adresse e-mail (l'éditeur SQL n'est pas soumis aux règles de protection du profil) :
--
-- update public.profiles set role = 'admin', statut = 'actif'
--  where id = (select id from auth.users where email = 'VOTRE_EMAIL');
