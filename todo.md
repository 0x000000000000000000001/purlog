# Plan d'expérimentation & feuille de route complète `purlog`

Ce document définit une progression empirique, **100 % réversible** et orientée **fort ROI**, avec des portes **Go / No-Go** mesurées avant chaque déploiement sur les dépôts principaux (`purust`, `purescript-backend-optimizer`, `gopurs`, `purjs`, `phpurs`, `pypurs`, `purwgsl`, `octopurs`).

## Principes directeurs (anti-miettes)

1. **Additif d'abord, consolidation ensuite :** brancher en priorité les analyses que les compilateurs ne savent *pas* faire aujourd'hui (gains 100 % nets), puis seulement remplacer les anciens points fixes ad-hoc un par un avec `polypurs` en garde-fou (pour éviter le piège `+N / -M` et toute régression).
2. **Zéro régression `--dev` :** toute passe globale *whole-program* s'exécute uniquement en `--release` (sur résumés EDB par module mis en cache), jamais sur le chemin chaud `--dev`.
3. **Seuil anti-miettes :** ne lancer ou conserver un chantier que s'il vise un gain mesurable d'au moins **5 à 10 %** (compile-time, taille binaire ou runtime applicatif réel) ou une réduction nette de dette architecturale.
4. **Parité multi-hôtes stricte :** tout le noyau `Purlog.*` reste 100 % PureScript zéro-FFI (`check:identity` JS = Go = Rust et `CGO_ENABLED=0`).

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

## Étape B : Pilote isolé `purust` (`exp/purlog-pilot`, `--release` uniquement) (EN COURS)

**Objectif :** valider en conditions réelles le 1er levier 100 % additif (reachability fine + élagage *demand-driven* des déclarations et companions `pub` morts en `--release`) dans un worktree jetable de `purust` avant tout merge.

### Travaux
- [x] Créer un worktree isolé (`purust-purlog-pilot`) et brancher `Purust.Analysis.PurlogDemand` sur `purlog`.
- [x] Valider la compilation JS + binaire natif `purust-native` et les tests codegen de fumée (0 warning).
- [x] Mesurer la campagne A/B séquentielle sur `b8x` (1 247 modules) :
  - Rust généré : **-45,4 %** (`440 176 -> 240 163` LOC, `-5 968` fonctions, `-196` modules, `-372` companions `pub`).
  - `optimize + generate` : **-53 %** (`5,95 s -> 2,78 s`).
  - `cargo build --release` : **-31,0 %** (`97,62 s -> 67,31 s`).
  - Total Cold `--release` : **-29,1 %** (`115,46 s -> 81,81 s`).
  - Taille binaire Release : **-17 %** (`53 Mo -> 44 Mo`).
  - `--dev` Cold : **0 % de régression** (`27,22 s -> 25,71 s`, passe globale sautée en `--dev`).
- [ ] Vérifier `npm run check:identity` (parité octet-à-octet JS vs natif), la suite complète de tests `purust` et les oracles `polypurs` (Core + Apps : `CST`, `tidy`, `mu`, `purs-dhall`, `b8x`).
- [ ] Vérifier l'incrémental partagé (`Inc shared` `Util.Json.String`, baseline `45,96 s`) avec résumés EDB par module mis en cache.
- [ ] Valider **Gate B** (gain >= 20 % sur `b8x` Cold Release, 0 régression `--dev`/runtime/oracles) puis merger proprement dans `purust`.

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
