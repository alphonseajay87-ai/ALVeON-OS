# ALVéON OS

Agent de code et assistant personnel qui tourne **100 % hors-ligne** sur iPhone : modèle GGUF local (llama.cpp + Metal), mémoire persistante, projets, fichiers, outils d'agent. Aucun serveur, aucune API, aucun appel réseau dans l'app.

## Architecture

```
Interface SwiftUI (projets · chat · fichiers · modèles · benchmark · mémoire)
        │
   AgentRunner : prompt → génération → <tool_call> → [accord] → résultat → …
        │          ToolCallParser · ToolExecutor · ContextBudget
        │
   Stockage local : ProjectSandbox (fichiers confinés au projet) · MemoryStore · ChatStore
        │
   InferenceEngine (protocole) ← LlamaEngine (llama.cpp) | MockEngine (hors Mac uniquement)
        │
   Modèle GGUF importé via Fichiers → stocké dans l'app
```

Changer de modèle = importer un autre `.gguf`. Tout le code llama.cpp est dans `Runtime/LlamaEngine.swift`.

## Permissions de l'agent

| Action | Accord |
|---|---|
| Lire, lister, chercher, mémoire (lecture/ajout), plan, créer un dossier | automatique |
| Écrire, modifier, supprimer un fichier ; oublier un souvenir | **demandé à chaque fois**, avec aperçu |

Les chemins sont confinés au dossier du projet (`..`, chemins absolus et liens symboliques refusés).

## Obtenir l'IPA

1. Dans le dépôt GitHub : onglet **Actions** → **Build ALVeON OS IPA** → **Run workflow** (ou simple push sur `main`).
2. Quand c'est vert : ouvrir l'exécution → **Artifacts** → télécharger `ALVeON-OS-ipa` → dézipper → `ALVeON-OS.ipa`.
3. Installer avec **Sideloadly** (Apple ID gratuit : l'app expire après 7 jours, il faut la réinstaller).

iOS **16.4 minimum** (imposé par llama.cpp). Le workflow vérifie que le vrai moteur llama.cpp est bien lié à l'app avant de produire l'IPA.

La version de llama.cpp est épinglée (`LLAMA_TAG: b11429`) : le code Swift est écrit contre son `llama.h`. Ne la changez pas sans revérifier `LlamaEngine.swift`.

## Utiliser

1. Copier un `.gguf` sur l'iPhone (app Fichiers).
2. ALVéON OS → ☰ → **Modèles** → *Importer un modèle GGUF* → *Charger*.
3. Les projets sont visibles dans Fichiers → ALVéON OS → `Projects`.

## Choisir le modèle par défaut : Benchmark

☰ → **Benchmark** : pour Qwen2.5-Coder 1.5B, Qwen2.5-Coder 3B et Qwen3 4B (Q4_K_M), mesure le chargement, la vitesse, la mémoire et la **marge avant fermeture par iOS**. « Copier le résumé » pour partager les chiffres.

## Jalons

- [x] **M1** Chat hors-ligne, import GGUF, mémoire, projets, fichiers, outils, benchmark
- [ ] **M2** Compétences locales (Markdown), résumé automatique de l'historique
- [ ] **M3** Fonctions en ligne facultatives (web, GitHub, Gmail), uniquement sur demande
- [ ] **M4** Siri / App Intents
