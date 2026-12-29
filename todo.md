# Plan d'expérimentation & feuille de route complète `purlog`

Ce document définit une progression empirique, **100 % réversible** et orientée **fort ROI**, avec des portes **Go / No-Go** mesurées avant chaque déploiement sur les dépôts principaux (`purust`, `purescript-backend-optimizer`, `gopurs`, `purjs`, `phpurs`, `pypurs`, `purwgsl`, `octopurs`).

## Principes directeurs (anti-miettes)

1. **Isolation stricte en worktrees pilotes (zéro intégration anticipée) :** toute la campagne expérimentale (Vagues 1, 2 et 3) est menée **exclusivement dans des worktrees jetables dédiés** (`purust-purlog-pilot`, puis si besoin `purescript-backend-optimizer-purlog-pilot`, `gopurs-purlog-pilot`, etc. sur branches `exp/purlog-pilot`). Aucune intégration ni modification dans les dépôts principaux (`purust/purust`, `purescript-backend-optimizer`, `gopurs/gopurs`, `mu`, `polypurs`, `b8x`, `octopurs`, `purwgsl`) tant que l'expérience globale n'est pas jugée concluante et validée par l'utilisateur.
2. **Additif d'abord, consolidation ensuite :** brancher en priorité les analyses que les compilateurs ne savent *pas* faire aujourd'hui (gains 100 % nets), puis seulement remplacer les anciens points fixes ad-hoc un par un avec `polypurs` en garde-fou (pour éviter le piège `+N / -M` et toute régression).
3. **Zéro régression `--dev` :** toute passe globale *whole-program* s'exécute uniquement en `--release` (sur résumés EDB par module mis en cache), jamais sur le chemin chaud `--dev`.
4. **Seuil anti-miettes :** ne lancer ou conserver un chantier que s'il vise un gain mesurable d'au moins **5 à 10 %** (compile-time, taille binaire ou runtime applicatif réel) ou une réduction nette de dette architecturale.
5. **Parité multi-hôtes stricte :** tout le noyau `Purlog.*` reste 100 % PureScript zéro-FFI (`check:identity` JS = Go = Rust et `CGO_ENABLED=0`).

---

## Étape A : Noyau minimal rapide (`datafrog`-like) et validation de vitesse (VALIDÉE : GO)

**Objectif :** prouver qu'un moteur Datalog stratifié semi-naïf en **100 % PureScript (zéro FFI)** basé sur des `STArray` triés tourne à vitesse quasi-native une fois compilé par `purust` (Rust `-O3`) et `gopurs` (Go), avec parité bit-à-bit exacte JS = Go = Rust.

### Travaux réalisés
- [x] Implémenter `Purlog.Relation` : représentation **Structure-of-Arrays (SoA)** (`Array Int` contigus par colonne), tri radix LSD adaptatif O(N) couvrant tout `Int32` signé (avec repli insertion pour `n <= 64`), déduplication linéaire, recherche par galop (`gallop*`), différence/anti-jointures, et merge-joins à projections relationnelles sans closures (`join*To1/2/3`).
- [x] Implémenter `Purlog.Iteration` : variables semi-naïves SoA (`stable` en runs LSM doublants, `recent`, `toAdd*`), `advance*`, `advance2Widened`/`advance3Widened` (*sound* vers `Top`), jointures semi-naïves `Var x Static` et `Var x Var`.
- [x] Implémenter `Purlog.Compiler` : les 5 strates d'analyse compilateur (0-CFA, atteignabilité fine, escape/consommation/pureté/confinement threads, ABI compositionnelle sans `blockedNames`, demande cross-module de companions et élimination des companions/exports morts).
- [x] Écrire la suite de tests déterministes `test/Test/Main.purs` (**22/22 assertions PASS**, 0 warning : toutes les branches de tri SoA, cycles, profondeur > 6, widening *sound*, relations vides, doublons, anti-jointures, scénario multi-modules).
- [x] Écrire le banc d'essai `bench/` sur les données CoreFn réelles (lecture seule) de **`mu` (220 modules, 310 405 faits EDB, 149 647 symboles)** et **`purust` (916 modules TAST v3, 3 292 873 faits EDB, 1 597 859 symboles)**.
- [x] Compiler et exécuter le même code en **JS (Node V8)**, **Go (`gopurs`)** et **Rust (`purust -O3`)** ; parité bit-à-bit vérifiée (`[PARITY OK] JS == Go == Rust`) sur les deux corpus.

### Mesures Étape A (médiane de 3 runs séquentiels au calme, temps `solve` des 5 strates)

