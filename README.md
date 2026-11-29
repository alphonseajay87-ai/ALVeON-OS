# ALVéON OS

Agent de code et assistant personnel qui tourne **100 % hors-ligne** sur iPhone : modèle GGUF local (llama.cpp + Metal), mémoire persistante, projets, fichiers, outils d'agent. Aucun serveur, aucune API.

## Architecture

```
Interface SwiftUI (sidebar projets · chat · fichiers · modèles · benchmark · mémoire)
        │
   AgentRunner  ── boucle : prompt → génération → <tool_call> → [accord] → résultat → …
        │            ├─ ToolCallParser   (format Qwen/Hermes, tolérant aux erreurs)
        │            ├─ ToolExecutor     (outils + demandes d'accord)
        │            └─ ContextBudget    (découpe de l'historique)
        │
   Stockage local : ProjectSandbox (fichiers confinés au projet) · MemoryStore · ChatStore
        │
   InferenceEngine (protocole)  ←  LlamaEngine (llama.cpp)  |  MockEngine (tests/simulateur)
        │
   Modèle GGUF importé via Fichiers → Documents/Models
```

Changer de modèle = importer un autre `.gguf`. Changer de moteur = implémenter `InferenceEngine`.

## Permissions de l'agent

| Action | Accord |
|---|---|
| Lire, lister, chercher, mémoire (lecture/ajout), plan, créer un dossier | automatique |
| Écrire, modifier, supprimer un fichier ; oublier un souvenir | **demande à chaque fois** (aperçu affiché) |
| Réseau | aucun appel réseau dans l'app |

Tous les chemins sont confinés au dossier du projet (`..`, chemins absolus et liens symboliques refusés).

## Construire l'IPA (GitHub Actions)

1. Pousser ce dossier dans un dépôt GitHub (branche `main`).
2. L'onglet **Actions** lance `Build ALVéON OS IPA` : tests sur simulateur + IPA non signée.
3. Télécharger l'artefact `ALVeON-OS-ipa` → `ALVeON-OS.ipa`.
4. Installer avec **Sideloadly** (Apple ID gratuit : l'app expire au bout de 7 jours, il faut la réinstaller).

La version de llama.cpp est épinglée dans le workflow (`LLAMA_TAG_DEFAULT`) ; on peut la changer à la main au lancement (« Run workflow »). L'API C de llama.cpp n'est utilisée que dans `Runtime/LlamaEngine.swift`.

## Utiliser

1. Copier un `.gguf` sur l'iPhone (app Fichiers).
2. ALVéON OS → menu ☰ → **Modèles** → *Importer un modèle GGUF* → *Charger*.
3. Discuter ou coder. Les projets sont dans Fichiers → ALVéON OS → `Projects`.

## Choisir le modèle par défaut : Benchmark

Menu ☰ → **Benchmark**. Importer Qwen2.5-Coder 1.5B, Qwen2.5-Coder 3B et Qwen3 4B (Q4_K_M), les cocher, lancer. Pour chacun, avec contexte 2048 et 4096 : temps de chargement, vitesse du prompt, vitesse de génération, mémoire utilisée, **marge avant fermeture par iOS**, température de l'appareil. « Copier le résumé » pour partager les chiffres.

Si iOS ferme l'app pendant un chargement, l'app le détecte au relancement, ne reboucle pas et propose de réduire le contexte.

## Tests

`ALVeONOSTests` : analyse des appels d'outils, bac à sable de fichiers (évasions, symlinks), lecteur GGUF, mémoire, découpe du contexte, boucle d'agent complète avec accord/refus (moteur factice). Lancés par la CI à chaque push.

## Jalons

- [x] **M1** Chat hors-ligne, import GGUF, mémoire, projets, fichiers, outils de base, benchmark
- [ ] **M2** Compétences locales (fichiers Markdown chargés à la demande), `PROJECT.md` enrichi, résumé automatique de l'historique
- [ ] **M3** Fonctions en ligne facultatives (recherche web, GitHub, Gmail) — uniquement sur demande explicite
- [ ] **M4** Raccourcis Siri / App Intents, partage de fichiers vers un projet
