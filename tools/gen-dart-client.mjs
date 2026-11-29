#!/usr/bin/env node
// Generates the typed Dart API client for apps/mobile from the OpenAPI spec.
//
//   Usage (repo root):  node tools/gen-dart-client.mjs
//   Input:              openapi/openapi.json   (refresh first: `pnpm openapi`)
//   Output:             apps/mobile/lib/core/api/generated/generated_api.dart
//                       apps/mobile/lib/core/api/generated/README.md
//
// Output is deterministic (spec key order, no timestamps) so diffs only move
// when the contract does. The spec's `application/json` 2xx `data` payloads
// become Dart classes; endpoints without a shaped `data` schema fall back to
// `Map<String, dynamic>` rather than emitting broken types.

import { execSync } from 'node:child_process';
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const specPath = join(root, 'openapi', 'openapi.json');
const outDir = join(root, 'apps', 'mobile', 'lib', 'core', 'api', 'generated');
const spec = JSON.parse(readFileSync(specPath, 'utf8'));

// ---------- naming ----------

const pascal = (s) =>
  s
    .split(/[_\-\s./{}]+/)
    .filter(Boolean)
    .map((w) => w[0].toUpperCase() + w.slice(1))
    .join('');
const camel = (s) => {
  const p = pascal(s);
  return p.length ? p[0].toLowerCase() + p.slice(1) : p;
};
const singular = (w) =>
  w.endsWith('ies')
    ? w.slice(0, -3) + 'y'
    : w.endsWith('s') && !w.endsWith('ss')
      ? w.slice(0, -1)
      : w;
const refName = (ref) => ref.split('/').pop();
const isParamSeg = (s) => s.startsWith('{') && s.endsWith('}');
const pathSegments = (path) =>
  path.split('/').filter((s) => s && !/^v\d+$/.test(s));

// ---------- spec walking ----------

const HTTP = new Set(['get', 'post', 'put', 'patch', 'delete', 'head', 'options']);

const ops = [];
for (const [path, item] of Object.entries(spec.paths ?? {})) {
  for (const [method, op] of Object.entries(item)) {
    if (!HTTP.has(method.toLowerCase())) continue;
    ops.push({ method: method.toLowerCase(), path, op });
  }
}

const dataSchemaOf = (op) => {
  const res = op.responses ?? {};
  const code = Object.keys(res)
    .filter((c) => /^2/.test(c))
    .sort()[0];
  if (!code) return null;
  const schema = res[code]?.content?.['application/json']?.schema;
  return schema?.properties?.data ?? null;
};

const requestBodySchema = (op) =>
  op.requestBody?.content?.['application/json']?.schema ?? null;

const isNull = (t) => (Array.isArray(t) ? t.includes('null') : t === 'null');
const baseType = (t) =>
  Array.isArray(t) ? t.find((x) => x !== 'null') : t;
const enumDoc = (ps) => {
  const values = (ps.enum ?? []).filter((v) => v !== null);
  return values.length ? `/// one of: ${values.join(' | ')}` : null;
};

const dartScalar = (schema) =>
  ({ string: 'String', integer: 'int', number: 'double', boolean: 'bool' })[
    baseType(schema?.type)
  ] ?? 'String';

// Method name: operationId when present, else <verb><static path segments>.
// A static segment is singularized when it is followed by a {param} segment,
// and the last segment is singularized for non-GET methods (create+item).
const VERB = { get: 'get', post: 'create', put: 'put', patch: 'patch', delete: 'delete' };
function methodName(e, taken) {
  let name;
  if (e.op.operationId) {
    name = camel(e.op.operationId);
  } else {
    const segs = pathSegments(e.path);
    const words = segs
      .map((s, i) => ({ s, next: segs[i + 1] }))
      .filter((x) => !isParamSeg(x.s))
      .map((x, i, arr) =>
        (x.next && isParamSeg(x.next)) ||
        (e.method !== 'get' && i === arr.length - 1)
          ? singular(x.s)
          : x.s,
      );
    name = (VERB[e.method] ?? e.method) + words.map(pascal).join('');
  }
  let candidate = name;
  for (let i = 2; taken.has(candidate); i++) candidate = `${name}${i}`;
  taken.add(candidate);
  return candidate;
}

