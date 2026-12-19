# Projets et tâches

Suivi des projets événementiels et de leurs tâches. Il propose des vues Kanban, une chronologie, une vue par client et des graphiques de charge. Les listes (états, responsables, pilotes, créas, responsables production, clients) se règlent dans **Paramètres**.

L'application tient dans une seule page statique (`index.html`). Les données sont dans **Supabase** et se mettent à jour en direct entre utilisateurs.

## Fichiers

| Fichier | Rôle |
|---|---|
| `index.html` | L'application. Dans **Tâches** (vues Toutes, Par projet, Kanban) et dans l’onglet Tâches d’une fiche projet, la ligne « + Ajouter une tâche » enregistre une tâche à chaque Entrée, sans fiche à valider ; une liste collée donne une tâche par ligne. **Paramètres → Modèles de tâches** : une liste de tâches par état d’avancement (et, pour un état, une liste propre à une typologie qui remplace la liste par défaut), avec date limite relative au début, à la fin ou à la deadline du projet, responsable pris dans le projet et étiquette ; ajoutée automatiquement quand un projet passe à cet état (réglable état par état) ou en un clic depuis la fiche. Une tâche déjà dans le projet (même nom, même terminée ou archivée) n’est jamais ajoutée deux fois, même après des allers-retours entre états. Réglages dans `settings/options` → `modeles.parEtat` ; l’ancien format (`auto` + `listes`) est lu comme la liste de l’état choisi |
| Emails des tâches | **Paramètres → Emails des tâches** (désactivé par défaut) : email à la personne à qui on confie une tâche (regroupé, 2 minutes après, jamais à soi-même) et rappel la veille de la date limite à l’heure choisie. File `private.taches_notif`, envoi toutes les 5 minutes par `pg_cron` via Resend, même clé et même expéditeur que l’email hebdomadaire (SQL : `supabase/migrations/taches/002_taches_notifications.sql`) |
| `caisse.html` | Module Caisse (avances, dépenses des ouvriers, coût par projet), visible seulement par les super admins, la facturation et les personnes ajoutées dans ses Réglages |
| `app.html` | Application des intervenants (installable sur le téléphone) : déclarer une dépense par vocal, photo du ticket ou texte, voir son solde. Ouverte avec un lien personnel créé dans Caisse → Intervenants → « 📱 Lien » ; serveur : fonction `caisse-app` |
| Onglet **Mobilier** (`index.html`) | Stock du mobilier Clic Event (photos, quantités, hors service) et réservations par projet / tâche, façon boutique (catalogue, + / −, panier). La base refuse toute réservation qui dépasse le stock (SQL : `supabase/migrations/mobilier/`) |
| Pointage (`app.html` + `caisse.html` → **Pointages**) | Les intervenants pointent leur entrée et leur sortie dans les dépôts (Mobilier → lieux) en scannant, dans لاكيس (bouton ⏱️), le QR code collé à l’entrée. Le QR est signé par le serveur (clé dans `caisse_pointage_config`, jamais envoyée au navigateur) ; la position du téléphone est comparée à celle du dépôt. Un pointage loin du dépôt, sans GPS ou envoyé longtemps après (hors réseau) arrive « à valider ». Dans la caisse, onglet **Pointages** : heures par intervenant et par jour, oublis de sortie, corrections, export Excel, et pour chaque dépôt : ouverture au pointage, position fixée sur place, rayon accepté, QR code à imprimer ou à remplacer. Les responsables de dépôt pointent aussi dans l’appli Dépôt (`depot.html`, actions `presence` et `annuler_presence` de `mobilier-depot`, logique dans `pointage.ts`) ; une personne présente dans les deux applis est reliée à son intervenant (`mobilier_depot.ouvrier_id`, réglable dans l’onglet Pointages) et pointe à son nom dans les deux. SQL : `supabase/migrations/caisse/001_caisse_pointage.sql` et `002_pointage_depot.sql` ; serveur : actions `pointer`, `annuler_pointage` et `qr_depot` de `caisse-app` |
| `depot.html` | Application du responsable dépôt (installable sur le téléphone) : commandes de mobilier à sortir et à rentrer, quantités sorties et rentrées, sans les prix. Ouverte avec un lien personnel créé dans Mobilier → « Dépôt » (super admin) ; serveur : fonction `mobilier-depot` |
| `taches.html` | Écran « Mes tâches » pour le téléphone (installable) : les tâches dont je suis responsable, groupées par échéance, à cocher sur le terrain, et mon lien d’abonnement agenda. Même compte et mêmes droits que `index.html` ; lien « Mes tâches » dans le menu. Service : `taches-sw.js` |
| Fonction `taches-agenda` | Abonnement agenda des tâches et projets (Google Agenda, Outlook, téléphone) : renvoie au format `.ics` les tâches avec date limite et les projets (dates et échéance ; réglage par personne : aucun, les siens ou tous) de la personne dont le lien secret est donné. Lien créé, remplacé ou coupé dans `taches.html` ; seule l’empreinte du jeton est en base (`agenda_liens`, SQL : `supabase/migrations/taches/`). Déployer avec `verify_jwt = false` |
| `bureau-sw.js` | Notifications du bureau (cloche 🔔 de `index.html`) : quand le dépôt sort moins de pièces que commandé, le créateur du projet est prévenu, même page fermée s’il a activé les notifications sur son appareil |
| `config.js` | Adresse et clé publique du projet Supabase |
| `supabase/schema.sql` | Référence complète de la base (tables, fonctions, sécurité RLS, temps réel, dossiers de fichiers), Caisse et Mobilier compris, régénérée depuis la base réelle |
| `supabase/migrations/mobilier/` | Scripts numérotés du module Mobilier, dans l'ordre où ils ont été appliqués |
| `supabase/migrations/caisse/` | Scripts numérotés des ajouts à la caisse (001 pointage dans les dépôts, 002 pointage depuis l’appli Dépôt) |
| `supabase/migrations/taches/` | Scripts numérotés des ajouts aux tâches (001 abonnement agenda, 002 emails des tâches, 003 projets dans l’agenda, 004 responsable production) |