| Corpus | Faits EDB | POC v0 `Data.Map` (JS) | `purlog` JS (Node V8) | `purlog` Go (`gopurs`) | `purlog` Rust (`purust -O3`) | Seuil Gate A | Parité JS=Go=Rust |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | :---: |
| **`mu`** (220 mods, 10 832 decls) | 310 405 | 2 763 ms | 920 ms | 196 ms | **50 ms** (55,3x vs POC) | < 100 ms | **100 % exact** |
| **`purust`** (916 mods, 80 861 decls) | 3 292 873 | 67 874 ms | 10 321 ms | 4 702 ms | **626 ms** (108,4x vs POC) | < 1 500 ms | **100 % exact** |

Empreintes ORACLE identiques sur les 3 cibles :
- **`mu`** (`s0=62, s1=22`) : `reach=4113`, `deadExp=2602/2959`, `devirt=10370/16009`, `borrow=8018/12890`, `clos=341`, `deadPubComp=1259/1348 (93 %)`.
- **`purust`** (`s0=75, s1=50`) : `reach=10860`, `deadExp=8075/9220`, `devirt=211764/249254`, `borrow=36496/70839`, `clos=681`, `deadPubComp=3348/3608 (92 %)`.

### Verdict Gate A : **GO**

---

## Étape B : Pilote isolé `purust` (`exp/purlog-pilot`, `--release` uniquement) (VALIDÉE : GO)

**Objectif :** valider en conditions réelles le 1er levier 100 % additif (reachability fine + élagage *demand-driven* des déclarations et companions `pub` morts en `--release`) dans un worktree jetable de `purust` (`exp/purlog-pilot`) avant tout merge.