// Path params: `{id}` becomes `<parentResource>Id` for readable signatures
// (`/v1/workouts/{id}` -> `workoutId`); other names camelCase as-is.
function pathParamsOf(e) {
  const segs = pathSegments(e.path);
  const out = [];
  segs.forEach((s, i) => {
    if (!isParamSeg(s)) return;
    const raw = s.slice(1, -1);
    let name = camel(raw);
    if (name === 'id') {
      const prev = [...segs.slice(0, i)].reverse().find((x) => !isParamSeg(x));
      name = prev ? `${singular(camel(prev))}Id` : 'id';
    }
    out.push({ raw, name });
  });
  return out;
}

const queryParamsOf = (e) =>
  (e.op.parameters ?? [])
    .filter((p) => p.in === 'query')
    .map((p) => ({
      name: camel(p.name),
      required: !!p.required,
      type: dartScalar(p.schema),
    }));

const headerParamsOf = (e) =>
  (e.op.parameters ?? [])
    .filter((p) => p.in === 'header' && p.name !== 'Idempotency-Key')
    .map((p) => ({ name: p.name, required: !!p.required, schema: p.schema }));

// ---------- return-type resolution ----------

// composed: { name, refs: [schemaName], inline: { properties, required } }
const composed = [];
const neededRefs = new Set();

function resolveReturn(e) {
  const data = dataSchemaOf(e.op);
  if (!data) return { kind: 'raw', dart: 'Map<String, dynamic>' };
  if (data.$ref) {
    neededRefs.add(refName(data.$ref));
    return { kind: 'object', dart: refName(data.$ref), schema: data.$ref };
  }
  if (data.allOf) {
    const refs = data.allOf.filter((p) => p.$ref).map((p) => refName(p.$ref));
    const inline = data.allOf.find((p) => p.type === 'object') ?? null;
    const name = refs.length
      ? `${refs[0]}Detail`
      : `${pascal(e.path.split('/').filter(Boolean).pop())}Data`;
    for (const r of refs) neededRefs.add(r);
    for (const p of data.allOf) {
      if (!p.$ref && p.type === 'object') {
        for (const ps of Object.values(p.properties ?? {})) {
          if (ps.items?.$ref) neededRefs.add(refName(ps.items.$ref));
          if (ps.$ref) neededRefs.add(refName(ps.$ref));
        }
      }
    }
    if (!composed.some((c) => c.name === name)) {
      composed.push({ name, refs, inline, from: `${e.method.toUpperCase()} ${e.path}` });
    }
    return { kind: 'object', dart: name };
  }
  if (baseType(data.type) === 'array' && data.items?.$ref) {
    neededRefs.add(refName(data.items.$ref));
    return { kind: 'list', dart: `List<${refName(data.items.$ref)}>`, item: refName(data.items.$ref) };
  }
  if (baseType(data.type) === 'object' && data.properties) {
    return { kind: 'map', dart: 'Map<String, dynamic>' };
  }
  return { kind: 'raw', dart: 'Map<String, dynamic>' };
}

// ---------- DTO class emission (DFS, deps first) ----------

const classSrc = [];
const doneClasses = new Set();

