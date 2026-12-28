#!/usr/bin/env node
// Extracteur CoreFn -> fichier texte plat d'entiers (100 % lecture seule sur mu / purust).
// Permet d'alimenter exactement les mêmes faits EDB aux binaires JS, Go (`gopurs`) et Rust (`purust`).

import fs from "node:fs";
import path from "node:path";
import { performance } from "node:perf_hooks";

const TAG = {
  decl: 0,
  exported: 1,
  foreign_fn: 2,
  entry: 3,
  impure_root: 4,
  escape_root: 5,
  consume_root: 6,
  unknown_target: 7,
  is_identity_fn: 8,
  adt_def: 9,
  thread_boundary_adt: 10,
  fn_module: 11,
  direct_call: 12,
  indirect_call: 13,
  site_in_fn: 14,
  makes_closure: 15,
  assign: 16,
  return_var: 17,
  direct_call_res: 18,
  indirect_call_res: 19,
  escapes_into: 20,
  captures: 21,
  foreign_cb_arg: 22,
  adt_contains_adt: 23,
  emitted_companion: 24,
  formal_param: 25,
  direct_pass_arg: 26,
  caller_pass_arg: 27,
  pass_arg: 28,
  store_field: 29,
  load_field: 30,
  call_needs_abi: 31,
};

