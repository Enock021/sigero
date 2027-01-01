# SIGERO · Mise en place de Supabase

Ce dossier contient trois scripts SQL à exécuter dans l'ordre, dans l'éditeur SQL d'un **nouveau projet Supabase dédié à SIGERO**.

## Étapes

1. **Créer le projet** sur supabase.com. Choisissez la région la plus proche de vos utilisateurs et notez que les données d'institutions publiques peuvent imposer des règles de localisation.
2. **Exécuter** `01_schema.sql`, puis `02_securite.sql`, puis `03_donnees_initiales.sql`.
3. **Régler l'authentification** (Authentication) :
   - activer la confirmation par e-mail ;
   - fixer une longueur minimale de mot de passe de 10 caractères ;
   - activer l'authentification à deux facteurs (TOTP) et l'exiger pour les comptes administrateur ;
   - renseigner l'URL du site de SIGERO.
4. **Créer votre compte** depuis l'application, puis exécuter la requête de promotion en administrateur placée à la fin de `03_donnees_initiales.sql`.
5. **Lancer les contrôles** : dans le tableau de bord, ouvrir *Advisors* (sécurité et performance) et corriger les alertes.
6. **Récupérer les clés** (Project Settings → API) : l'URL du projet et la clé publique (*publishable* ou *anon*). Ne placez **jamais** la clé `service_role` dans un fichier HTML ou dans le navigateur.

## Comment fonctionnent les profils

| Étape | Ce qui se passe |
|---|---|
| Inscription | Le profil est créé automatiquement, statut `en_attente`, rôle `lecteur`. Le rôle demandé est enregistré comme simple demande. |
| Approbation | Un administrateur fixe le rôle, l'organisation, le statut `actif` et, si besoin, une date d'expiration de l'accès. |
| Utilisation | Les règles d'accès (RLS) s'appliquent à chaque requête selon le rôle. Un utilisateur ne peut pas modifier lui-même son rôle ni son statut. |

## Rôles

`admin`, `direction`, `ingenieur`, `superviseur`, `agent`, `laboratoire`, `entreprise`, `bailleur`, `lecteur`. Les bailleurs et lecteurs ne voient que les sections dont la décision est validée.

## Exemple de connexion (supabase-js)

```js
import { createClient } from '@supabase/supabase-js'
const sb = createClient('https://VOTRE-PROJET.supabase.co', 'CLE_PUBLIQUE')

await sb.auth.signUp({ email, password, options: { data: { nom, prenom, telephone, zone, equipe, role_demande: 'agent' } } })
await sb.auth.signInWithPassword({ email, password })
const { data: profil } = await sb.from('profiles').select('*').single()
const { data } = await sb.rpc('valider_decision', { p_id, p_action: 'rechargement', p_verdict: 'confirme', p_commentaire: '' })
```

## État de vérification

Ces scripts ont été rédigés sans être exécutés sur une base Supabase. Exécutez-les sur un projet de test, relevez les erreurs éventuelles et corrigez-les avant la mise en production. Testez aussi les règles d'accès avec un compte par rôle.