// dartType resolves a property schema to {dart, kind, item?}; nested object /
// object-array shapes register a follow-up class in `nested`.
function dartType(ps, prop, parent, nested) {
  const nullable = isNull(ps.type);
  if (ps.$ref) return { dart: refName(ps.$ref), kind: 'ref', nullable };
  switch (baseType(ps.type)) {
    case 'string': return { dart: 'String', kind: 'string', nullable };
    case 'integer': return { dart: 'int', kind: 'int', nullable };
    case 'number': return { dart: 'double', kind: 'double', nullable };
    case 'boolean': return { dart: 'bool', kind: 'bool', nullable };
    case 'array': {
      const it = ps.items ?? {};
      if (it.$ref) {
        return { dart: `List<${refName(it.$ref)}>`, kind: 'listClass', item: refName(it.$ref), nullable };
      }
      if (baseType(it.type) === 'object' && it.properties) {
        const cn = parent + pascal(singular(prop));
        nested.push({ name: cn, schema: it });
        return { dart: `List<${cn}>`, kind: 'listClass', item: cn, nullable };
      }
      const prim = dartScalar(it) === 'String' && !it.type ? 'Object' : dartScalar(it);
      return { dart: `List<${prim}>`, kind: 'listPrim', item: prim, nullable };
    }
    case 'object': {
      if (ps.properties) {
        const cn = parent + pascal(prop);
        nested.push({ name: cn, schema: ps });
        return { dart: cn, kind: 'ref', nullable };
      }
      return { dart: 'Map<String, dynamic>', kind: 'map', nullable: true };
    }
    default:
      return { dart: 'Object', kind: 'any', nullable: true };
  }
}

function parseExpr(field) {
  const j = `j['${field.key}']`;
  switch (field.kind) {
    case 'string':
      return field.nullable ? `${j} as String?` : `${j} as String? ?? ''`;
    case 'int':
      return field.nullable
        ? `(${j} as num?)?.toInt()`
        : `(${j} as num?)?.toInt() ?? 0`;
    case 'double':
      return field.nullable
        ? `(${j} as num?)?.toDouble()`
        : `(${j} as num?)?.toDouble() ?? 0`;
    case 'bool':
      return field.nullable ? `${j} as bool?` : `${j} as bool? ?? false`;
    case 'ref':
      return field.nullable
        ? `${j} is Map ? ${field.dart}.fromJson(_asMap(${j})) : null`
        : `${field.dart}.fromJson(_asMap(${j}))`;
    case 'listClass':
      return field.nullable
        ? `${j} is List ? [for (final e in (${j} as List)) if (e is Map) ${field.item}.fromJson(_asMap(e))] : null`
        : `[for (final e in (${j} as List? ?? const [])) if (e is Map) ${field.item}.fromJson(_asMap(e))]`;
    case 'listPrim':
      return field.nullable
        ? `${j} is List ? [for (final e in (${j} as List)) '$e'] : null`
        : `[for (final e in (${j} as List? ?? const [])) '$e']`;
    case 'map':
      return `${j} is Map ? _asMap(${j}) : null`;
    default:
      return j;
  }
}

function genClass(name, schema) {
  const nested = [];
  const required = new Set(schema.required ?? []);
  const fields = [];
  for (const [prop, ps] of Object.entries(schema.properties ?? {})) {
    const t = dartType(ps, prop, name, nested);
    const nullable = t.nullable || !required.has(prop);
    fields.push({
      key: prop,
      name: camel(prop),
      dart: t.dart + (nullable ? '?' : ''),
      kind: t.kind,
      item: t.item,
      nullable,
      doc: enumDoc(ps) ?? (ps.format === 'date-time' ? '/// ISO-8601 date-time as sent by the server.' : null),
      req: !nullable,
    });
  }
  const lines = [];
  lines.push(`/// \`${name}\` as returned in an endpoint's \`data\` payload.`);
  lines.push(`class ${name} {`);
  lines.push(`  const ${name}({`);
  for (const f of fields) {
    lines.push(`    ${f.req ? 'required ' : ''}this.${f.name},`);
  }
  lines.push('  });');
  lines.push('');
  for (const f of fields) {
    if (f.doc) lines.push(`  ${f.doc}`);
    lines.push(`  final ${f.dart} ${f.name};`);
  }
  lines.push('');
  lines.push(`  factory ${name}.fromJson(Map<String, dynamic> j) => ${name}(`);
  for (const f of fields) {
    lines.push(`        ${f.name}: ${parseExpr(f)},`);
  }
  lines.push('      );');
  lines.push('}');
  return { src: lines.join('\n'), nested };
}

