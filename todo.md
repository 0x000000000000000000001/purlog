# Plan d'expérimentation & feuille de route `purlog`

Ce document définit une progression stricte, empirique et **100 % réversible** avec des portes **Go / No-Go** mesurées avant tout engagement sur les dépôts principaux (`purust`, `gopurs`, `purescript-backend-optimizer`, `purwgsl`, `octopurs`).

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
Les 3 critères sont largement dépassés (`50 ms < 100 ms` sur `mu`, `626 ms < 1 500 ms` sur `purust`, 22/22 tests et parité bit-à-bit JS = Go = Rust).

---

## Étape B : Pilote réel isolé dans un worktree jetable de `purust` (`--release` uniquement)

**Prérequis :** Gate A validée (OK). Aucune modification sur `main`, PBO commun, `gopurs`, `purwgsl` ou `octopurs`.

### Travaux
- [ ] Créer une branche/worktree jetable dédiée (`exp/purlog-pilot`) dans `purust`.
- [ ] Brancher **un seul levier à fort ROI** en `--release` : génération *demand-driven* des companions `pub` à partir des résumés par module (sans régression en `--dev`, où la passe globale ne tourne pas).
- [ ] Si le 1er levier est vert, unifier un premier lot d'analyses d'emprunt (`strBorrow` / `rcPborrow` / `valBorrow` / `&dyn Fn`) en supprimant les `blockedNames` correspondants et les bornes `fixpoint 6`.
- [ ] Mesurer en séquentiel au calme contre les baselines officielles de `polypurs/README.md` :
  - `b8x` `purust` `--release` Cold (`109,17 s`, dont `95,79 s` `cargo`) et Inc shared (`45,96 s`) ;
  - `b8x` `purust` `--dev` (doit rester à **0 % de régression**) ;
  - taille binaire `__TEXT`, oracles (`polypurs`, `b8x`, `check:identity`) et temps runtime (`mu` `1,64 s`, `CST` `59,87 ms`, `purs-dhall` `4,19 ms`, `tidy`).

### Gate B (Go / Stop)
* **GO** si :
  1. Gain net et reproductible sur `cargo build --release` de `b8x` (cible **-20 % ou plus**) ou gain runtime clair sur `CST`/`mu`/`purs-dhall`,
  2. **0 régression** sur `--dev`, runtime Core et oracles,
  3. Simplification nette du code d'analyse.
* **NO-GO / STOP** sinon : suppression du worktree/branche jetable, retour instantané à l'état antérieur avec rapport chiffré documentant la raison du No-Go.

---

## Stade 2 (cible principale) : Tronc commun PBO + déploiement multi-backends

**Prérequis :** Gate B validée.

- [ ] Remonter dans **PBO** (en mode `--release` sur résumés EDB par module cachés) le tronc commun : 0-CFA, atteignabilité fine, escape, aliasing, pureté/effets, décurryfication globale (`shouldUncurryAbs`).
- [ ] `purust` : ABI compositionnelle complète, `ArenaRegion` et `AdtMonomorph` cross-module, confinement `Rc` vs `Arc` en `--threaded` (`typurs`, `mu`).
- [ ] `gopurs` : unifier les >20 points fixes d'analyse au fil du retrait de `GoRaw` (0-CFA + escape + linéarité + `Int32` cross-module).
- [ ] `purwgsl` : analyses combinées pour Phase 1 `ST.run`, `#20` `MutFixedArray` et uniformité WGSL §13.3 (`#22` dérivées, `#23` subgroups).
- [ ] `octopurs` : planificateur Strangler Fig (compatibilité FFI exacte), helpers polymorphes `On t`, flux de sécurité `Browser <-> @Server`.
- [ ] (Optionnel, formation Lean 4) Formaliser en Lean 4 la correction du widening `Top`, de la stratification et des règles escape/ownership.

---

## Stade 3 (optionnel, différé) : Extension e-graphs (`union-find` + extraction par coût)

**Ne pas démarrer par avance.** À n'ouvrir que si un mur concret se présente sur l'un de ces deux axes :
- [ ] Fusion/tuilage général de pipelines Array/Tensor/GPU dans `purwgsl` (au-delà des templates fixes de `Kernel.purs`).
- [ ] Optimisation/batching automatique cross-boundary dans `octopurs` (frontière WAN `Browser <-> @Server`).

---

## Lignes rouges (hors périmètre explicite)
* Pas de parseur / DSL textuel Datalog (les règles restent en PureScript typé).
* Pas de Datalog différentiel complet type DDlog (résumés EDB cachés par module + résolution globale rapide en `--release`).
* Pas d'injection dans `mu` (le frontend reste pur, rapide et sans analyse d'optimisation).
* Pas de remplacement de NbE (`Semantics.purs`) par des e-graphs.
