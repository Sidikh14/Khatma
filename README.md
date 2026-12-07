# Khatma – Déploiement sur Vercel

## Pourquoi tu avais une erreur 404 ?
Ton fichier s'appelait `khatma-v2.html`. Sur Vercel, la racine `/` cherche automatiquement un fichier nommé **`index.html`**.

## Fichiers inclus dans ce package
- `index.html` : Ton application complète (renommée depuis `khatma-v2.html` et reliée au manifeste PWA).
- `vercel.json` : Configuration Vercel pour rediriger toutes les routes vers `index.html` et éviter les erreurs 404.
- `manifest.json` : Permet à tes amis d'installer l'application sur l'écran d'accueil (Android & iOS).
- `sw.js` : Service Worker pour le fonctionnement hors-ligne et le chargement rapide.
- `icon.svg` : Icône de l'application (croissant doré sur fond nuit étoilée).
- `package.json` : Métadonnées du projet.

## Étapes de déploiement
1. Décompresse le fichier `khatma-vercel-deploy.zip` à la racine de ton dépôt GitHub (ou glisse-dépose le dossier directement sur Vercel).
2. Dans Vercel, vérifie que **Framework Preset** est sur **Other** et que **Output Directory** est laissé vide (ou `.`).
3. Clique sur **Deploy** : ton application sera accessible à la racine `/` sans erreur 404.
