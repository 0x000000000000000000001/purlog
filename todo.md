# Plan d'expérimentation & feuille de route complète `purlog`

Ce document définit une progression empirique, **100 % réversible** et orientée **fort ROI**, avec des portes **Go / No-Go** mesurées avant chaque déploiement sur les dépôts principaux (`purust`, `purescript-backend-optimizer`, `gopurs`, `purjs`, `phpurs`, `pypurs`, `purwgsl`, `octopurs`).

## Principes directeurs (anti-miettes)

1. **Isolation stricte en worktrees pilotes avant intégration :** toute nouvelle vague expérimentale (Vagues 1, 2 et 3) est validée **en worktree jetable dédié** (`exp/purlog-pilot`) avec porte Go / No-Go empirique mesurée avant tout merge dans les dépôts principaux (`purust`, `purescript-backend-optimizer`, `gopurs`, `purjs`, `phpurs`, `pypurs`, `purwgsl`, `octopurs`).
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
- [x] Écrire la suite de tests déterministes `test/Test/Main.purs` (**26/26 assertions PASS** via `spago test`, 0 warning : toutes les branches de tri SoA, cycles, profondeur > 6, widening *sound*, relations vides, doublons, anti-jointures, scénario multi-modules, et `Purlog.Demand`).
- [x] Publier **`purlog v0.1.0`** sur GitHub (SHA immuable `ab8023cc7a832726b90942d65002c73085f0842d`).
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
- Rebasé sur `purust v1.5.0` (`806d8cb`) et **mergé en fast-forward sur `edge` (`804776b`)**.

---

## Étape B-bis : Déploiement unifié `Purlog.Demand` sur les 5 backends `Focus on b8x` (VALIDÉE & MERGÉE 5/5)

**Objectif :** factoriser le solveur dans un module unique cible-agnostique `Purlog.Demand` (`src/Purlog/Demand.purs`, 100 % PureScript zéro-FFI, zéro dépendance PBO, **26/26 tests PASS**, tagué et publié en **`v0.1.0`** au SHA immuable `ab8023cc7a832726b90942d65002c73085f0842d`) et le déployer sur **les 5 backends** (`purust`, `purjs`, `phpurs`, `pypurs`, `gopurs`), chacun validé en worktree pilote isolé puis **mergé en fast-forward sur `edge`** (les 5 worktrees jetables et branches `exp/purlog-pilot` ont été supprimés).

### Matrice empirique finale des 5 backends (mergés sur `edge`, runs séquentiels entrelacés au calme, médiane de 3 rounds)

| Backend (commit mergé sur `edge`) | Corpus `b8x` | Sortie générée (fichiers / LOC / taille) | Cold Release (OFF -> ON) | `opt + emit` Cold | Inc entrée lit. | Inc entrée struct. | Inc partagé `Util.Json.String` | Total 4 scénarios | `--dev` Cold | Parité `JS == natif` & tests | Statut |
| :--- | :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :--- | :---: |
| **`purust`** (`804776b`, sur `v1.5.0`) | 1 247 mods (`Test.Rust.Main`, `--threaded`) | 692 -> 496 mods (**-28,3 %**)<br>440k -> 240k LOC (**-45,4 %**)<br>43,1 -> 22,9 Mo (**-46,9 %**) | 134,24 -> **64,03 s** (**-52,3 %**)<br>`cargo`: 114,02 -> **50,05 s** (**-56,1 %**) | 7,71 -> **2,41 s**<br>(**-68,8 %**) | `cargo` 1,13 -> **0,97 s**<br>(**-14,5 %**) | n/a | 50,27 -> **25,81 s** (**-48,7 %**)<br>`cargo`: 35,19 -> **12,44 s** (**-64,7 %**) | **-51 %** *(3 scén.)* | 27,22 -> **25,71 s**<br>(0 % régr.) | 900/900 self-host, 361/361 codegen, 7/7 identity, Nix OK, `check` 100 % | **Mergé `edge`** |
| **`purjs`** (`d111f2a`, `StubCache v2` + prune stale) | 1 295 mods (`Test.Main`) | 1 405 -> 736 `.js` (**-47,6 %**)<br>185,5k -> 76,3k LOC (**-58,8 %**)<br>14,0 -> 6,4 Mo (**-54,3 %**) | 4,77 -> **3,57 s**<br>(**-25,2 %**) | 3,69 -> **2,34 s**<br>(**-36,4 %**) | 204,5 -> **213,7 ms**<br>(~0 ms) | 207,8 -> **203,4 ms**<br>(**-2,1 %**) | 4,05 -> **3,19 s**<br>(**-21,2 %**) | 9,23 -> **7,17 s**<br>(**-22,3 %**) | 535,8 -> **522,2 ms**<br>(0 % régr.) | 7/7 golden, 47/47 codegen, 2/2 daemon, 8/8 `JS == natif` | **Mergé `edge`** |
| **`phpurs`** (`7f117e5` + `f7ebc15`, `StubCache v2` + O(N) `ModuleScan`) | 1 295 mods (`Test.Main`) | 1 296 -> 648 `.php` (**-50,0 %**)<br>449,2k -> 186,8k LOC (**-58,4 %**)<br>39 -> 22 Mo (**-43,6 %**) | 4,38 -> **3,29 s** (**-24,9 %**)<br>*(vs HEAD `22,73 s` : **6,90x**)* | 2,85 -> **1,83 s**<br>(**-35,8 %**) | 452,2 -> **329,9 ms**<br>(**-27,0 %**) | 453,2 -> **325,0 ms**<br>(**-28,3 %**) | 3,72 -> **3,04 s**<br>(**-18,1 %**) | 9,01 -> **6,99 s**<br>(**-22,4 %** ; **11,7x** vs HEAD) | 3,10 -> **3,08 s**<br>(**4,83x** vs HEAD) | 12/12 golden, 368/368 codegen, 5/5 identity, 301/301 conventions | **Mergé `edge`** |
| **`pypurs`** (`5c44adb`, `StubCache v2`) | 1 295 mods (`Test.Main`) | 1 298 -> 636 `.py` (**-51,0 %**)<br>143,2k -> 56,7k LOC (**-60,4 %**)<br>13,0 -> 6,1 Mo (**-53,1 %**) | 3,72 -> **2,71 s**<br>(**-27,1 %**) | 2,70 -> **1,63 s**<br>(**-39,8 %**) | 145,8 -> **166,4 ms**<br>*(avant v2 : 1 525 ms)* | 145,4 -> **168,0 ms**<br>*(avant v2 : 1 480 ms)* | 3,34 -> **2,81 s**<br>(**-15,7 %**) | 7,35 -> **5,86 s**<br>(**-20,3 %**) | 2,24 -> **2,26 s**<br>(Purlog sauté) | 3/3 golden, 28/28 codegen, 130/130 conventions + source-map, identity, `task-list-api` | **Mergé `edge`** |
| **`gopurs`** (`7e9be0ad`, BFS retiré + post-mono `DemandCheck`) | 1 295 mods (`Test.Main`, `GO_PACKAGES=1` + `go build`) | `PKGS=1`: 474 -> 464 `.go`, `-466` LOC `TreeShake.purs`<br>`PKGS=0`: 572k -> 483k LOC (**-15,6 %**), `Call_` **-29,4 %** | 17,33 -> **15,69 s** (**-9,5 %**)<br>`PKGS=0`: 25,68 -> **22,49 s** (**-12,4 %**, `go build` **-17,1 %**) | 4,69 -> **3,95 s**<br>(**-15,8 %**) | 1,23 -> **1,16 s**<br>(**-5,5 %**) | 1,18 -> **1,08 s**<br>(**-8,4 %**, *avant fix : 9,18 s*) | 2,61 -> **2,32 s**<br>(**-11,1 %**) | **-9,4 %** *(sur tous les 4 scénarios)* | 6,20 -> **6,02 s**<br>(**-2,8 %**) | 33/33 `cli`, 39/39 `ffi`, 37/37 `persistent`, 12/12 `profiles`, 2/2 `daemon`, `JS == natif` | **Mergé `edge`** |