function emitSchemaClass(name) {
  if (doneClasses.has(name)) return;
  const schema = spec.components?.schemas?.[name];
  if (!schema || baseType(schema.type) !== 'object' || !schema.properties) return;
  doneClasses.add(name);
  const { src, nested } = genClass(name, schema);
  classSrc.push(src);
  const queue = [...nested];
  while (queue.length) {
    const n = queue.shift();
    if (doneClasses.has(n.name)) continue;
    doneClasses.add(n.name);
    const g = genClass(n.name, n.schema);
    classSrc.push(g.src);
    queue.push(...g.nested);
  }
  // $ref fields pointing at other top-level schemas (not present in the
  // current spec, but handled for correctness).
  for (const ps of Object.values(schema.properties ?? {})) {
    if (ps.$ref) emitSchemaClass(refName(ps.$ref));
    if (ps.items?.$ref) emitSchemaClass(refName(ps.items.$ref));
  }
}

function emitComposed(c) {
  for (const r of c.refs) emitSchemaClass(r);
  if (doneClasses.has(c.name)) return;
  doneClasses.add(c.name);
  const nested = [];
  const lines = [];
  lines.push(`/// \`${c.from}\` \`data\` payload — composed response object.`);
  lines.push(`class ${c.name} {`);
  const ctor = [];
  const decl = [];
  const init = [];
  for (const r of c.refs) {
    const f = camel(r);
    ctor.push(`required this.${f},`);
    decl.push(`final ${r} ${f};`);
    init.push(`        ${f}: ${r}.fromJson(j),`);
  }
  const required = new Set(c.inline?.required ?? []);
  for (const [prop, ps] of Object.entries(c.inline?.properties ?? {})) {
    const t = dartType(ps, prop, c.name, nested);
    const nullable = t.nullable || !required.has(prop);
    const f = {
      key: prop, name: camel(prop), dart: t.dart + (nullable ? '?' : ''),
      kind: t.kind, item: t.item, nullable,
    };
    ctor.push(`${nullable ? '' : 'required '}this.${f.name},`);
    decl.push(`final ${f.dart} ${f.name};`);
    init.push(`        ${f.name}: ${parseExpr(f)},`);
  }
  lines.push(`  const ${c.name}({`);
  for (const l of ctor) lines.push(`    ${l}`);
  lines.push('  });');
  lines.push('');
  for (const l of decl) lines.push(`  ${l}`);
  lines.push('');
  lines.push(`  factory ${c.name}.fromJson(Map<String, dynamic> j) => ${c.name}(`);
  for (const l of init) lines.push(l);
  lines.push('      );');
  lines.push('}');
  classSrc.push(lines.join('\n'));
  // nested discovered inside composed inline parts (BFS so deeper nesting
  // also emits).
  const queue = [...nested];
  while (queue.length) {
    const n = queue.shift();
    if (doneClasses.has(n.name)) continue;
    doneClasses.add(n.name);
    const g = genClass(n.name, n.schema);
    classSrc.push(g.src);
    queue.push(...g.nested);
  }
}

// ---------- endpoint emission ----------

const takenNames = new Set();
const endpoints = ops.map((e) => {
  const ret = resolveReturn(e);
  return {
    e,
    name: methodName(e, takenNames),
    pathParams: pathParamsOf(e),
    queryParams: queryParamsOf(e),
    headerParams: headerParamsOf(e),
    hasBody: !!requestBodySchema(e.op),
    ret,
  };
});

// Register types in endpoint order (DFS with deps before users).
for (const ep of endpoints) {
  const data = dataSchemaOf(ep.e.op);
  if (!data) continue;
  if (data.allOf) {
    const c = composed.find((x) => x.name === ep.ret.dart);
    if (c) emitComposed(c);
  } else if (data.$ref) {
    emitSchemaClass(refName(data.$ref));
  } else if (baseType(data.type) === 'array' && data.items?.$ref) {
    emitSchemaClass(refName(data.items.$ref));
  }
}