function extract(outputDir, entryFn, outFile) {
  const t0 = performance.now();
  const symToInt = new Map();
  let nextSym = 0;
  const intern = (s) => {
    let id = symToInt.get(s);
    if (id === undefined) {
      id = nextSym++;
      symToInt.set(s, id);
    }
    return id;
  };

  const lines = [];
  const add1 = (rel, a) => {
    lines.push(`${TAG[rel]} ${intern(a)}`);
  };
  const add2 = (rel, a, b) => {
    lines.push(`${TAG[rel]} ${intern(a)} ${intern(b)}`);
  };
  const add3 = (rel, a, b, c) => {
    lines.push(`${TAG[rel]} ${intern(a)} ${intern(b)} ${intern(c)}`);
  };

  add1("entry", entryFn);

  const qualifyMod = (modParts) => modParts.join(".");
  const qualifyVal = (modName, ident) => `${modName}.${ident}`;
  const isImpureForeignModule = (modName) =>
    modName === "Effect" ||
    modName.startsWith("Effect.") ||
    modName.startsWith("Node.") ||
    modName.startsWith("Control.Monad.ST") ||
    modName.startsWith("Data.Array.ST");

  const unwrapTypeApp = (e) => {
    let cur = e;
    while (cur && cur.type === "TypeApp") cur = cur.expression;
    return cur;
  };

  const isIdentityAbs = (e0) => {
    const e = unwrapTypeApp(e0);
    const body = unwrapTypeApp(e?.body);
    return Boolean(
      e &&
      e.type === "Abs" &&
      body &&
      body.type === "Var" &&
      !body.value?.moduleName &&
      body.value?.identifier === e.argument
    );
  };

  const envValuesContain = (env, targetVal) => {
    for (const v of env.values()) {
      if (v === targetVal) return true;
    }
    return false;
  };

  const modDirs = fs.readdirSync(outputDir).sort();
  const modules = [];
  const declArity = new Map();
  const dictSelector = new Map();
  const identityFn = new Set();
  const allForeigns = new Set();

  for (const modDir of modDirs) {
    const cfPath = path.join(outputDir, modDir, "corefn.json");
    if (!fs.existsSync(cfPath)) continue;
    let cf;
    try {
      cf = JSON.parse(fs.readFileSync(cfPath, "utf8"));
    } catch {
      continue;
    }
    const modName = qualifyMod(cf.moduleName || [modDir]);
    for (const f of cf.foreign || []) allForeigns.add(qualifyVal(modName, f));
    const flatDecls = [];
    for (const d of cf.decls || []) {
      if (d.bindType === "Rec") {
        for (const b of d.binds || []) flatDecls.push(b);
      } else {
        flatDecls.push(d);
      }
    }
    for (const b of flatDecls) {
      const q = qualifyVal(modName, b.identifier);
      let arity = 0;
      let cur = unwrapTypeApp(b.expression);
      while (cur && cur.type === "Abs") {
        arity++;
        cur = unwrapTypeApp(cur.body);
      }
      declArity.set(q, arity);

      const e = unwrapTypeApp(b.expression);
      const eb = unwrapTypeApp(e?.body);
      if (e && e.type === "Abs" && eb) {
        if (
          eb.type === "Accessor" &&
          unwrapTypeApp(eb.expression)?.type === "Var" &&
          !unwrapTypeApp(eb.expression).value?.moduleName &&
          unwrapTypeApp(eb.expression).value?.identifier === e.argument
        ) {
          dictSelector.set(q, eb.fieldName || "");
        } else if (
          eb.type === "Case" &&
          eb.caseExpressions?.length === 1 &&
          unwrapTypeApp(eb.caseExpressions[0])?.type === "Var" &&
          !unwrapTypeApp(eb.caseExpressions[0]).value?.moduleName &&
          unwrapTypeApp(eb.caseExpressions[0]).value?.identifier === e.argument &&
          eb.caseAlternatives?.length === 1 &&
          !eb.caseAlternatives[0].isGuarded &&
          eb.caseAlternatives[0].binders?.length === 1 &&
          eb.caseAlternatives[0].binders[0]?.binderType === "ConstructorBinder" &&
          eb.caseAlternatives[0].binders[0]?.binders?.length === 1 &&
          eb.caseAlternatives[0].binders[0].binders[0]?.binderType === "VarBinder"
        ) {
          const innerVar = eb.caseAlternatives[0].binders[0].binders[0].identifier;
          const altExpr = unwrapTypeApp(eb.caseAlternatives[0].expression);
          const altInner = unwrapTypeApp(altExpr?.expression);
          if (
            altExpr?.type === "Accessor" &&
            altInner?.type === "Var" &&
            !altInner.value?.moduleName &&
            altInner.value?.identifier === innerVar
          ) {
            dictSelector.set(q, altExpr.fieldName || "");
          }
        }
      }
      if (isIdentityAbs(e)) identityFn.add(q);
    }
    modules.push({ modName, cf, flatDecls });
  }

  let declCount = 0;
  let globalTempCounter = 0;
  const freshVar = (prefix) => `${prefix}#t${globalTempCounter++}`;

  for (const { modName, cf, flatDecls } of modules) {
    const foreignSet = new Set(cf.foreign || []);
    for (const f of foreignSet) {
      const qf = qualifyVal(modName, f);
      add1("foreign_fn", qf);
      add2("fn_module", qf, modName);
      if (isImpureForeignModule(modName)) add1("impure_root", qf);
    }

    const exportSet = new Set(cf.exports || []);
    const topLevelIds = new Set(flatDecls.map((b) => b.identifier));

    for (const b of flatDecls) {
      declCount++;
      const fnName = qualifyVal(modName, b.identifier);
      add1("decl", fnName);
      add2("fn_module", fnName, modName);
      if (exportSet.has(b.identifier)) add1("exported", fnName);
      if (b.expression && b.expression.type === "Constructor") continue;

      let body = unwrapTypeApp(b.expression);
      const localEnv = new Map();
      let paramIdx = 0;
      while (body && body.type === "Abs") {
        const pVar = `${fnName}#p${paramIdx}_${body.argument}`;
        add3("formal_param", fnName, String(paramIdx), pVar);
        localEnv.set(body.argument, pVar);
        paramIdx++;
        body = unwrapTypeApp(body.body);
      }

      const emitIndirectApply = (curFn, calleeVar, argVars) => {
        const resVar = freshVar(curFn);
        const site = `${curFn}@call${globalTempCounter++}`;
        add2("indirect_call", site, calleeVar);
        add2("site_in_fn", site, curFn);
        add2("indirect_call_res", resVar, site);
        for (let i = 0; i < argVars.length; i++) {
          add3("pass_arg", site, String(i), argVars[i]);
        }
        return resVar;
      };

      const walkExpr = (rawExpr, curFn, env, usedVars) => {
        const expr = unwrapTypeApp(rawExpr);
        if (!expr || typeof expr !== "object") return freshVar(curFn);

        switch (expr.type) {
          case "Var": {
            const val = expr.value;
            if (!val) return freshVar(curFn);
            if (!val.moduleName && env.has(val.identifier)) {
              const v = env.get(val.identifier);
              if (usedVars) usedVars.add(v);
              return v;
            }
            const targetMod = val.moduleName ? qualifyMod(val.moduleName) : modName;
            const q = qualifyVal(targetMod, val.identifier);
            if (!val.moduleName && !topLevelIds.has(val.identifier) && !foreignSet.has(val.identifier)) {
              return freshVar(curFn);
            }
            const v = freshVar(curFn);
            const ar = declArity.get(q) || 0;
            if (ar > 0 || allForeigns.has(q)) {
              add2("makes_closure", v, q);
            } else {
              add2("direct_call", curFn, q);
              add2("direct_call_res", v, q);
            }
            return v;
          }

          case "Abs": {
            const lamName = `${curFn}$lam${globalTempCounter++}`;
            add1("decl", lamName);
            add2("fn_module", lamName, modName);
            if (isIdentityAbs(expr)) {
              add1("is_identity_fn", lamName);
              const closVar = freshVar(curFn);
              add2("makes_closure", closVar, lamName);
              return closVar;
            }
            const lamEnv = new Map(env);
            let lamBody = expr;
            let pIdx = 0;
            const lamLocalVars = new Set();
            while (lamBody && lamBody.type === "Abs") {
              const pVar = `${lamName}#p${pIdx}_${lamBody.argument}`;
              add3("formal_param", lamName, String(pIdx), pVar);
              lamEnv.set(lamBody.argument, pVar);
              lamLocalVars.add(pVar);
              pIdx++;
              lamBody = unwrapTypeApp(lamBody.body);
            }
            const lamUsed = new Set();
            const retV = walkExpr(lamBody, lamName, lamEnv, lamUsed);
            add2("return_var", lamName, retV);

            const closVar = freshVar(curFn);
            add2("makes_closure", closVar, lamName);
            for (const uv of lamUsed) {
              if (!lamLocalVars.has(uv) && envValuesContain(env, uv)) {
                add2("captures", closVar, uv);
                if (usedVars) usedVars.add(uv);
              }
            }
            return closVar;
          }

          case "App": {
            const args = [];
            let head = expr;
            while (head && head.type === "App") {
              args.push(head.argument);
              head = unwrapTypeApp(head.abstraction);
            }
            args.reverse();

            if (head && head.type === "Var" && head.value && head.value.moduleName) {
              const hm = qualifyMod(head.value.moduleName);
              if (hm === "Data.Function" && head.value.identifier === "apply" && args.length >= 2) {
                let cur = { type: "App", abstraction: args[0], argument: args[1] };
                for (let k = 2; k < args.length; k++) cur = { type: "App", abstraction: cur, argument: args[k] };
                return walkExpr(cur, curFn, env, usedVars);
              }
              if (hm === "Data.Function" && head.value.identifier === "applyFlipped" && args.length >= 2) {
                let cur = { type: "App", abstraction: args[1], argument: args[0] };
                for (let k = 2; k < args.length; k++) cur = { type: "App", abstraction: cur, argument: args[k] };
                return walkExpr(cur, curFn, env, usedVars);
              }
            }

            const argVars = args.map((a) => walkExpr(a, curFn, env, usedVars));

            if (head && head.type === "Var" && head.value) {
              const val = head.value;
              const isLocal = !val.moduleName && env.has(val.identifier);
              if (!isLocal) {
                const targetMod = val.moduleName ? qualifyMod(val.moduleName) : modName;
                const callee = qualifyVal(targetMod, val.identifier);

                const isNewtype = head.annotation?.meta?.metaType === "IsNewtype";
                if ((isNewtype || identityFn.has(callee)) && argVars.length >= 1) {
                  if (argVars.length === 1) return argVars[0];
                  return emitIndirectApply(curFn, argVars[0], argVars.slice(1));
                }

                if (dictSelector.has(callee) && argVars.length >= 1) {
                  const field = dictSelector.get(callee);
                  const methodVar = freshVar(curFn);
                  add3("load_field", methodVar, argVars[0], field);
                  if (argVars.length === 1) return methodVar;
                  return emitIndirectApply(curFn, methodVar, argVars.slice(1));
                }

                if (head.annotation?.meta?.metaType === "IsConstructor") {
                  const resVar = freshVar(curFn);
                  for (let i = 0; i < argVars.length; i++) {
                    add2("escapes_into", resVar, argVars[i]);
                    add3("store_field", resVar, `${callee}#${i}`, argVars[i]);
                  }
                  return resVar;
                }

                if (allForeigns.has(callee)) {
                  const resVar = freshVar(curFn);
                  add2("direct_call", curFn, callee);
                  add2("direct_call_res", resVar, callee);
                  for (let i = 0; i < argVars.length; i++) {
                    add3("direct_pass_arg", callee, String(i), argVars[i]);
                    add2("foreign_cb_arg", curFn, argVars[i]);
                  }
                  return resVar;
                }

                const ar = declArity.get(callee);
                if (ar !== undefined && ar === 0) {
                  const fnVal = freshVar(curFn);
                  add2("direct_call", curFn, callee);
                  add2("direct_call_res", fnVal, callee);
                  return emitIndirectApply(curFn, fnVal, argVars);
                }

                const directN = ar !== undefined ? Math.min(ar, argVars.length) : argVars.length;
                const directRes = freshVar(curFn);
                add2("direct_call", curFn, callee);
                add2("direct_call_res", directRes, callee);
                for (let i = 0; i < directN; i++) {
                  add3("direct_pass_arg", callee, String(i), argVars[i]);
                  add3("caller_pass_arg", curFn, callee, argVars[i]);
                }

                if (ar !== undefined && argVars.length < ar) {
                  add2("makes_closure", directRes, callee);
                  for (const av of argVars) add2("captures", directRes, av);
                  return directRes;
                }
                if (ar !== undefined && argVars.length > ar) {
                  return emitIndirectApply(curFn, directRes, argVars.slice(ar));
                }
                return directRes;
              }
            }

            const calleeVar = walkExpr(head, curFn, env, usedVars);
            return emitIndirectApply(curFn, calleeVar, argVars);
          }

          case "Let": {
            const letEnv = new Map(env);
            const binds = expr.binds || [];
            for (const lb of binds) {
              if (lb.bindType === "Rec") {
                for (const rb of lb.binds || []) letEnv.set(rb.identifier, `${curFn}#let_${rb.identifier}_${globalTempCounter++}`);
              } else {
                letEnv.set(lb.identifier, `${curFn}#let_${lb.identifier}_${globalTempCounter++}`);
              }
            }
            for (const lb of binds) {
              if (lb.bindType === "Rec") {
                for (const rb of lb.binds || []) {
                  add2("assign", letEnv.get(rb.identifier), walkExpr(rb.expression, curFn, letEnv, usedVars));
                }
              } else {
                add2("assign", letEnv.get(lb.identifier), walkExpr(lb.expression, curFn, letEnv, usedVars));
              }
            }
            return walkExpr(expr.expression, curFn, letEnv, usedVars);
          }

          case "Case": {
            const scrutVars = (expr.caseExpressions || []).map((ce) => walkExpr(ce, curFn, env, usedVars));
            const resVar = freshVar(curFn);
            const bindBinder = (binder, scrutVar, bEnv) => {
              if (!binder || typeof binder !== "object") return;
              switch (binder.binderType) {
                case "VarBinder": {
                  const v = `${curFn}#b_${binder.identifier}_${globalTempCounter++}`;
                  bEnv.set(binder.identifier, v);
                  add2("assign", v, scrutVar);
                  break;
                }
                case "NamedBinder": {
                  const v = `${curFn}#b_${binder.identifier}_${globalTempCounter++}`;
                  bEnv.set(binder.identifier, v);
                  add2("assign", v, scrutVar);
                  bindBinder(binder.binder, scrutVar, bEnv);
                  break;
                }
                case "ConstructorBinder": {
                  const sub = binder.binders || [];
                  if (binder.annotation?.meta?.metaType === "IsNewtype" && sub.length === 1) {
                    bindBinder(sub[0], scrutVar, bEnv);
                    break;
                  }
                  const ctorMod = binder.constructorName?.moduleName ? qualifyMod(binder.constructorName.moduleName) : modName;
                  const ctorId = `${ctorMod}.${binder.constructorName?.identifier || "?"}`;
                  for (let i = 0; i < sub.length; i++) {
                    const fv = freshVar(curFn);
                    add3("load_field", fv, scrutVar, `${ctorId}#${i}`);
                    bindBinder(sub[i], fv, bEnv);
                  }
                  break;
                }
                case "LiteralBinder": {
                  if (binder.literal?.literalType === "ArrayLiteral") {
                    for (const sb of binder.literal.value || []) {
                      const fv = freshVar(curFn);
                      add2("escapes_into", scrutVar, fv);
                      bindBinder(sb, fv, bEnv);
                    }
                  } else if (binder.literal?.literalType === "ObjectLiteral") {
                    for (const [k, sb] of binder.literal.value || []) {
                      const fv = freshVar(curFn);
                      add3("load_field", fv, scrutVar, k);
                      bindBinder(sb, fv, bEnv);
                    }
                  }
                  break;
                }
                default:
                  break;
              }
            };

            for (const alt of expr.caseAlternatives || []) {
              const altEnv = new Map(env);
              const binders = alt.binders || [];
              for (let i = 0; i < binders.length; i++) {
                bindBinder(binders[i], scrutVars[i] || freshVar(curFn), altEnv);
              }
              if (alt.isGuarded) {
                for (const g of alt.expressions || []) {
                  walkExpr(g.guard, curFn, altEnv, usedVars);
                  add2("assign", resVar, walkExpr(g.expression, curFn, altEnv, usedVars));
                }
              } else {
                add2("assign", resVar, walkExpr(alt.expression, curFn, altEnv, usedVars));
              }
            }
            return resVar;
          }

          case "Accessor": {
            const objV = walkExpr(expr.expression, curFn, env, usedVars);
            const resVar = freshVar(curFn);
            add3("load_field", resVar, objV, expr.fieldName || "");
            return resVar;
          }

          case "ObjectUpdate": {
            const objV = walkExpr(expr.expression, curFn, env, usedVars);
            const resVar = freshVar(curFn);
            add2("assign", resVar, objV);
            add2("escapes_into", resVar, objV);
            for (const [k, vExpr] of expr.updates || []) {
              const fv = walkExpr(vExpr, curFn, env, usedVars);
              add3("store_field", resVar, k, fv);
              add2("escapes_into", resVar, fv);
            }
            return resVar;
          }

          case "Literal": {
            const resVar = freshVar(curFn);
            const lit = expr.value;
            if (lit && lit.literalType === "ObjectLiteral") {
              for (const [k, vExpr] of lit.value || []) {
                const fv = walkExpr(vExpr, curFn, env, usedVars);
                add3("store_field", resVar, k, fv);
                add2("escapes_into", resVar, fv);
              }
            } else if (lit && lit.literalType === "ArrayLiteral") {
              for (const elem of lit.value || []) {
                add2("escapes_into", resVar, walkExpr(elem, curFn, env, usedVars));
              }
            }
            return resVar;
          }

          default:
            return freshVar(curFn);
        }
      };

      add2("return_var", fnName, walkExpr(body, fnName, localEnv, null));
    }
  }

  fs.mkdirSync(path.dirname(outFile), { recursive: true });
  const header = `${modules.length} ${declCount} ${nextSym} ${lines.length}\n`;
  fs.writeFileSync(outFile, header + lines.join("\n") + "\n", "utf8");
  console.log(`[extract] ${outFile}: ${modules.length} mods, ${declCount} decls, ${lines.length} facts, ${nextSym} syms (${Math.round(performance.now() - t0)} ms)`);
}

const [outputDir, entryFn, outFile] = process.argv.slice(2);
if (!outputDir || !entryFn || !outFile) {
  console.error("Usage: node extract-corefn.mjs <outputDir> <entryFn> <outFile>");
  process.exit(1);
}
extract(outputDir, entryFn, outFile);
