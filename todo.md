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

## Vague 1 : Gros gains additifs runtime dans `purust` (cible : les 24 à 31 % CPU Alloc / RC / drop)

**Prérequis :** Gate B validée. **Objectif `polypurs` :** -15 à -35 % de runtime sur les grosses applications multi-modules et `--threaded` (`mu`, `CST`, `tidy`, `gopurs` 50 pkgs, `phpurs` 20 projs, `purs-jq`, `typurs`).

### 1.1 Confinement de threads `Rc` vs `Arc` en `--threaded` (priorité #1 runtime, 100 % additif)
- [ ] Extraire dans `purlog` les graphes de types (`adt_def`, `adt_contains_adt`, `closure_captures_adt`) et les frontières de threads (`Effect.AVar`, `Aff`/`Parallel`, FFI spawn/send).
- [ ] Dériver `safe_rc_in_threaded(adt)` par négation stratifiée (toute composante d'ADT prouvée strictement thread-local reste en `Rc` non-atomique au lieu du basculement global binaire en `Arc`).
- [ ] Valider par `npm run test:runtime`, `npm run test:miri` (zéro data race / UB), `check:identity` et benchs runtime sur `mu`, `typurs`, `gopurs` (50 pkgs) et `phpurs` (20 projs).
- **Gate 1.1 :** >= 8 à 15 % de gain runtime sur les binaires `--threaded` (ou réduction marquée des atomiques dans `samply`) + 100 % Miri vert.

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