const needsPatch = endpoints.some((ep) => ep.e.method === 'patch');
const needsDelete = endpoints.some((ep) => ep.e.method === 'delete');
const needsAuthedSend = needsPatch || needsDelete;
const needsQs = endpoints.some((ep) => ep.queryParams.length);
const needsDataMap = endpoints.some((ep) => ep.ret.kind === 'object' || ep.ret.kind === 'map');
const needsDataList = endpoints.some((ep) => ep.ret.kind === 'list');

const dartPath = (e, pps) => {
  let p = e.path;
  for (const pp of pps) p = p.split(`{${pp.raw}}`).join(`$${pp.name}`);
  return p;
};

function genMethod(ep) {
  const { e, name, pathParams, queryParams, headerParams, hasBody, ret } = ep;
  const doc = [`/// \`${e.method.toUpperCase()} ${e.path}\``];
  if (ret.kind === 'raw') {
    doc[0] += ' — no response schema in the spec; returns the raw decoded body.';
  } else if (ret.kind === 'map') {
    doc[0] += ' — `data` unwraps to `Map<String, dynamic>`.';
  } else {
    doc[0] += ` — \`data\` unwraps to \`${ret.dart}\`.`;
  }
  const positional = [];
  for (const p of pathParams) positional.push(`String ${p.name}`);
  if (hasBody) positional.push('Map<String, dynamic> body');
  const named = [];
  const headerEntries = [];
  for (const h of headerParams) {
    if (h.name === 'If-Match') {
      named.push('required int version');
      headerEntries.push(`'If-Match': '"$version"'`);
      doc.push('/// Sends `If-Match: "<version>"`; a stale write surfaces a 409 [ApiError].');
    } else {
      const p = camel(h.name);
      named.push(`${h.required ? 'required String' : 'String?'} ${p}`);
      headerEntries.push(
        h.required ? `'${h.name}': ${p}` : `if (${p} != null) '${h.name}': ${p}`,
      );
    }
  }
  for (const q of queryParams) {
    named.push(`${q.required ? `required ${q.type}` : `${q.type}?`} ${q.name}`);
  }
  const sig =
    positional.join(', ') +
    (named.length ? `${positional.length ? ', ' : ''}{${named.join(', ')}}` : '');
  let pathExpr = `'${dartPath(e, pathParams)}'`;
  if (queryParams.length) {
    const mapLit = `{${queryParams.map((q) => `'${q.name}': ${q.name}`).join(', ')}}`;
    pathExpr = `'${dartPath(e, pathParams)}$\{_qs(${mapLit})}'`;
  }
  const lines = [];
  for (const d of doc) lines.push(`  ${d}`);
  const hdrs = headerEntries.length ? `, headers: {${headerEntries.join(', ')}}` : '';
  const call = (() => {
    switch (e.method) {
      case 'get': return `_api.getJson(${pathExpr})`;
      case 'post': return `_api.postJson(${pathExpr}, body)`;
      case 'put': return `_api.putJson(${pathExpr}, body)`;
      case 'patch': return `_patchJson(${pathExpr}${hasBody ? ', body: body' : ''}${hdrs})`;
      case 'delete': return `_deleteJson(${pathExpr}${hdrs})`;
      default: return `_api.getJson(${pathExpr})`;
    }
  })();
  if (ret.kind === 'raw') {
    lines.push(`  Future<${ret.dart}> ${name}(${sig}) => ${call};`);
  } else {
    lines.push(`  Future<${ret.dart}> ${name}(${sig}) async {`);
    lines.push(`    final env = await ${call};`);
    if (ret.kind === 'object') {
      lines.push(`    return ${ret.dart}.fromJson(_dataMap(env));`);
    } else if (ret.kind === 'list') {
      lines.push(`    return [for (final j in _dataList(env)) ${ret.item}.fromJson(j)];`);
    } else {
      lines.push('    return _dataMap(env);');
    }
    lines.push('  }');
  }
  return lines.join('\n');
}