### Suivis immédiats (« fermer la boucle »)
- [x] **Corriger les bugs amont `purust`** repérés lors des builds natifs et des audits `CST`/`tidy` :
  - `0dca19e` : `E0382` sur `GetProp (GetCtorField (Tuple unboxé))` au `__vborrow` (`UnboxedVars.purs`, `ReuseContextOps.purs`, test `unboxed-tuple-prop-vborrow.mjs`) et off-by-one dans la scalarisation `__fl_bsi_` / `__fl_sm_` (`EmitFoldRecAcc.purs`, `EmitFoldRec.purs`, test `fold-rec-batch-set-insert-order.mjs`).
  - `6a1a066` : bug `UnboxedEitherTuple` / `UnboxedRightTupleUnpacked` révélé en compilant `PureScript.CST.parseModule` en Rust (`E0308`/`E0382`/`E0507`, corrigé sur 20 fichiers source + test multi-types Rc/`--threaded` `tests/codegen/unboxed-either-tuple-branch.mjs`, `367/367` codegen, `7/7` `check:identity`, `386` conventions).
  - `7804c5a` : treillis 3 états dans `Purust.CodeGen.Ir.Analysis.continuesLoop` (`0 = may return`, `1 = Fail`, `2 = continues loop`) corrigeant `E0282` sur tout `Branch` mêlant `continue;` TCO et `Fail _`, et reconstruction de `bin/purust.js` sur `edge-purust` `768aad6` (`367/367` codegen, `7/7` `check:identity`).