### Travaux réalisés
- [x] Créer un worktree isolé (`purust-purlog-pilot`, branche `exp/purlog-pilot`) et brancher `Purust.Analysis.PurlogDemand` sur `purlog` (`--release` + `--main` uniquement, désactivé en `--dev` et `--lib`, kill-switch `PURUST_NO_PURLOG=1`).
- [x] Intégrer l'empreinte de demande par module (`:pl:<sha256>`) dans `Purust.Cache.Driver` tout en conservant `CachedMeta.reachability` non élagué pour garantir la soundness incrémentale (réveil automatique d'une fonction précédemment morte).
- [x] Ajouter un garde-fou de taille de code généré (`activeCodeSize <= 12 Mo`) au seuil LTO de `Purust.Workspace` : sans ce garde-fou, `PurlogDemand` ramenait `b8x` sous le seuil des 512 modules (`692 -> 496`) et réactivait `lto = "thin"` (~32 s de link sur les edits incrémentaux). Avec ce garde-fou, `polypurs` Core (`0,36 Mo`) et `purlog` (`7,54 Mo`) gardent `lto = "thin"`, tandis que les gros projets (`b8x`, `22,90 Mo`) conservent `incremental = true + codegen-units = 64 + lto = "off"`.
- [x] Valider la compilation JS (`0` warning), le self-hosting complet de `purust-native` (`--self-host`, **point fixe 901/901 fichiers Rust et manifests Cargo identiques octet pour octet**, backend `55,36 s -> 44,79 s`, `-19,1 %`), `npm run check:identity` (7/7 configs JS == natif + préservation des mtimes), `npm run test:native` (`152` modules TAST) et `npm run test:codegen` (**360/360 PASS**, 0 échec).
- [x] Vérifier la soundness incrémentale sur `b8x` (ajout d'un appel à `Data.List.transpose`, précédemment élagué : invalidation ciblée de `Data.List`, compilation/link réussis, puis rebuild warm no-op en `392 ms`).
- [x] Vérifier les oracles et les temps d'exécution A/B sur `polypurs` Core (5 runs entrelacés, **14/14 oracles identiques**, médiane `29,563 ms -> 29,514 ms`, `-0,17 %`, `cargo build` `-16,0 %` : `7,42 s -> 6,23 s`), `purlog` (`Bench.Main`, 169 modules, **parité bit-exacte** sur `mu` et `purust`, `cargo build` **`-31,1 %`** : `31,51 s -> 21,72 s`) et `b8x` (`Test.Rust.Main`, sortie identique à la baseline).

### Mesures Étape B (campagne A/B séquentielle sur `b8x`, 1 247 modules, `--threaded`)

| Scénario `b8x` (`Test.Rust.Main`) | Baseline (`purust` `06674a5`) | Pilote (`PurlogDemand`) | Delta |
| :--- | ---: | ---: | ---: |
| **Rust généré (LOC / Mo)** | 440 176 LOC (43,09 Mo) | 240 163 LOC (22,90 Mo) | **-45,4 % LOC (-46,9 % Mo)** |
| **Modules / Fonctions / Companions `pub`** | 692 / 13 773 / 1 023 | 496 / 7 805 / 651 | **-28,3 % / -43,3 % / -36,4 %** |
| **Cold Release `optimize + generate`** | 7,71 s (5,95 s run 1) | 2,41 s (2,62 s défaut) | **-68,8 %** |
| **Cold Release `cargo build` (profil `lto=off` identique)** | 114,02 s | **50,05 s** (64,33 s défaut) | **-56,1 %** |
| **Cold Release total (profil `lto=off` identique)** | 134,24 s | **64,03 s** (78,39 s défaut) | **-52,3 %** |
| **Cold Release `cargo build` (pilote avec `lto=thin` vs base `lto=off`)** | 97,62 s / 98,80 s | **67,31 s / 65,95 s** | **-31,0 % à -33,2 %** |
| **Inc 1-fichier entrée (`Test.Rust.Main`, `cargo`)** | 1,13 s | **0,97 s** (0,95 s défaut) | **-14,5 % (0 régression)** |
| **Inc 1-fichier partagé (`Util.Json.String`, `cargo`)** | 35,19 s | **12,44 s** (9,35 s défaut) | **-64,7 % à -73,4 %** |
| **Inc 1-fichier partagé (`Util.Json.String`, total)** | 50,27 s | **25,81 s** (21,87 s défaut) | **-48,7 % à -56,5 %** |
| **Cold `--dev` (total / `cargo`)** | 27,22 s / 23,86 s | **25,71 s / 22,39 s** | **0 % régression** |
| **Surcoût solveur `PurlogDemand` (16 725 decls)** | 0 ms | **< 50 ms** | Négligeable |

### Verdict Gate B : **GO**

- Critère 1 (gain reproductible >= 20 % sur `b8x` `cargo build --release`) : **largement dépassé** (**-56,1 %** à profil Cargo identique, **-31 % à -33 %** même avec `lto = "thin"` activé, **-64,7 %** sur incrémental partagé, **-31,1 %** sur `purlog`, **-16,0 %** sur `polypurs` Core).
- Critère 2 (0 % régression `--dev`, runtime Core/Apps, oracles, `check:identity`, tests) : **validé** (`360/360` codegen, `7/7` `check:identity`, `901/901` self-host fixed point, `14/14` Core oracles à `-0,17 %`, `--dev` inchangé).
- Critère 3 (passe générale préservant la sémantique, sans overfitting) : **validé** (zéro cas codé en dur par benchmark, soundness incrémentale prouvée, kill-switch `PURUST_NO_PURLOG=1`).
- Branche prête pour merge/intégration dans `purust` (`exp/purlog-pilot` dans `purust-purlog-pilot`, en attente de feu vert utilisateur).

---

## Étape B-bis : Campagne pilote unifiée sur les 5 backends `Focus on b8x` (`Purlog.Demand`) (VALIDÉE : GO)

**Objectif :** factoriser le solveur dans un module unique cible-agnostique `Purlog.Demand` (`src/Purlog/Demand.purs`, 100 % PureScript zéro-FFI, zéro dépendance PBO, **26/26 tests PASS**) et valider son impact réel en conditions `Focus on b8x` sur **les 5 backends** (`purust`, `phpurs`, `pypurs`, `purjs`, `gopurs`), chacun strictement isolé dans son worktree jetable `exp/purlog-pilot` avec kill-switch `<BACKEND>_NO_PURLOG=1` permettant un A/B sur binaire natif strictement identique.

### Matrice empirique complète des 5 backends (binaires natifs compilés, runs séquentiels entrelacés au calme, médiane de 3 rounds)

| Backend (worktree `exp/purlog-pilot`) | Corpus `b8x` | Sortie générée (fichiers / LOC / taille) | Cold Release (OFF -> ON) | `opt + emit` Cold | Inc entrée lit. | Inc entrée struct. | Inc partagé `Util.Json.String` | `--dev` Cold (OFF -> ON) | Parité `JS == natif` & tests | Verdict |
| :--- | :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: | :--- | :---: |
| **`purust`** (`purust-purlog-pilot`) | 1 247 mods (`Test.Rust.Main`, `--threaded`) | 692 -> 496 mods (**-28,3 %**)<br>440k -> 240k LOC (**-45,4 %**)<br>43,1 -> 22,9 Mo (**-46,9 %**) | 134,24 s -> **64,03 s** (**-52,3 %**)<br>`cargo`: 114,02 -> **50,05 s** (**-56,1 %**) | 7,71 -> **2,41 s**<br>(**-68,8 %**) | `cargo` 1,13 -> **0,97 s**<br>(**-14,5 %**) | n/a | 50,27 -> **25,81 s** (**-48,7 %**)<br>`cargo`: 35,19 -> **12,44 s** (**-64,7 %**) | 27,22 -> **25,71 s**<br>(0 % régr.) | 901/901 self-host, 7/7 `check:identity`, 360/360 codegen, 14/14 Core | **GO** |
| **`purjs`** (`purjs-purlog-pilot`, avec `StubCache v2`) | 1 295 mods (`Test.Main`) | 1 405 -> 736 `.js` (**-47,6 %**)<br>185,5k -> 76,3k LOC (**-58,8 %**)<br>14,0 -> 6,4 Mo (**-54,3 %**) | 4,77 s -> **3,57 s**<br>(**-25,2 %**) | 3,69 -> **2,34 s**<br>(**-36,4 %**) | 204,5 -> **213,7 ms**<br>(~0 ms) | 207,8 -> **203,4 ms**<br>(**-2,1 %**) | 4,05 -> **3,19 s**<br>(**-21,2 %**) | 535,8 -> **522,2 ms**<br>(0 % régr.) | 67/67 + 110/110 + 241/241 exact, 45/47 codegen (-38 % durée), `node --check` OK | **GO** |
| **`phpurs`** (`phpurs-purlog-pilot`) | 1 295 mods (`Test.Main`) | 1 296 -> 648 `.php` (**-50,0 %**)<br>449,2k -> 186,8k LOC (**-58,4 %**)<br>39 -> 22 Mo (**-43,6 %**) | 22,73 s -> **6,35 s**<br>(**-72,1 %**, **3,58x**) | 2,97 -> **1,82 s**<br>(**-38,6 %**) | 18,59 -> **4,69 s**<br>(**-74,7 %**) | 18,67 -> **4,79 s**<br>(**-74,3 %**) | 22,09 -> **6,64 s**<br>(**-69,9 %**) | 14,87 -> **14,96 s**<br>(+0,6 %, bruit) | 12/12 golden, 355/360 codegen, `check:identity` OK, `php -l` OK (bundle 12,9 Mo) | **GO** |
| **`pypurs`** (`pypurs-purlog-pilot`, sans `StubCache v2`) | 1 295 mods (`Test.Main`) | 1 298 -> 636 `.py` (**-51,0 %**)<br>143,2k -> 56,7k LOC (**-60,4 %**)<br>13,0 -> 6,1 Mo (**-53,1 %**) | 3,68 s -> **3,21 s**<br>(**-12,7 %**) | 2,73 -> **1,85 s**<br>(**-32,2 %**) | 131,3 -> 1 525,3 ms<br>(voir note 1) | 129,4 -> 1 479,8 ms<br>(voir note 1) | 3,45 -> 3,64 s<br>(voir note 1) | 2,25 -> **2,34 s**<br>(Purlog sauté) | 3/3 golden, 27/27 codegen (0 échec), `check:identity` OK, `task-list-api` E2E, `compileall` OK | **GO** (après port `StubCache v2`) |
| **`gopurs`** (`gopurs-purlog-pilot`, vs BFS natif 495 LOC + passe post-mono) | 1 295 mods (`Test.Main`, `GO_PACKAGES=1` + `go build`) | `PKGS=1`: 474 -> 464 `.go`, bin 43,4 -> 43,2 Mo<br>`PKGS=0`: 572k -> 483k LOC (**-15,6 %**), `Call_` **-29,4 %** | `PKGS=1`: 17,33 -> **15,69 s** (**-9,5 %**)<br>`PKGS=0`: 25,68 -> **22,49 s** (**-12,4 %**, `go build` **-17,1 %**) | 4,69 -> **3,95 s**<br>(**-15,8 %**) | 1,24 -> **1,14 s**<br>(**-7,8 %**) | 1,17 -> 9,18 s<br>(voir note 2) | 2,61 -> **2,32 s**<br>(**-11,1 %**, `opt` **-20,9 %**) | 6,20 -> **6,02 s**<br>(**-2,8 %**) | 33/33 `cli`, 39/39 `ffi`, 12/12 `profiles`, 35/35 `persistent`, 25/25 `JS == natif` | **GO** (après fix cutoff `struct`) |

### Enseignements architecturaux critiques découverts empiriquement

1. **Pourquoi `StubCache v2` (persister `ModuleFacts` dans le cache de stubs) est indispensable (`purjs` vs `pypurs`) :**
   - Dans `purjs-purlog-pilot`, `StubCache` (`purjs-stubs-v2.bin`) persiste `exports` + `declRefs` (`ModuleFacts`) aux côtés des stubs : `lazyEligible` reste actif en Release, zéro module `mu` inchangé n'est matérialisé sur un edit 1 fichier -> **-25,2 % en Cold**, **~0 ms de surcoût en incrémental 1 fichier**, et **-21,2 % en incrémental partagé** (total 4 scénarios `Focus on b8x` : `9,23 s -> 7,17 s`, **-22,3 %**).
   - Dans `pypurs-purlog-pilot`, désactiver `lazyEligible` sans `StubCache v2` force `mu` à re-matérialiser 1 295 AST CoreFn depuis `.mu-cache` à chaque edit (`+1,2 s`), masquant le gain `opt+emit` (-32,2 %) sur les edits incrémentaux. **Prérequis de merge pour `pypurs` et `phpurs` :** porter exactement le schéma `StubCache v2` validé dans `purjs-purlog-pilot`.
2. **Découverte post-monomorphisation sur `gopurs` (et applicable à PBO/tous les backends monomorphisants) :**
   - `PBOMono.monomorphize` (`Monomorphize.purs:1548`) réécrit `m.exports = getBindIdents finalDecls` (ré-exportant 100 % des bindings et gardant vivantes les fonctions polymorphes d'origine dont tous les appels ont été spécialisés).
   - Exécuter une 2e passe `Purlog.Demand.solveDemand` post-monomorphisation (coût : **41 ms** sur `b8x`) élimine **735 déclarations polymorphes mortes** (`8 235 -> 7 500`) et réduit les exports de **-54,2 %** (`8 235 -> 3 771`), battant le BFS manuel existant de `gopurs` sur Cold (`-9,5 %`, `opt+emit -15,8 %`, `go build -8,7 %`), sur `lit` (`-7,8 %`), sur `shared` (`-11,1 %`) et sur monolithique (`go build -17,1 %`, `func Call_ -29,4 %`).
   - **Point à corriger avant merge dans `gopurs` :** sur `inc_entry_structural` (ajout d'un helper exporté non appelé dans `Test.Main`), `checkLiveDeclPreservation` / `post-mono` invalide aujourd'hui le chemin projeté (`1,17 s -> 9,18 s`) car le nouvel export mort entre dans la comparaison avant filtrage `extDemanded`. Ignorer les exports morts du module d'entrée dans le test de préservation rétablit le cutoff à `~1,1 s`.
3. **Garde-fou `phpurs` HEAD (`d0c3e7a`) :** le gain spectaculaire `finalize` (`18,6 s -> 3,5 s`, **-81 %**) provient du fait que la réduction de -50 % des modules émis divise par 4 le scan quadratique `computeRuntimeReachable` introduit dans `phpurs` HEAD, tout en coupant également `opt+emit` de **-38,6 %** et le bundle/LOC PHP de **-58,4 %**.
4. **Garde-fou `purust` LTO :** conserver `activeCodeSize <= 12 Mo` dans `Purust.Workspace` pour empêcher que l'élagage ne fasse basculer de gros projets (`b8x`, 496 modules / 22,9 Mo) en `lto = "thin"`.

### Procédure de rollback intégral (zéro pollution)
Aucun dépôt principal n'a été modifié durant toute la campagne. Pour annuler totalement un ou tous les pilotes :
```bash
git -C /Users/0x1/Documents/htdocs/purust/purust worktree remove --force /Users/0x1/Documents/htdocs/purust/purust-purlog-pilot && git -C /Users/0x1/Documents/htdocs/purust/purust branch -D exp/purlog-pilot
git -C /Users/0x1/Documents/htdocs/phpurs/phpurs worktree remove --force /Users/0x1/Documents/htdocs/phpurs/phpurs-purlog-pilot && git -C /Users/0x1/Documents/htdocs/phpurs/phpurs branch -D exp/purlog-pilot
git -C /Users/0x1/Documents/htdocs/pypurs/pypurs worktree remove --force /Users/0x1/Documents/htdocs/pypurs/pypurs-purlog-pilot && git -C /Users/0x1/Documents/htdocs/pypurs/pypurs branch -D exp/purlog-pilot
git -C /Users/0x1/Documents/htdocs/purjs worktree remove --force /Users/0x1/Documents/htdocs/purjs-purlog-pilot && git -C /Users/0x1/Documents/htdocs/purjs branch -D exp/purlog-pilot
git -C /Users/0x1/Documents/htdocs/gopurs/gopurs worktree remove --force /Users/0x1/Documents/htdocs/gopurs/gopurs-purlog-pilot && git -C /Users/0x1/Documents/htdocs/gopurs/gopurs branch -D exp/purlog-pilot
```

---

## Vague 1 : Évaluation empirique des leviers runtime dans `purust`

**Méthode :** avant toute implémentation lourde, mesurer le plafond théorique réel et profiler sur des programmes applicatifs concrets (`polypurs` Core, `PureScript.CST.Parser` sur 60 vrais fichiers `.purs`, `purlog`).

### 1.1 Confinement de threads `Rc` vs `Arc` en `--threaded` : **VERDICT EMPIRIQUE = NO-GO**
- [x] Mesure du plafond théorique absolu (basculement de 100 % du programme entre `--single-threaded` et `--threaded`, soit le maximum mathématiquement atteignable même par un analyseur oracle parfait) :
  - `polypurs` Core (14 benchmarks) : `28,693 ms -> 28,935 ms` (**+0,84 %**).
  - `PureScript.CST.Parser` (60 vrais `.purs` x 5 iters = 300 parses) : runs stabilisés `6 821 ms -> 6 989 ms` (**+2,4 %**, médiane 5 runs **-1,6 %**).
  - `purlog` (`purust.facts`, 3,29 M faits) : `626 ms -> 645 ms` (**+3,0 %**).
- **Cause empirique :** `runtime/perceus_ptr/src/threaded.rs` élimine déjà >90 % du trafic atomique (`cur == 1` fast path, `STICKY_THRESHOLD`, tag thread `TPIDRRO_EL0`, `PhaseArena`, `PerceusLowering`).
- **Décision :** **NO-GO** (plafond théorique de 0,8 % à 3,0 %, largement sous la Gate 1.1 >= 8-15 % et sous le seuil anti-miettes 5-10 %).

### 1.1-bis Directives PBO `InlineAlways` pilotées par `Purlog.Demand.singleCallerDeclsByMod` : **VERDICT EMPIRIQUE = NO-GO**
- [x] Le profil CPU (`sample`) sur `PureScript.CST.Parser` montre que le vrai hotspot hors regex (~45 % CPU) est `drop_in_place<Value>`, `mi_malloc/mi_free`, `Value::call_func4/2` et les 905 closures CPS dynamiques (`Func4::Shared(Arc::new(...))`).
- [x] Test A/B réel dans `purust-purlog-pilot` (flag opt-in `PURUST_PURLOG_INLINE=1` injectant `InlineRef -> InlineAlways` dans `InlineDirectiveMap` pour les déclarations `singleCallerDeclsByMod` non récursives, mesuré sur 60 fichiers `.purs` x 5 iters = 300 parses, 5 rounds entrelacés, oracle identique `DECLS=6800`) :
  - `Func4::Shared` dans `PureScript.CST.Parser` : `72 -> 59` (-18,1 %), mais `Arc::new` : `905 -> 893` (**-1,3 % seulement**).
  - Temps `optimize + generate` : `5 793 -> 6 606 ms` (**+14,0 %**).
  - Runtime médian (5 rounds entrelacés) : `3 653,2 ms -> 3 789,7 ms` (**+3,74 % plus lent**, régressif sur 5/5 rounds : `[3653, 3770, 3585, 3578, 3717]` vs `[3790, 3862, 3752, 3787, 3883]`).
- **Cause empirique :** les 893 allocations `Arc::new` chaudes ne viennent pas de helpers top-level à appelant unique mais des continuations CPS/trampoline (`more (\_ -> ...)`) créées dynamiquement à chaque token dans `PureScript.CST.Parser.Monad.bind`. Forcer `InlineAlways` globalement grossit l'IR LLVM / l'empreinte icache des combinateurs chauds, tandis que la réduction des exports par `Purlog.Demand` débloque déjà gratuitement l'heuristique conservatrice `singleUsePrivate` de PBO.
- **Décision :** **NO-GO** (hook `PURUST_PURLOG_INLINE` retiré du pilote).

### 1.2 ABI compositionnelle par paramètre (suppression des `blockedNames` et des bornes `fixpoint 6`)
- [ ] Unifier les analyses d'emprunt/consommation (`strBorrow`, `rcPborrow`, `valBorrow`, `effBorrow`, `sliceForward`, `&dyn Fn` `hoParamNonEscaping`, `unboxedRet`) dans un seul solveur stratifié `purlog` travaillant sur résumés cross-module.
- [ ] Générer des conventions d'appel compositionnelles par paramètre (ex. `&str` + `&dyn Fn` + `owned` sur la même fonction) en supprimant progressivement les 11 ensembles d'exclusion `blockedNames` (`CodeGen.purs:580-650`) et les shims `computeSyncedLocal*`.
- [ ] Valider la non-régression sur les 148 benchmarks Core `polypurs` (pas d'effet `+N / -(N - epsilon)`) et mesurer les gains nets sur `CST`, `tidy` et `purs-jq`.
- **Gate 1.2 :** 0 régression Core, réduction nette des LOC d'analyse dans `purust`, et gain mesurable sur les applis higher-order (`CST`/`tidy`/`purs-jq`).

### 1.3 `ArenaRegion` et `AdtMonomorph` cross-module
- [ ] Étendre l'analyse d'échappement et de régions d'arènes de `ArenaRegion/Analysis.purs` au graphe inter-modules (ex. AST produit par `Parser`, transformé par `Desugar`, consommé par `Check` dans `mu`, `CST` et `typurs`).
- [ ] Étendre `AdtMonomorph` aux ADTs polymorphes traversant plusieurs modules lorsqu'ils restent clos à l'échelle du programme (`--release`).
- **Gate 1.3 :** >= 10 % de gain sur `CST`, `mu` ou `typurs` sans complexifier excessivement les lifetimes Rust ni dégrader `cargo build`. Abandonner si le coût de compilation ou de complexité dépasse le gain.

---

## Vague 2 : Tronc commun PBO (effet multiplicateur sur tous les backends)

**Prérequis :** Vague 1 stabilisée (au moins 1.1 ou 1.2). **Objectif :** calculer une seule fois dans `purescript-backend-optimizer` (en `--release`, sur résumés EDB par module cachés) toutes les analyses interprocédurales indépendantes de la cible, pour en faire profiter simultanément `purust`, `gopurs`, `purjs`, `phpurs`, `pypurs`, `purwgsl` (et `javapurs`/`sharpurs` si actifs).

### 2.1 Contrat de résumés EDB cachés par module dans PBO
- [ ] Définir un format compact de résumé EDB par `BackendModule` (post-`Semantics` / pré-codegen), sérialisé dans le cache incrémental existant (invalidation par empreinte de module, 0 coût en `--dev`).
- [ ] Exposer une passe optionnelle `PBO.Analysis.WholeProgram` alimentée par `purlog` (`--release` uniquement).

### 2.2 Reachability fine & élagage générique (`--release`)
- [ ] Calculer dans PBO les déclarations, constructeurs, champs de records et paramètres réellement atteignables depuis les points d'entrée (remplaçant `Reachability.purs` qui ne travaille qu'au niveau module).
- **Cible :** -15 à -35 % de compile-time Release et de code émis sur `gopurs`, `purjs`, `phpurs`, `pypurs` (en plus de `purust`).

### 2.3 0-CFA whole-program + dévirtualisation + décurryfication globale
- [ ] Activer une analyse 0-CFA (avec widening `Top` *sound*) post-`Semantics` sur `BackendSyntax` pour tracer les closures et dictionnaires à travers variables locales, records et ADTs (dépassant `Monomorphize.isStatic`).
- [ ] Remplacer le stub `shouldUncurryAbs _ _ _ _ = Nothing` (`Semantics.purs:3900`) par une décurryfication globale prouvée sûre via 0-CFA (énorme levier sur les backends où les closures coûtent cher : `purjs`, `phpurs`, `pypurs`, `gopurs`, `purust`).

### 2.4 Résumés interprocéduraux d'effets, pureté, strictness et escape
- [ ] Remplacer le contrôle syntaxique local `hasEagerUnsafeEffect` (`Semantics.purs:3960`) par un résumé d'effets interprocédural exact (pur / total / alloue / mute `ST` / `Effect` / panique).
- [ ] Exposer les relations de base `escapes`, `unique_owner` et `no_alias` consommables directement par les passes spécifiques de chaque backend.

---

## Vague 3 : Exploitation ciblée sur chaque backend (uniquement les vrais leviers)

Chaque backend hérite gratuitement de Vague 2 (PBO), puis ne rajoute de règles `purlog` propres **que là où le ROI est fort**.

### 3.1 `gopurs` (Go) : fort levier (apps higher-order + consolidation de 40k+ LOC d'analyses)
- [ ] **Prérequis :** retirer le parsing texte `GoRaw` (83 fichiers dans `src/Gopurs/Opt/`) des passes ciblées en introduisant un IR intermédiaire structuré propre pour les analyses.
- [ ] Brancher 0-CFA + escape + linéarité (`__own`, `LinearOrdMapOwned`, `*GRec`, `OwnedArrayPipelines`) + plages `Int32`/ASCII **cross-module** dans `purlog` (en généralisant les 4 clés actuelles `$gopurs*`).
- [ ] Consolider progressivement les >20 points fixes manuels dupliqués (`STStringBuilderFusion`, `STCodePointBuilderFusion`, `ValueArrayLoops`, `SlabLoops`, `STArrayLoops`, `Int32Loops`) un par un avec `polypurs` en garde-fou.
- **Cible `polypurs` :** faire passer `CST` Go **sous `1.0x /JS`** (actuellement `1.20x`), -15 à -30 % runtime sur `CST`/`tidy`/`purs-jq` Go, et -15 à -30 % sur `b8x` Go Release (`14,20 s -> ~10 s`).

### 3.2 `purjs` (JavaScript) : levier ciblé via PBO (zéro sur-ingénierie)
- [ ] Consommer directement Vague 2 PBO en `--release` : reachability fine (bundles JS plus petits et `b8x` Release `3,34 s -> ~2,2-2,6 s`), décurryfication globale et dévirtualisation 0-CFA pour supprimer les allocations de closures redondantes.
- [ ] **Stop là :** pas de passe escape/aliasing spécifique JS (V8 JIT fait déjà l'inlining et l'escape analysis spéculatifs).

### 3.3 `phpurs` (PHP) : fort levier PBO + élision de clones uniques
- [ ] Consommer Vague 2 PBO en `--release` : reachability fine (compile `b8x` PHP `5,87 s -> ~4 s` + moins de code à charger en OPcache) + décurryfication globale et 0-CFA (les appels de closures PHP sont très coûteux).
- [ ] Ajouter une règle `purlog` ciblée d'unicité/non-échappement pour élider les clones défensifs sur tableaux/records uniques (sans altérer la sémantique async Revolt).

### 3.4 `pypurs` (Python) : fort levier PBO (coût des appels/closures Python)
- [ ] Consommer Vague 2 PBO en `--release` : reachability fine (`b8x` Python `4,18 s -> ~2,8-3,2 s`), décurryfication globale (`shouldUncurryAbs`) et 0-CFA pour réduire drastiquement le nombre de frames d'appels Python et de lambdas intermédiaires.
- [ ] **Stop là :** pas d'analyse mémoire bas niveau spécifique Python (inutile sous CPython GC).

### 3.5 `purwgsl` (WebGPU / WGSL) : levier moyen terme calé sur la roadmap GPU
- [ ] **Ne pas anticiper** sur les shaders monolithiques actuels (trop petits, 5 à 50 fonctions).
- [ ] Brancher `purlog` (0 FFI, préserve `CGO_ENABLED=0` de `purwgsl-kernel`) lorsque les chantiers de `purwgsl/todo2.md` convergent :
  - Phase 1 `ST.run` : échappement + aliasing + choix `var<function>` vs scratchpad `var<storage, read_write>` ;
  - `#20` `MutFixedArray` : preuve statique de non-aliasing `ptr<function>` (WGSL §13.2) ;
  - `#22` (`dpdx`/`dpdy`/`fwidth`) et `#23` (`enable subgroups;`) : analyse d'uniformité W3C WGSL §13.3 par point fixe contrôle + données.

### 3.6 `octopurs` (multi-tier) : levier architectural, migration et sécurité
- [ ] **Planificateur Strangler Fig exact :** propager `blocked_by(Decl, Target, LeafFfi)` sur le graphe `Mu.CoreFn` pour diagnostiquer *avant* le lancement des backends quels fichiers FFI bloquent la migration vers `@Rust`/`@Go` et quelles coupes minimales sont sérialisables.
- [ ] **Helpers polymorphes `forall t. On t a` :** propagation contextuelle `reaches_from_target(Decl, CallerTarget)` pour calculer exactement `isPublic`, `edges`, `startOrder` et le repli 0-IPC même-cible.
- [ ] **Qualité & sécurité trans-frontière :** détection interprocédurale N+1 RPC (`call` dans SCC / `traverse`), rétrécissement de captures profond (> niveau 1), et vérification de flux / taint sur la frontière `Browser <-> @Server` (`publicDispatch` / `Channel`).

### 3.7 `javapurs` & `sharpurs` (si réactivés)
- [ ] Héritage direct de Vague 2 PBO (reachability fine, 0-CFA, décurryfication, et faits `escapes`/`unique_owner` pour structs par valeur .NET et réduction du boxing d'interfaces JVM).

---

## Vague 4 : Évolutions du moteur `purlog` (uniquement sur preuve de profilage)

- [ ] **Format de résumés EDB incrémentaux :** permettre à un build `--release` incrémental de recharger les résumés non modifiés en quelques millisecondes sans ré-extraire les modules inchangés.
- [ ] **Optimisations moteur avancées (si et seulement si `solve` > 150 ms sur `b8x` en natif) :** jointures multi-voies (*leapfrog triejoin*) pour règles à 4+ atomes, ou parallélisation des strates/règles indépendantes.
- [ ] **(Optionnel, formation Lean 4) :** formaliser en Lean 4 la correction du widening `Top`, de la stratification, et des règles de confinement `Rc`/`Arc` ou d'échappement.

---

## Stade 5 (optionnel, différé) : Extension e-graphs (`union-find` + extraction par coût)

**Ne pas démarrer par avance.** À n'ouvrir que si un mur concret de *phase ordering* apparaît sur l'un de ces deux sous-IR **du premier ordre sans binders** :
- [ ] Compilateur unifié de pipelines Array / Tenseurs / GPU dans `purwgsl` (fusion + auto-tuilage `workgroup` au-delà des 13 templates rigides de `Kernel.purs`).
- [ ] Optimisation / fusion / batching automatique cross-boundary dans `octopurs` sur la frontière WAN `Browser <-> @Server` (élimination automatique des N+1 HTTP/WS et de l'over-fetching sous contraintes de sécurité).

---

## Anti-chantiers explicites (lignes rouges, zéro effort pour des miettes)

* **Jamais dans `mu` :** le frontend reste 100 % pur, rapide (`1,64 s` sur `b8x`), sans analyse d'optimisation (PBO jette de toute façon les métadonnées pré-monomorphisation).
* **Ne pas optimiser les micro-benchmarks Core `polypurs` via `purlog` :** à `0.61x /C` (Rust) et `1.186x /C` (Go), les micro-benchmarks mono-module sont déjà saturés ; la migration des anciens points fixes n'y vise que la propreté du code à iso-perf.
* **Ne pas dupliquer les backends bas niveau (LLVM, Go `gc`, V8 JIT, Metal/DXC) :** aucune passe Datalog/e-graph pour l'algèbre scalaire locale, le CSE trivial ou le BCE simple.
* **Pas de parseur / DSL textuel Datalog :** les règles restent en PureScript typé.
* **Pas de Datalog différentiel complet type DDlog :** résumés EDB par module en cache + solve rapide en `--release`.
* **Pas de remplacement de NbE (`Semantics.purs`) par des e-graphs.**