// ---------- file assembly ----------

const header = [
  '// GENERATED from openapi/openapi.json — do not edit.',
  '// Regenerate: `pnpm openapi` then `node tools/gen-dart-client.mjs`.',
].join('\n');

const imports = [
  "import '../repsense_api.dart';",
];
if (needsAuthedSend) {
  imports.unshift(
    "import 'dart:async';",
    "import 'dart:convert';",
    "import 'dart:io';",
    '',
  );
  imports.push(
    "import '../../../features/offline/journal.dart' show newUuid;",
    "import '../../../features/offline/sync.dart' show ApiResponse, TransportException;",
    "import '../../auth/auth.dart';",
  );
}

const helpers = [];
helpers.push([
  '/// Coerces a decoded JSON value to a string-keyed map (empty when not a',
  '/// JSON object) so generated `fromJson` parsers stay total.',
  'Map<String, dynamic> _asMap(Object? v) =>',
  "    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};",
].join('\n'));
if (needsDataMap) {
  helpers.push([
    '/// Unwraps the `{data, version, request_id}` envelope `data` object.',
    'Map<String, dynamic> _dataMap(Map<String, dynamic> env) =>',
    "    _asMap(env['data']);",
  ].join('\n'));
}
if (needsDataList) {
  helpers.push([
    '/// Unwraps the envelope `data` array into JSON objects.',
    'List<Map<String, dynamic>> _dataList(Map<String, dynamic> env) => [',
    "      for (final e in (env['data'] is List ? env['data'] as List : const []))",
    '        if (e is Map) Map<String, dynamic>.from(e),',
    '    ];',
  ].join('\n'));
}
if (needsQs) {
  helpers.push([
    '/// Builds a `?a=b` query string, skipping null values.',
    'String _qs(Map<String, Object?> params) {',
    '  final parts = <String>[];',
    '  params.forEach((k, v) {',
    "    if (v != null) parts.add('$k=${Uri.encodeQueryComponent('$v')}');",
    '  });',
    "  return parts.isEmpty ? '' : '?${parts.join('&')}';",
    '}',
  ].join('\n'));
}

const apiLines = [];
apiLines.push('/// Typed client generated from `openapi/openapi.json`. Each method');
apiLines.push('/// sends the spec-derived path/verb through [RepSenseApi] and unwraps');
apiLines.push('/// the `{data, version, request_id}` envelope into the DTOs below.');
apiLines.push('///');
apiLines.push('/// `Idempotency-Key` is supplied automatically on mutations.');
if (needsAuthedSend) {
  apiLines.push('/// PATCH/DELETE verbs ride the same authed transport policy as');
  apiLines.push('/// CalendarService (Bearer + refresh-once-401); wire [auth] (and a');
  apiLines.push('/// shared [clientFactory] in tests) to enable them — [canMutate] is');
  apiLines.push('/// false without a session and mutations fail honestly.');
}
apiLines.push('class GeneratedApi {');
apiLines.push('  GeneratedApi(this._api' +
  (needsAuthedSend ? ', {this.auth, HttpClient Function()? clientFactory})' : ')') +
  (needsAuthedSend ? '\n      : _clientFactory = clientFactory ?? HttpClient.new;' : ';'));