## Mise en place

1. **Base de données.** Dans le projet Supabase, ouvre *SQL Editor* et exécute `supabase/schema.sql`. Les données ne sont pas dans ce dépôt public : elles sont uniquement dans Supabase.
2. **Fonction serveur.** Déploie `supabase/functions/admin-users`. Elle crée les comptes, change les mots de passe et supprime les comptes avec la clé `service_role`, qui ne quitte jamais le serveur. Seuls les administrateurs peuvent l'appeler.

   ```bash
   supabase functions deploy admin-users
   ```
3. **Comptes.** Crée le premier administrateur avec les deux lignes à la fin de `schema.sql`, puis donne-lui un mot de passe dans le tableau de bord Supabase. Ensuite, tout se gère dans l'application, sous **Paramètres → Utilisateurs** : créer un compte (email + mot de passe provisoire), changer le rôle, définir un nouveau mot de passe ou supprimer un compte. Chacun peut changer son mot de passe avec **Mon mot de passe**.

   Les rôles possibles :
   Tout le monde voit tous les projets et toutes les tâches.
   - **Lecture seule** : consulte sans rien modifier.
   - **Membre** : crée, modifie et supprime projets et tâches.
   - **Administrateur** : comme un membre, et gère en plus les paramètres et les comptes.

   Ces droits sont appliqués par la base elle-même (RLS), pas seulement par l'interface.
4. **Configuration.** Dans `config.js`, mets l'URL du projet et la clé *publishable*. On les trouve dans *Project Settings → API Keys*.
5. **Lien de connexion par email (secours).** Dans *Authentication → URL Configuration*, mets l'adresse de la page publiée comme *Site URL*, et ajoute-la aussi aux *Redirect URLs*. Par exemple : `https://ton-compte.github.io/projets-et-taches/`.
6. **Publication.** Dans le dépôt GitHub, ouvre *Settings → Pages* et choisis *Deploy from a branch*, branche `main`, dossier `/ (root)`.

## Sécurité

- **Clé publique.** La clé présente dans `config.js` est publique par nature. La protection vient de deux choses : la connexion par email et mot de passe, et les règles RLS qui n'ouvrent les données qu'aux comptes de `app_users`, selon leur rôle.
- **Clé `service_role`.** Ne mets jamais cette clé dans le dépôt.