- [ ] **Rafraîchir `Focus on b8x` dans `polypurs`** maintenant que les 5 backends sont poussés sur `edge` (`purust` `66783f5`, `gopurs` `8e2b9844`, `phpurs` `fa4b89b`, `purjs` `d111f2a`, `pypurs` `5c44adb`), pour acter officiellement les nouveaux temps de compilation et les gains Vague 1.4 / 2.3 + élimination d'allocations `gopurs`.
- [x] **Passe post-PBO mutualisée dans `purescript-backend-optimizer` (`PureScript.Backend.Optimizer.PostPboDemand`) & déploiement sélectif sur les backends (VALIDÉ & POUSSÉ) :**
  - **Module partagé PBO (`10e665d` sur `main`/`edge-phpurs`, propagé sur `edge-purust` `a3f7f8c`, `edge-purjs`/`edge-gopurs` `3d87ede`, `edge-pypurs` `6ca0609`) :** `extractBackendDeclRefs` (couvrant `Var`, `CtorSaturated`, `GetCtorField` et `OpIsTag`), `pruneBackendModule` (élagage des bindings/imports morts post-PBO + promotion automatique des bindings privés exposés cross-module par l'inlining PBO), `cachedPostPboStateFor`, `isCachedPostPboSound` et `findWokenCachedModules`. Validé par **`56/56` `npm run test:all`** (dont `test/post-pbo-demand.mjs` + `rust:cargo-test`).
  - **Verdicts empiriques par backend sur `b8x` (runs séquentiels entrelacés au calme, `OFF` vs `ON` sur le même binaire natif) :**
    - **`purust` (`edge` `33e2596`, GO MASSIF) :** passe post-PBO + FFI précise (`canSplit == true` avec auto-appels `__ffi_self__`). Sur `b8x` (`Test.Rust.Main`, 1 257 mods, profil Cargo `lto=off`, `cgu=64`) : `live` `9 110 -> 3 737` (**-59,0 %**), Rust **`247 851 -> 202 334 LOC` (-18,4 %, -54,0 % cumulé)**, **`22,63 -> 18,67 Mo` (-17,5 %, -56,7 % cumulé)**, **`7 858 -> 5 603 fns` (-28,7 %)**, **`cargo build --release` cold : `50,77 -> 41,89 s` (-17,5 % mur, -13,0 % CPU, -63,3 % cumulé vs `114,02 s`)**. Sur `purlog Bench.Main` (169 mods) : **-11,4 % LOC**, **-18,5 % Mo**, **`cargo build` -10,4 % mur (-30,5 % CPU)**, parité ORACLE bit-exacte. Validation : **`893/893` point fixe self-host**, **`365/365` `test:codegen`**, **`7/7` `check:identity`**, `386` conventions.
    - **`gopurs` (`edge` `c713e8d`, GO) :** `live 3 666 / 9 129` (-59,8 %), solveur **`30 à 41 ms`**, cache `postpbo.json` + garde-fou `workerProof`. Sur `b8x` (`Test.Main`, 1 306 mods + `go build`) : en `GOPURS_GO_PACKAGES=0`, **`24,89 -> 20,46 s` (-17,8 % mur)**, **`go build` `17,37 -> 12,94 s` (-25,5 %)**, `generation` **-27,5 %**, `.go` **`584k -> 454k LOC` (-22,3 %)**, **`21 702 -> 14 186 fns` (-34,6 %)**, **`Call_` `3 453 -> 1 297` (-62,4 %)** ; en `GOPURS_GO_PACKAGES=1` (défaut, où le découpage multi-packages élague déjà les funcs mortes en aval), **`generation` CPU `10 190 -> 7 293 ms` (-28,4 %)**, `PBO producer` **-15,2 %**, Cold **`14,52 -> 14,34 s` (-1,2 %)**, incrémental warm **no-op `206 -> 176 ms` (-14,4 %)** et **edit structurel `502 -> 453 ms` (-9,8 %)**. Validation : `33/33` cli, `39/39` ffi, `37/37` persistent, `7/7` `post-pbo-demand`, `JS == natif` (`PKGS=0/1`), `go test -race`.
    - **`phpurs` (`edge` `fa4b89b`, GO) :** `live 3 864 / 5 552` (-30,4 %), cache natif `v5` (`meta-index-v5.bin` + fix `flushCacheIndex` sur overwrite de wake-up) et garde-fou CAF. Sur `b8x` (`Test.Main`, 1 298 mods) : PHP modulaire **`200 990 -> 162 559 LOC` (-19,1 %, `-38 431 LOC`)**, **`12,84 -> 10,70 Mo` (-16,7 %)**, `--bundle-only` **`171 220 -> 155 899 LOC` (-8,9 %, `11,09 -> 10,29 Mo`)**, **CPU worker -25,0 %** (`translate` **`5 833 -> 4 114 ms`**, **-29,5 %** ; `print` **-18,8 %** ; `finalize` **-16,1 %**), mur Cold quasi-neutre (`3,115 -> 3,160 s`, +1,5 %) et incrémental rigoureusement neutre (`344 -> 346 ms` no-op, `390 -> 391 ms` edit 1 fichier), `--dev` sans régression. Validation : `306` conventions (0 dette), `13/13` golden, **`371/371` `test:codegen`**, `5/5` `check-output-identity`.
    - **`purjs` (NO-GO empirique, pilote `exp/post-pbo-demand` abandonné et supprimé proprement) :** bien que le solveur ne coûte que `13 ms` et réduise les LOC modulaires de `-20,4 %` et le CPU worker de `-19,4 %`, la barrière Stage 1 -> Stage 3 sérialise deux chemins critiques DAG (`PBO` puis `TastPass`/`codegen` sur `OwnerExports`), dégradant le temps mur Cold de **`+12,2 %` (`3,487 -> 3,912 s`)**, `--bundle-only` de **`+7,6 %`** (pour seulement `-0,3 %` de taille bundle `3,58 -> 3,57 Mo`, le bundler tree-shakant déjà le JS), et l'incrémental warm de `+10 %`. Décision : non mergé (zéro pollution sur `purjs/edge`).
    - **`pypurs` (NO-GO / différé) :** `translate` ne représente que `6,5 %` du CPU backend (`669 ms` vs `7 070 ms` PBO `optimize` + `2 572 ms` `tast`), trop faible pour amortir une barrière Stage 1 -> Stage 3.

### Enseignements architecturaux validés et intégrés

1. **`StubCache v2` (`purjs`, `pypurs`, `phpurs`) :** persister `ModuleFacts` (`exports`, `foreignNames`, `declRefs`) dans `*-stubs-v2.bin` garde `lazyEligible = true` en Release avec 0 matérialisation `mu` des modules inchangés : sur `pypurs`, l'edit 1 fichier est retombé de **`1 525 ms -> 166 ms`** (total 4 scénarios **-20,3 %**), sur `phpurs` **`-27,0 % / -28,3 %`** sur les edits 1 fichier (total **-22,4 %**), et sur `purjs` **`-22,3 %`** total.
2. **Passe post-monomorphisation + preuve de préservation incrémentale (`gopurs`) :** `PBOMono.monomorphize` (`Monomorphize.purs:1548`) ré-exporte 100 % des bindings. Une 2e passe `Purlog.Demand` (41 ms) élague **735 déclarations polymorphes mortes** et **-54,2 % d'exports**, l'ancien BFS manuel (495 LOC) a été retiré (`TreeShake.purs` `569 -> 103 LOC`), et `DemandCheck.checkPostMonoPreservation` (`proofSchema = 9`) + `exportedGlobalTypes` sur modules élagués ramènent `inc_entry_structural` de **`9 180 ms -> 1 082 ms`** (**-8,4 %** vs baseline).
3. **Correction O(N²) -> O(N) de `computeRuntimeReachable` (`phpurs`, commit `f7ebc15`) :** scanner d'octets O(N) (`Phpurs.Printer.ModuleScan`) accélérant `finalize` de **32x à 85x** (`22,9 s -> 256 ms` OFF, `4,8 s -> 121 ms` ON, `14,5 s -> 235 ms` `--dev`, sortie PHP 100 % identique octet pour octet).
4. **Garde-fou `purust` LTO (`activeCodeSize <= 12 Mo`) + compatibilité Nix :** `Purust.Workspace` évite le basculement involontaire en `lto = "thin"` sur `b8x` (496 modules / 22,9 Mo) ; `spago.lock` avec `purlog` épinglé en `git` + SHA fonctionne nativement avec `nix flake show --all-systems`.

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

### 1.2 ABI compositionnelle par paramètre (suppression des `blockedNames` et des bornes `fixpoint 6`) : **VERDICT EMPIRIQUE = NO-GO (plafond 1 à 3 %)**
- [x] Audit empirique en lecture seule sur les 6 applis `polypurs` (`CST`, `tidy`, `purs-jq`, `hadolint`, `mu`, `typurs`) et le codegen `purust` (19k LOC d'analyses d'emprunt) : les passes existantes (`strBorrow`, `rcPborrow`, `valBorrow`, `effBorrow`, `sliceForward`, `&dyn Fn`, `unboxedRet`) couvrent déjà la quasi-totalité des appels chauds. Le plafond runtime résiduel des exclusions `blockedNames` et de la borne `fixpoint 6` est estimé à **1 à 3 %** seulement, loin sous la Gate 5 à 10 % face au risque sur `CachedMeta` / `--lib` / réutilisation Perceus.
- **Décision :** **NO-GO** (ne pas réécrire 19k LOC pour 1 à 3 %).

### 1.3 `ArenaRegion` et `AdtMonomorph` cross-module : **VERDICT EMPIRIQUE = NO-GO / DIFFÉRÉ (plafond 1 à 3 %)**
- [x] Audit empirique en lecture seule sur `mu`, `typurs` et `purust` self-host : les applis `--threaded` allouent déjà les AST inter-modules en bump-allocator via `PhaseArena::enter_process()` (ex. `52/148` ADTs et `651` records dans `typurs`), et `AdtMonomorph` conserve une allocation tas `PerceusPtr<Mono_*>` (plafond < 1 à 3 %, largement sous la Gate 1.3 >= 10 %).

### 1.4 Représentation mémoire `purust` (`Option<T>` / niche pointeur nul, `Record_*` & tableaux dans `pub enum`, niche `PursString`) : **LIVRÉ & MERGÉ (`purust/edge` `66783f5`)**
- [x] **Nouvelle passe générale `Purust.CodeGen.EnumFields` (100 % PureScript zéro FFI) :** unboxe en `--release` dans les `pub enum` éligibles :
  - `Maybe T` vers `Option<T>` : niche pointeur nul (`8 B`) pour ADTs (`Rc`/`PerceusPtr`) et `Record_*` boxés, scalaires/ValueEnum (`1 B` à `8 B`), et budget de **monotonie de taille** (`wideMaybeFields` dans `RecordLayouts.purs`) n'autorisant `Option<PursString>` (`16 B`), `Option<i64/f64>` (`16 B`), `Option<InlineRecord>` et `Option<Value>` que lorsque le payload ne dépasse jamais la variante max baseline (zéro régression de `size_of` sur aucun `pub enum`) ;
  - champs `Record` fermés directs (`Record_*` inline `Copy <= 16 B` ou `PerceusPtr<Record_*>` `8 B` au lieu de `Value` `24 B`, avec repli `into_perceus_from_value` / `__purust_materialize_*` pour `DynamicRecord`) ;
  - champs `Array` boxés directs (`Option<PerceusPtr<Vec<Value>>>` `8 B`, `None` pour `[]`, tout en préservant les tableaux primitifs `Array Int`/`Array Number`) ;
  - exclusion FFI complète (propre module, qualifiée `Purs_Mod::Enum`, chemins `Enum::Ctor` et modules importateurs avec FFI).
- [x] **Niche `NonZeroU8` sur `PursString` (`PursString.purs` / `PursStringTraits.purs`) :** layout `PursStringHead` (`8 B`, provenance pointeur préservée, `const fn`) + `tail: [u8; 7]` + `tag: NonZeroU8` (`size_of::<PursString>() == 16`, `align == 8`, **`size_of::<Option<PursString>>() == 16`** au lieu de `24 B`, `-33 %`).
- [x] **Conteneurs stdlib polymorphes transparents dans `RecordLayouts.purs` :** `Fn0..10`, `EffectFn1..10`, `STFn1..10`, `NonEmptyArray`, `Lazy`, `Ref`, `Nullable`, `Aff`, `ParAff`, `AVar`, `Exists`, `Void`, `NaturalTransformation` ne bloquent plus faussement les records fermés comme étrangers (débloque notamment `SourcePos` `8 B` et `SourceRange` `16 B` en `InlineRec` zéro-allocation et `SourceToken` en `PerceusPtr<Record_*>` dans CST).
- [x] **Validation complète :** `npm run build` (0 warning), `npm run check` (387 modules, 46 docs, 7 charts), `npm run test:runtime` (29/29 Rc + 29/29 threaded), **`368/368` `tests/codegen/*.mjs`** (dont la nouvelle suite multi-types `tests/codegen/enum-unboxed-fields.mjs` : `Int`, IEEE-754 `Number` `-0.0`/`NaN`/`±Inf`, `Boolean`, `Char`, `Unit`, `String`, `ValueEnum`, `ADT`, `newtype`, `Maybe (Maybe Int)`, `PolyBox`, `InlineRecord`, `BoxedRecord` + `DynamicRecord`, `Array` boxé/primitif, cross-module, CtorDef, Perceus reuse, CAF `PurustFreeze`, garde de monotonie de taille et exclusions FFI qualifiée/non qualifiée en Release Rc, `--dev` et `--threaded`), `6/6` `test:cli`, `1/1` `test:embed`, parité `Threading.js`/`Threading.rs`.
- [x] **Mesures empiriques A/B séquentielles entrelacées (`ABBA`, 100 % propres, même compilateur/profil) :**
  - **`PureScript.CST` + `Tidy` + `Dodo` (138 crates, 9 fichiers `.purs` 103 Ko, oracle exact `acc=48077`) :**
    - `size_of` des enums AST : `Token 40 -> 40 B` (0 % régression), **`Type 80 -> 40 B` (-50 %)**, **`Expr 48 -> 32 B` (-33 %)**, **`Binder 56 -> 32 B` (-43 %)**, **`Declaration 96 -> 40 B` (-58 %)**, **`Export 56 -> 24 B` (-57 %)**, **`Import 56 -> 24 B` (-57 %)**, `Comment 32 -> 32 B`.
    - **Mémoire tas (`CST 1x`) :** `Rc` `135,85 -> 125,98 Mo` (**-7,3 %**, `-9,87 Mo`, `-48 731` allocs) ; `--threaded` `134,37 -> 123,03 Mo` (**-8,4 %**, `-11,34 Mo`, `-48 731` allocs).
    - **Temps mur `ABBA` (8 x 15 = 120 runs/binaire) :** `Rc` `72,06 -> 70,81 ms` (**-1,73 %** médiane, min `68,40 -> 67,45 ms` `-1,39 %`) ; `--threaded` `71,02 -> 69,60 ms` (**-1,99 %** médiane, min `66,77 -> 64,94 ms` **`-2,74 %`**).
  - **`Test.JsonTypedAst` (`polypurs`, 12 modules CoreFn avec FFI PBO `CoreFn.Usage.rs` / `Json.Text.rs`, 12/12 SHA-256 vérifiés, 12 runs `ABBA`) :** exclusions FFI non qualifiées validées, `0 %` régression (`combined` `12 312,6 -> 12 297,8 us`, `-0,12 %`, `455 395` allocs identiques).

---

## Vague 2 : Tronc commun PBO (effet multiplicateur sur tous les backends)

**Objectif :** calculer une seule fois dans `purescript-backend-optimizer` (en `--release`, sur résumés EDB par module cachés) les analyses interprocédurales indépendantes de la cible, pour en faire profiter simultanément `purust`, `gopurs`, `purjs`, `phpurs`, `pypurs`, `purwgsl` (et `javapurs`/`sharpurs` si actifs). Toujours valider par mesure de plafond empirique avant implémentation lourde.

### 2.1 Contrat de résumés EDB cachés par module dans PBO
- [ ] Définir un format compact de résumé EDB par `BackendModule` (post-`Semantics` / pré-codegen), sérialisé dans le cache incrémental existant (invalidation par empreinte de module, 0 coût en `--dev`).
- [ ] Exposer une passe optionnelle `PBO.Analysis.WholeProgram` alimentée par `purlog` (`--release` uniquement).

### 2.2 Reachability fine & élagage générique (`--release`)
- [x] Élagage *demand-driven* des **déclarations et exports** livré sur les 5 backends via `Purlog.Demand` (`purust`, `purjs`, `phpurs`, `pypurs`, `gopurs`).
- [x] **Passe post-PBO `Purlog.Demand` remontée dans le tronc commun PBO (`PureScript.Backend.Optimizer.PostPboDemand`, commit `10e665d`, propagé sur les 6 branches `edge-*`)** et branchée sélectivement selon la porte empirique anti-miettes : mergée et poussée sur **`purust`** (`33e2596` : -18,4 % LOC, -17,5 % `cargo build`), **`gopurs`** (`c713e8d` : -17,8 % total / -25,5 % `go build` en `PKGS=0`, -28,4 % CPU génération et incrémental plus rapide en `PKGS=1`) et **`phpurs`** (`fa4b89b` : -19,1 % LOC modulaire, -16,7 % Mo, -25,0 % CPU worker, 0 % pénalité incrémentale) ; écartée proprement (NO-GO mesuré) sur **`purjs`** (+12,2 % mur à cause de la double barrière DAG et bundler déjà tree-shaké) et **`pypurs`** (`translate` = 6,5 % CPU seulement).
- [x] **Audit empirique fin de Vague 2.2 (champs `Record` morts, constructeurs ADT morts, tags entiers `Variant`, paramètres inutilisés) : VERDICT = NO-GO / DIFFÉRÉ (plafond < 1 à 2 %).** `purust` et `gopurs` émettent déjà des structs fermées (`Record_<fields>` / `GRec_*`) ; 0 % de constructeurs morts et 0 `Variant`/`Run` sur les applis `polypurs` ; sur `b8x`, les 2,4 % de champs non lus viennent de DTO `Yoga.JSON`/`RowToList`/FFI et `Run` est dominé par `Free`/`CatList` (< 1 à 2 % CPU, ~0 % temps mur).

### 2.3 Passes runtime PBO générales + 0-CFA whole-program (`Purlog.Iteration`) (AUDITÉE, PARTIELLEMENT LIVRÉE & POUSSÉE)
- [x] **Audit empirique du plafond réel sur `tidy-bench` (`PureScript.CST.Lexer` + `PureScript.CST.Parser` + `Tidy` + `Dodo.print`, oracle `32412660080.0`) :**
  - **Décurryfication globale (`shouldUncurryAbs`) : VERDICT = NO-GO.** Sur `tidy-bench`, les appels curried chauds sont déjà décurryfiés en amont par PBO (`UncurriedApp`) ou par l'arité directe des backends natifs ; le résidu est négligeable.
  - **Défonctionnalisation des thunks CPS `more (\_ -> ...)` dans `CST.Parser` : VERDICT = NO-GO.** Les continuations capturent un état parser hétérogène dynamique ; le gain sur `tidy-bench` serait largement sous le seuil face à la complexité d'un passage CPS->état générique.
  - **Vrais hotspots mesurés (`pprof` Go + `sample` Rust + inspection ES) :** (1) allocations intermédiaires `LexFail`/`LexSucc` et tests redondants (`length str == length str`) dans `PureScript.CST.Lexer` (`comment`, `lineComment`, `token`), et (2) dictionnaire/record constant `Tidy.Printer.plainText` passé à `Dodo.print` (appels indirects `apply2Slow` / `Value::call_func`).
- [x] **Chantier 1 (GO MASSIF, mergé et poussé sur les 6 branches PBO : `main`/`edge-pypurs`/`edge-phpurs` `1f36243`..`748413e`, `edge-gopurs`/`edge-purjs` `d53eee0`..`33a0496`, `edge-purust` `768aad6`, `gopurs/edge` `3dba60fd`, `purust/edge` `7804c5a`) :**
  - Passes générales dans `Semantics.purs`, `Convert.purs` et `backend-es/.../Syntax.purs` (validées par `58/58` `test:all`, dont `test/algebraic-and-branch-fusion.mjs` multi-types + IEEE-754 `NaN`/`-0.0`/`±Inf` + effets, `test/branch-dist-duplication-guard.mjs`, et `check:confluence` : 0 bug sémantique / 0 souci de convergence sur 175 modules) :
    - Pliage réflexif pur (`simplifyReflexiveOp2` sur `Int`, `String`, `Char`, `Boolean`, en excluant explicitement `Number` pour IEEE-754 et tout appel impur/inconnu) + pliage des conditions `LitBoolean` constantes + garde short-circuit `&&`/`||`.
    - Projection triviale de champs locaux (`projectTrivialLocalField` dans `evalAccessor`), `simplifyCondLiftAnd` alpha-équivalent, budget `withinBranchDistBudget` raffiné (1-à-1 disjoint jusqu'à `2000` + repli wildcard `k == 2` alpha-équivalent à 1 niveau, préservant la linéarité anti-explosion `b93747b`).
    - Élimination type-safe des reconstructeurs identité (`elimIdentityCtorsNeutral`) appliquée **post-inlining** sur les bindings `Release` finaux dans `Convert.purs` (sans jamais altérer `ExternImpl`, afin de préserver la fusion des branches chez les appelants d'`alt`), et repli `EsRuntime EsFail` sans IIFE dans `EsTernary`.
  - **Résultats empiriques A/B séquentiels au calme (21 rounds entrelacés natif, 9x20 warm ES, oracle `32412660080.0`, zéro code spécifique backend) :**
    - **ES / V8 :** pipeline complet `222,75 -> 209,97 ms` (**-5,73 %**), `CST.Lexer` `94,8 -> 77,4 Ko` (**-18,3 %**), `LexSucc 32 -> 13`, `LexFail 59 -> 38`, `IIFE 81 -> 57`.
    - **Go (`gopurs`, vs `3d87ede`) :** **`160,01 -> 150,83 ms` (-5,74 %, IQR 3,1 ms)**, **`-415 018` mallocs (-7,85 %)**, **`-10,48 Mo` alloc_space (-3,12 %)**, **`Lexer_comments` -50,46 % d'objets** (`comment` -59,95 %, `lineComment` -66,99 %), **`RegexMatchWhole 17 -> 19` (+2 natifs)**, **`-2 224` LOC Go (-3,44 %)**, **`-73,5 Ko` binaire**.
    - **Rust (`purust`, vs `a3f7f8c`) :** **`147,04 -> 143,40 ms` (-2,47 %, min `137,67 ms`)**, **`CST_Lexer` `-828` LOC (-24,9 %)** et **`-206` `.clone()` (-32,1 %)**, **`match_first_str_purs 9 -> 12` (+3)**, **`-142 Ko` binaire** (tout en récupérant sur `edge-purust` l'intégralité des 11 correctifs IEEE-754/Int32 et `b93747b` sans aucune régression).
- [x] **Chantier 2 : module partagé `PureScript.Backend.Optimizer.WholeProgramCfa` propulsé par `Purlog.Iteration` (LIVRÉ en bibliothèque PBO `748413e` / `33a0496` / `768aad6`, activation par défaut dans les backends DIFFÉRÉE sous la Gate 5 %) :**
  - Solveur 0-CFA whole-program 100 % PureScript zéro-FFI avec widening `Top` (`advance2Widened 1`), spécialisation Tier 1 *in-place* (sans changer les ABI ni créer de cycles ; exclut `LitNumber` pour IEEE-754) et clonage Tier 2 mono-module appelant avec promotion sûre d'exports privés (`Main.print$cfa`, `Main.formatModule$cfa`, `PureScript.CST.runParser$cfa`). Validé par `test/whole-program-cfa.mjs` (`58/58` `test:all`, `~97 ms` sur 137 modules).
  - **Mesures A/B incrémentales (pilotes isolés supprimés après verdict, oracle `32412660080.0`) :**
    - **Rust (`purust`) :** `143,40 -> 138,51 ms` (**-3,41 % incrémental**, **-5,80 % cumulé vs `a3f7f8c`**, min `135,12 ms`, IQR `3,30 ms`), binaire **`-131 Ko` incrémental (-273 Ko / -2,57 % cumulé)**.
    - **Go (`gopurs`) :** `150,83 -> 148,93 ms` (**-1,26 % incrémental**, **-6,93 % cumulé vs `3d87ede`**, IQR `1,67 ms`), `-16,5k` mallocs supplémentaires (`-8,16 %` cumulé), `-3,91 Mo` alloc_space supplémentaires, `-1 024` LOC Go (`-5,03 %` cumulé), `-71,5 Ko` binaire (`-145 Ko` cumulé), `apply2Slow` `-21,58 %` cumulé.
    - **ES / V8 :** `+2,2 %` (le JIT V8 dévirtualise déjà les appels monomorphes).
  - **Verdict anti-miettes :** module `WholeProgramCfa` conservé et testé dans PBO comme brique réutilisable zéro-coût lorsqu'inactif ; câblage par défaut dans `purust`/`gopurs`/`purjs` différé tant que le gain incrémental reste sous la Gate `>= 5 %` (à réévaluer en priorité sur `purust` pour des workloads fortement higher-order / callbacks cross-module).

### 2.4 Résumés interprocéduraux d'effets, pureté, strictness, escape et routage `AutoPar`/`AutoGpu` : **VERDICT EMPIRIQUE = NO-GO (déjà couverts ou plafond < 1 à 3 %)**
- [x] **Audit empirique en lecture seule :**
  - `hasEagerUnsafeEffect` (`Semantics.purs`) effectue déjà un BFS cross-module à 64 pas et reste optimiste sur les appelés absents (plafond résiduel ~0 %).
  - Le routage `AutoPar` / `AutoGpu` cross-module est **déjà implémenté et mis en cache** dans `purust` (`RoutingWire`, `AutoGpuClosure`) ainsi que `AutoPar` dans `gopurs` (`workers-v5`).
  - Sur `phpurs`, les `clone` ne représentent que `3,38 %` des allocations d'objets explicites (plafond < 1 à 3 % temps mur, sous le seuil anti-miettes).
- **Décision :** **NO-GO** (ne pas ajouter de couche interprocédurale redondante dans PBO).

---

## Vague 3 : Exploitation ciblée sur chaque backend (uniquement les vrais leviers)

Chaque backend hérite gratuitement de Vague 2 (PBO), puis ne rajoute de règles `purlog` propres **que là où le ROI est fort**.

### 3.1 `gopurs` (Go) : audit `purlog` NO-GO -> **vague générale d'élimination d'allocations LIVRÉE & MERGÉE (`gopurs/edge` `8e2b9844`)**
- [x] **Audit empirique du solveur `purlog` cross-module Go (`escape`/`__own`/`Int32`/points fixes) : VERDICT = NO-GO / DIFFÉRÉ (plafond < 3 à 5 %).** `82/156` fichiers de `src/Gopurs/Opt/` opèrent sur `GoAst`/`GoRaw`, tandis que le profil `pprof` CPU/heap sur `CST` Go (`76,56 ms`, `1.20x /JS`) a révélé que >80 % du temps venait du GC/scheduler sur `2,67 M` allocations tas par parse causées par 5 pertes générales en codegen/opt.
- [x] **Vague générale d'élimination d'allocations & codegen (5 passes générales, mergée sur `gopurs/edge` `8e2b9844`, zéro overfitting benchmark) :**
  1. `BoxedHelpers.isBoxedValueComposite` + `TypedExprs` : propagation de `Just TypeValue` dans les `Branch`/`Update`/`Let` composites passés vers des slots `TypeValue` (suppression de `173k` allers-retours `UnboxRec -> BoxRec`, `-15,45 Mo`).
  2. `BoxedHelpers.hasDirectCall` + `emitBoxedOnly` : émission d'une unique closure boxée `gopurs_runtime.Func*` pour les lambdas locales non récursives sans appel direct saturé (supprime la double allocation `Call_local_*` + wrapper).
  3. `Gopurs.Opt.Calls.ClosedCallHoist` : hissage des appels purs clos constructeurs de closures (arité restante prouvée `>= 1` par point fixe sur `Func1..Func11` `GoRef`/`GoFuncBlock`/`GoFuncLit`, déduplication structurelle fail-closed sans collision, jamais sur thunks `Effect`/`ST` ni ADTs mutables) vers des CAFs paresseux `sync.Once` (`460` CAFs hissés dans `PureScript_CST_Parser`, `Call_..._expect` `190k -> 208` allocs, `-99,89 %`).
  4. `Gopurs.Intrinsics.RegexMatchProjection` : projection de `Regex.match` à travers un `Let` ou `EffectBind` entourant le branchement `Just`/`Nothing` lorsque la continuation ne lit pas le tableau brut (couverture `RegexMatchWhole` `19 -> 23`, 100 % sur `CST_Lexer`, `-150k` mallocs).
  5. `Gopurs.Opt.Calls.DominatedBranchCse` : CSE dominé des arguments `Branch`/`Update` purs, totaux et petits (`<= 24` nœuds, hors `div`/`mod`/index/flottants/appels/effets) dupliqués dans les arguments suivants d'un même appel, avec garde de shadowing et préservation de `Typed` (`RecordUpdate1` `68k -> 49k`).
  - *Note ABI vérifiée empiriquement :* le passage de `TypeArray` en slice sans header (`-62k` mallocs / `-1,5 Mo`) a été volontairement écarté car le FFI Go externe de `purescript-backend-optimizer` (`CoreFn/Json.go`, `Json/Text.go`, `Usage.go`) attend le contrat `*[]Value` (`IntVal == 0`, vérifié par `TestFlatTypeArrayConstructorsAndAccess`). Un futur passage de ce FFI sur `ValueSlice(v)` le débloquerait proprement si souhaité.
- [x] **Mesures A/B séquentielles strictement entrelacées (`ABBA`, 11 rounds x 11 iters au calme, corpus officiel 9 fichiers `CST`/`Tidy` 103 Ko, oracles exacts `parseSum=48077`, `fmtLenSum=105116`, validées par tests multi-types `alloc-elim-and-array-repr.test.mjs`, `runtime-contracts` `-race`, `test:profiles`, `test:ffi`, `test:cache`, `test:identity`, `check:conventions` 0 erreur ajoutée) :**
  - **`GO_PACKAGES=1` (défaut) `CST` :** **`83,20 -> 67,94 ms` (-18,34 % médiane, -18,99 % apparié, -19,47 % min `78,46 -> 63,18 ms`)**, mallocs **`2,67M -> 2,03M` (-23,86 %, `-637k` allocs/parse)**, alloc **`150,96 -> 122,83 Mo` (-18,63 %)**, binaire `-7 Ko`.
  - **`GO_PACKAGES=1` (défaut) `Tidy` :** **`112,10 -> 96,46 ms` (-13,95 % médiane, -15,08 % apparié, -15,19 % min `105,75 -> 89,69 ms`)**, mallocs **`3,19M -> 2,52M` (-20,96 %, `-669k` allocs/format)**, alloc **`205,99 -> 174,62 Mo` (-15,23 %)**.
  - **`GO_PACKAGES=0` `CST` / `Tidy` :** `CST` **`82,80 -> 67,66 ms` (-18,29 % médiane, -18,08 % apparié)** | `Tidy` **`111,18 -> 96,72 ms` (-13,01 % médiane, -13,34 % apparié)** (mallocs identiques `-23,86 %` / `-20,96 %`).
  - **Impact projeté vs baselines officielles `polypurs/README.md` :** `CST` Go (`76,56 ms`, `1.20x /JS`) passe sous `1.0x /JS` (~`62 ms` vs JS `63,74 ms`), et `tidy` (10 iters) Go (`149,77 ms`) passe sous C++ (`132,24 ms`).
- **Pistes futures identifiées par `pprof` (sous le seuil individuel de 5 % ou chantier distinct) :** descente paresseuse des closures locales inutilisées dans certaines branches de `switch` (ex. `insertLayout`, ~2 à 3 % mallocs), construction paresseuse des erreurs de backtracking dans `expectMap` (~7,8 % mallocs), et migration de `PBO` `CoreFn/Json.go` vers `ValueSlice(v)` pour débloquer `TypeArray` sans header (~3 % mallocs / ~1,2 % Mo).

### 3.2 `purjs` (JavaScript) : levier ciblé via PBO (zéro sur-ingénierie)
- [x] Reachability fine + `StubCache v2` livrés sur `edge` (`d111f2a` : **-25,2 %** Cold, **-22,3 %** total 4 scénarios `b8x`, **-58,8 %** LOC JS).
- [ ] Consommer Vague 2.3 PBO en `--release` : décurryfication globale et dévirtualisation 0-CFA pour supprimer les allocations de closures redondantes.
- [ ] **Stop là :** pas de passe escape/aliasing spécifique JS (V8 JIT fait déjà l'inlining et l'escape analysis spéculatifs).

### 3.3 `phpurs` (PHP) : fort levier PBO (élision de clones différée sous 5 %)
- [x] Reachability fine + `StubCache v2` + `ModuleScan` O(N) livrés sur `edge` (`f7ebc15` : **-24,9 %** Cold A/B et **6,90x** vs HEAD, **-58,4 %** LOC PHP), plus passe post-PBO (`fa4b89b` : **-19,1 %** LOC modulaire, **-25,0 %** CPU worker).
- [ ] Consommer Vague 2.3 PBO en `--release` (déjà propagée sur `edge-phpurs` `748413e` ; bump `spago.lock` + mesure A/B).
- [x] **Audit élision de clones uniques (`phpurs`) : NO-GO** (`3,38 %` des allocs explicites seulement, plafond < 1 à 3 % mur).

### 3.4 `pypurs` (Python) : fort levier PBO (coût des appels/closures Python)
- [x] Reachability fine + `StubCache v2` livrés sur `edge` (`5c44adb` : **-27,1 %** Cold, **-20,3 %** total 4 scénarios `b8x`, **-60,4 %** LOC Python).
- [ ] Consommer Vague 2.3 PBO en `--release` : décurryfication globale (`shouldUncurryAbs`) et 0-CFA pour réduire drastiquement le nombre de frames d'appels Python et de lambdas intermédiaires.
- [ ] **Stop là :** pas d'analyse mémoire bas niveau spécifique Python (inutile sous CPython GC).

### 3.5 `purwgsl` (WebGPU / WGSL) : levier moyen terme calé sur la roadmap GPU
- [ ] **Ne pas anticiper** sur les shaders monolithiques actuels (trop petits, 5 à 50 fonctions).
- [ ] Brancher `purlog` (0 FFI, préserve `CGO_ENABLED=0` de `purwgsl-kernel`) lorsque les chantiers de `purwgsl/todo2.md` convergent :
  - Phase 1 `ST.run` : échappement + aliasing + choix `var<function>` vs scratchpad `var<storage, read_write>` ;
  - `#20` `MutFixedArray` : preuve statique de non-aliasing `ptr<function>` (WGSL §13.2) ;
  - `#22` (`dpdx`/`dpdy`/`fwidth`) et `#23` (`enable subgroups;`) : analyse d'uniformité W3C WGSL §13.3 par point fixe contrôle + données.

### 3.6 `octopurs` (multi-tier, mergé et poussé sur `octopurs/main` `21b85cf`) : levier architectural, migration et sécurité
- [x] **Planificateur Strangler Fig exact (`octopurs migrate --to <target> [--top N] [--json]`) :** propage `blocked_by(Decl, LeafFfi)` sur `Mu.CoreFn` via `Purlog`, classe les bloqueurs FFI feuilles par impact (déclarations / modules débloqués, bloqueurs uniques) et calcule les coupes minimales sérialisables (`CodecGen.validateWireType`). Validé en conditions réelles sur `b8x` (`--entry api`, 9 765 decls, 682 modules) en **2,75 s** : `9 325 / 9 765` decls prêtes (**95 %**), 22 bloqueurs FFI feuilles exacts (dont `Core.Mod.Time.Instant._parseIsoString` bloquant 362 decls sur 79 modules, seul bloqueur pour 338 decls) et 23 coupes minimales sérialisables (dont `watermarkImage` isolant 4 bloqueurs en un seul `callAff`).
- [x] **Helpers polymorphes `forall t. On t a` :** propagation contextuelle `reaches_from_target(Decl, CallerTarget)` via `Purlog` dans `Octo.Split`, calculant exactement `isPublic`, `isInternal` (double appelant `publicDispatch` + `dispatch`), `edges`, `startOrder` et le repli 0-IPC même-cible.
- [x] **Qualité & sécurité trans-frontière (`octopurs lint [--strict] [--json]` + hints `octopurs inspect`) :** rétrécissement de captures profond (> niveau 1, ex. `cfg.db.host`, `cfg.meta.region.code`) avec subsomption de préfixes (`cfg.sub` subsume `cfg.sub.y`), détection interprocédurale N+1 RPC (`[OctoNPlusOneRpc]`, `[OctoRpcFanout]`), analyse de taint interprocédurale `Browser <-> @Server` vers les sinks FFI sensibles (`[OctoUntrustedFlow]`) et diffusions `Audience.All` (`[OctoPublicBroadcastTaint]`), et détection de fuites FFI serveur dans `@Browser` (`[OctoBrowserLeak]`). Validé sur Test 43 (4 piliers), Tests 1, 2, 6, 21, 23, 36, 37, 42, 7 exemples réels (0 alerte `--strict`) et `b8x --entry api` (**3,42 s**, 0 faux positifs). Mergé sur `octopurs/main` (`21b85cf`) et poussé.

### 3.7 `javapurs` & `sharpurs` (si réactivés)
- [ ] Héritage direct de Vague 2 PBO (reachability fine, 0-CFA, décurryfication, et faits `escapes`/`unique_owner` pour structs par valeur .NET et réduction du boxing d'interfaces JVM).

---

## Vague 4 : Évolutions du moteur `purlog` & formalisation Lean 4

- [x] **Format de résumés EDB incrémentaux (`ModuleFacts`) :** validé et déployé via `StubCache v2` (`*-stubs-v2.bin`) sur `purjs`, `pypurs`, `phpurs` et `CachedMeta.reachability` sur `purust` (0 matérialisation `mu` des modules inchangés en incrémental Release).
- [ ] **Optimisations moteur avancées (uniquement si `solve` > 150 ms sur `b8x` en natif ; aujourd'hui ~40 à 74 ms) :** jointures multi-voies (*leapfrog triejoin*) pour règles à 4+ atomes, ou parallélisation des strates/règles indépendantes.
- [ ] **(Fil rouge formation Lean 4) :** formaliser en Lean 4 la soundness de `Purlog.Demand` (monotonie de l'opérateur semi-naïf, conservation de toute déclaration atteignable et de tout `extDemanded`), puis la correction du widening `Top` et de la stratification.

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