apiLines.push('');
apiLines.push('  final RepSenseApi _api;');
if (needsAuthedSend) {
  apiLines.push('');
  apiLines.push('  /// Session used for PATCH/DELETE (verbs [RepSenseApi] cannot send).');
  apiLines.push('  final AuthClient? auth;');
  apiLines.push('  final HttpClient Function() _clientFactory;');
  apiLines.push('  HttpClient? _http;');
  apiLines.push('');
  apiLines.push('  /// False when no session is wired — callers should disable');
  apiLines.push('  /// mutation affordances instead of hitting `not_connected`.');
  apiLines.push('  bool get canMutate => auth != null;');
}
apiLines.push('');
apiLines.push(endpoints.map(genMethod).join('\n\n'));
if (needsAuthedSend) {
  apiLines.push('');
  apiLines.push('  // ---------- PATCH/DELETE transport ----------');
  apiLines.push('  //');
  apiLines.push('  // Mirrors RepSenseApi._send/_attempt for the verbs that class cannot');
  apiLines.push('  // send (same approach as CalendarService._sendAuthed): Bearer token,');
  apiLines.push('  // refresh-once-on-401, problem+json into [ApiError].');
  apiLines.push('');
  if (needsPatch) {
    apiLines.push('  /// `PATCH` with the same idempotency policy as [RepSenseApi.postJson]:');
    apiLines.push('  /// supplies `Idempotency-Key` when the caller did not and throws a');
    apiLines.push('  /// typed [ApiError] on any non-2xx.');
    apiLines.push('  Future<Map<String, dynamic>> _patchJson(');
    apiLines.push('    String path, {');
    apiLines.push('    Map<String, dynamic>? body,');
    apiLines.push('    Map<String, String> headers = const {},');
    apiLines.push('  }) =>');
    apiLines.push("      _sendAuthedJson('PATCH', path, body, headers);");
    apiLines.push('');
  }
  if (needsDelete) {
    apiLines.push('  /// `DELETE` counterpart to [_patchJson].');
    apiLines.push('  Future<Map<String, dynamic>> _deleteJson(');
    apiLines.push('    String path, {');
    apiLines.push('    Map<String, String> headers = const {},');
    apiLines.push('  }) =>');
    apiLines.push("      _sendAuthedJson('DELETE', path, null, headers);");
    apiLines.push('');
  }
  apiLines.push('  Future<Map<String, dynamic>> _sendAuthedJson(');
  apiLines.push('    String method,');
  apiLines.push('    String path,');
  apiLines.push('    Map<String, dynamic>? body,');
  apiLines.push('    Map<String, String> headers,');
  apiLines.push('  ) async {');
  apiLines.push("    final merged = {'Idempotency-Key': newUuid(), ...headers};");
  apiLines.push('    final res = await _sendAuthed(method, path, body, merged);');
  apiLines.push('    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);');
  apiLines.push('    return res.body;');
  apiLines.push('  }');
  apiLines.push('');
  apiLines.push('  Future<ApiResponse> _sendAuthed(');
  apiLines.push('    String method,');
  apiLines.push('    String path,');
  apiLines.push('    Map<String, dynamic>? body,');
  apiLines.push('    Map<String, String> headers,');
  apiLines.push('  ) async {');
  apiLines.push('    final auth = this.auth;');
  apiLines.push('    if (auth == null) {');
  apiLines.push('      throw ApiError(');
  apiLines.push('        status: 0,');
  apiLines.push("        code: 'not_connected',");
  apiLines.push("        message: 'This call requires a signed-in connection.',");
  apiLines.push('      );');
  apiLines.push('    }');
  apiLines.push('    String token;');
  apiLines.push('    try {');
  apiLines.push('      token = await auth.validAccessToken();');
  apiLines.push('    } on AuthException catch (e) {');
  apiLines.push('      throw ApiError(status: 401, code: e.code, message: e.message);');
  apiLines.push('    }');
  apiLines.push('    var res = await _attempt(method, path, body, headers, token);');
  apiLines.push('    if (res.status == 401) {');
  apiLines.push('      try {');
  apiLines.push('        await auth.refresh();');
  apiLines.push('      } on AuthException catch (e) {');
  apiLines.push('        throw ApiError(status: 401, code: e.code, message: e.message);');
  apiLines.push('      }');
  apiLines.push('      res = await _attempt(');
  apiLines.push('          method, path, body, headers, auth.session!.accessToken);');
  apiLines.push('    }');
  apiLines.push('    return res;');
  apiLines.push('  }');
  apiLines.push('');
  apiLines.push('  Future<ApiResponse> _attempt(');
  apiLines.push('    String method,');
  apiLines.push('    String path,');
  apiLines.push('    Map<String, dynamic>? body,');
  apiLines.push('    Map<String, String> headers,');
  apiLines.push('    String token,');
  apiLines.push('  ) async {');
  apiLines.push('    final http = _http ??= _clientFactory();');
  apiLines.push('    HttpClientRequest req;');
  apiLines.push('    try {');
  apiLines.push("      req = await http.openUrl(method, Uri.parse('${_api.baseUrl}$path'));");
  apiLines.push('    } on SocketException catch (e) {');
  apiLines.push('      throw TransportException(');
  apiLines.push("          'cannot reach API at ${_api.baseUrl}: ${e.message}');");
  apiLines.push('    }');
  apiLines.push('    req.headers.set(HttpHeaders.contentTypeHeader, ContentType.json.value);');
  apiLines.push("    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');");
  apiLines.push('    headers.forEach(req.headers.set);');
  apiLines.push('    if (body != null) req.write(jsonEncode(body));');
  apiLines.push('    HttpClientResponse res;');
  apiLines.push('    try {');
  apiLines.push('      res = await req.close().timeout(_api.requestTimeout);');
  apiLines.push('    } on SocketException catch (e) {');
  apiLines.push("      throw TransportException('API request to $path failed: ${e.message}');");
  apiLines.push('    } on TimeoutException {');
  apiLines.push("      throw TransportException('API request to $path timed out');");
  apiLines.push('    } on HttpException catch (e) {');
  apiLines.push("      throw TransportException('API request to $path failed: ${e.message}');");
  apiLines.push('    }');
  apiLines.push('    final String text;');
  apiLines.push('    try {');
  apiLines.push('      text = await utf8.decodeStream(res);');
  apiLines.push('    } on FormatException catch (e) {');
  apiLines.push("      throw TransportException('failed reading API response: ${e.message}');");
  apiLines.push('    }');
  apiLines.push('    Map<String, dynamic> decoded;');
  apiLines.push('    try {');
  apiLines.push('      final raw = text.isEmpty ? null : jsonDecode(text);');
  apiLines.push('      decoded = raw is Map');
  apiLines.push('          ? Map<String, dynamic>.from(raw)');
  apiLines.push("          : <String, dynamic>{'data': raw};");
  apiLines.push('    } on FormatException {');
  apiLines.push('      decoded = <String, dynamic>{};');
  apiLines.push('    }');
  apiLines.push('    return ApiResponse(res.statusCode, decoded);');
  apiLines.push('  }');
  apiLines.push('');
  apiLines.push('  Future<void> dispose() async => _http?.close(force: true);');
}
apiLines.push('}');

