# Khatma : base de données et comptes

Ce dossier contient la première brique du vrai projet : la base de données (Supabase) et la connexion des comptes (Expo).
Rien ici n'a été exécuté : teste d'abord en local avant d'aller plus loin (voir « Valider »).

## Contenu

```
supabase/migrations/
  20261208000000_schema.sql        tables, règles, fonctions, sécurité (RLS), temps réel
  20261208000100_seed_sourates.sql les 114 sourates, vérifiées : total 6 236 versets
src/services/supabase.ts           client Supabase, session chiffrée et persistante
src/services/circles.ts            créer / rejoindre un cercle, réserver, valider, répartir, temps réel
src/features/auth/AuthProvider.tsx inscription, connexion, déconnexion, suppression du compte
```

## Mise en place

1. Crée un projet sur supabase.com.
2. Installe l'outil et lance la base locale (Docker requis) pour tester :
   `npx supabase init`, puis copie le dossier `supabase/migrations`, puis `npx supabase start` et `npx supabase db reset`.
3. En production : `npx supabase link --project-ref <ref>` puis `npx supabase db push`.
4. Dans l'app Expo :
   ```
   npx expo install expo-secure-store @react-native-async-storage/async-storage react-native-get-random-values
   npm i @supabase/supabase-js aes-js react-native-url-polyfill
   npm i -D @types/aes-js
   ```
5. Crée `.env` (jamais la clé `service_role`) :
   ```
   EXPO_PUBLIC_SUPABASE_URL=https://xxxx.supabase.co
   EXPO_PUBLIC_SUPABASE_ANON_KEY=ta_cle_anon_ou_publishable
   ```
6. Enveloppe l'app dans `<AuthProvider>` et affiche l'écran de connexion si `session` est nulle.

## Comment les comptes fonctionnent

- **Un compte par personne** : Supabase Auth gère l'e-mail et le mot de passe (hachage, jetons). L'app ne stocke jamais de mot de passe.
- **Compteur à zéro** : à l'inscription, un trigger crée un profil et des réglages vides. Aucune progression n'existe tant que la personne n'a rien lu.
- **Reste connecté jusqu'à la déconnexion** : la session est enregistrée (chiffrée) sur le téléphone et se renouvelle toute seule. Seul `signOut()` (bouton « Se déconnecter ») y met fin. Dans le tableau de bord Supabase, laisse désactivés « Time-box user sessions » et « Inactivity timeout » (Authentication, Sessions).
- **Données séparées** : chaque table est protégée par RLS. Une personne voit uniquement ses données et celles des cercles dont elle est membre.
- **Suppression** : `delete_my_account()` efface le compte et les données. Les sourates déjà lues restent comptées dans le cercle, sans nom. Si la personne était propriétaire, le cercle passe au plus ancien membre.

## La règle « une sourate = une personne »

La table `circle_parts` a pour clé primaire `(circle_id, sourate)` : la base elle-même refuse qu'une sourate soit prise deux fois dans un cercle, même si deux téléphones cliquent au même instant. Les écritures passent par des fonctions (`reserve_part`, `complete_part`, `undo_part`, `release_part`, `balance_circle`) : l'app n'écrit jamais directement dans cette table.

## Réglages à faire dans Supabase (Authentication)

- Confirmation par e-mail : activée.
- Longueur minimale du mot de passe : 10 ou plus, et protection contre les mots de passe divulgués si ton offre la propose.
- Limites de débit (connexion, inscription, envoi d'e-mails) : à garder strictes.
- CAPTCHA à l'inscription (hCaptcha ou Turnstile) pour bloquer les faux comptes.
- Rotation des jetons de rafraîchissement : activée.
- Redirections autorisées : uniquement le schéma de ton app.
- Réglages d'e-mails (expéditeur personnalisé) avant le lancement public : le service par défaut est très limité.

## Valider avant de continuer

Avec la base locale et deux comptes de test A et B (crée-les par l'app ou le tableau de bord) :

1. A crée un cercle, B rejoint avec le code. A réserve Al-Baqara. B tente de la réserver : l'erreur `already_taken` doit apparaître.
2. B n'est pas dans le cercle d'A : il ne doit voir ni ce cercle, ni ses parts, ni le profil d'A.
3. Une écriture directe doit échouer pour tout le monde, par exemple `insert into circle_parts ...` avec la clé anon.
4. Après `delete_my_account()` par A, vérifie que ses sourates lues restent comptées sans nom, et que ses sourates réservées sont libres.
5. Lance l'outil de contrôle de sécurité de Supabase (Advisors) et corrige toute alerte.

Si le SQL signale une erreur, envoie-moi le message : je corrige.

## Vie privée

- Aucune position GPS n'est stockée : les horaires de prière se calculent sur le téléphone.
- Aucun suivi des absences : « Qui va à la mosquée ? » ne garde que les signaux positifs.
- Aucune publicité, aucune revente de données.
- Pense à une politique de confidentialité, et fais vérifier par un juriste la conformité avec la loi sénégalaise sur les données personnelles avant le lancement.

## Suite prévue

1. Design system Expo (verre dépoli, thème nuit étoilée / émeraude / or).
2. Écrans : connexion, accueil, cercle, Coran, tasbih.
3. Téléchargement et intégration du texte du Coran (arabe, transcription, français) dans l'app, avec vérification des licences.
4. Notifications locales (prières, verset du jour) et notifications push pour les cercles (fonction serveur, avec la clé `service_role` côté serveur uniquement).
5. Nettoyage automatique des signaux de prière anciens (tâche planifiée).