const dartFile = [
  header,
  '/// Typed Dart client for the RepSense API — see `GeneratedApi`.',
  'library;',
  '',
  imports.join('\n'),
  '',
  helpers.join('\n\n'),
  '',
  apiLines.join('\n'),
  '',
  classSrc.join('\n\n'),
  '',
].join('\n');

const readme = [
  '# Generated Dart client',
  '`generated_api.dart` is generated from `openapi/openapi.json` — do not edit.',
  'Regenerate: `pnpm openapi` then `node tools/gen-dart-client.mjs` (repo root).',
  '',
].join('\n');

mkdirSync(outDir, { recursive: true });
const dartOut = join(outDir, 'generated_api.dart');
writeFileSync(dartOut, dartFile);
writeFileSync(join(outDir, 'README.md'), readme);

// Best-effort canonical formatting; skipped silently when the Dart SDK is
// not on PATH (the emitted code is already lint-clean without it).
try {
  execSync(`dart format "${dartOut}"`, { stdio: 'ignore' });
} catch {
  /* dart not installed — emit unformatted */
}

const typed = endpoints.filter((e) => e.ret.kind !== 'raw').length;
console.log(`wrote ${dartOut}`);
console.log(`wrote ${join(outDir, 'README.md')}`);
console.log(
  `${endpoints.length} endpoints (${typed} typed, ${endpoints.length - typed} Map fallback), ` +
    `${classSrc.length} DTO classes`,
);
