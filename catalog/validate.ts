/**
 * A small JSON Schema (2020-12 subset) validator for the catalog, so the catalog needs no dependency.
 * Supports: $ref (local and to a sibling schema file), type, enum, const, pattern, minLength, minimum,
 * required, properties, additionalProperties: false, items, minItems, uniqueItems, oneOf. Any other
 * keyword is an error, so a typo in a schema cannot silently switch a check off.
 */

export type Schema = { [key: string]: unknown };
export type SchemaSet = Record<string, Schema>;

const ANNOTATIONS = new Set(["$schema", "$id", "title", "description", "$defs"]);
const KEYWORDS = new Set([
  "$ref",
  "type",
  "enum",
  "const",
  "pattern",
  "minLength",
  "minimum",
  "required",
  "properties",
  "additionalProperties",
  "items",
  "minItems",
  "uniqueItems",
  "oneOf",
]);

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function typeOf(v: unknown): string {
  if (v === null) return "null";
  if (Array.isArray(v)) return "array";
  if (typeof v === "number") return Number.isInteger(v) ? "integer" : "number";
  return typeof v;
}

function asSchema(v: unknown, at: string): Schema {
  if (!isRecord(v)) throw new Error(`schema at ${at} is not an object`);
  return v;
}

/** Resolves "file.json#/$defs/x" or "#/$defs/x" against the schema set; returns the schema and its file. */
function resolveRef(ref: string, file: string, set: SchemaSet): { schema: Schema; file: string } {
  const [target = "", pointer = ""] = ref.split("#");
  const targetFile = target === "" ? file : target;
  const root = set[targetFile];
  if (!root) throw new Error(`unknown schema file in $ref ${ref}`);
  let node: unknown = root;
  for (const part of pointer.split("/").filter(Boolean)) {
    node = isRecord(node) ? node[part] : undefined;
  }
  return { schema: asSchema(node, ref), file: targetFile };
}

/** Returns every violation as "path: message"; empty when the value conforms. */
export function validate(value: unknown, file: string, set: SchemaSet): string[] {
  const root = set[file];
  if (!root) throw new Error(`unknown schema ${file}`);
  const errors: string[] = [];
  check(value, root, file, set, "$", errors);
  return errors;
}

function check(v: unknown, s: Schema, file: string, set: SchemaSet, at: string, errors: string[]): void {
  for (const key of Object.keys(s)) {
    if (!KEYWORDS.has(key) && !ANNOTATIONS.has(key))
      throw new Error(`unsupported schema keyword "${key}" (${file})`);
  }
  if (typeof s.$ref === "string") {
    const r = resolveRef(s.$ref, file, set);
    check(v, r.schema, r.file, set, at, errors);
  }
  const t = typeOf(v);
  if (s.type !== undefined) {
    const allowed = Array.isArray(s.type) ? s.type : [s.type];
    const ok = allowed.some((a) => a === t || (a === "number" && t === "integer"));
    if (!ok) {
      errors.push(`${at}: expected ${allowed.join(" or ")}, got ${t}`);
      return;
    }
  }
  if (Array.isArray(s.enum) && !s.enum.some((e) => e === v)) {
    errors.push(`${at}: ${JSON.stringify(v)} is not one of ${JSON.stringify(s.enum)}`);
  }
  if ("const" in s && s.const !== v) errors.push(`${at}: expected ${JSON.stringify(s.const)}`);
  if (typeof v === "string") {
    if (typeof s.pattern === "string" && !new RegExp(s.pattern, "u").test(v)) {
      errors.push(`${at}: ${JSON.stringify(v)} does not match ${s.pattern}`);
    }
    if (typeof s.minLength === "number" && v.length < s.minLength)
      errors.push(`${at}: shorter than ${s.minLength}`);
  }
  if (typeof v === "number" && typeof s.minimum === "number" && v < s.minimum) {
    errors.push(`${at}: below ${s.minimum}`);
  }
  if (Array.isArray(v)) {
    if (typeof s.minItems === "number" && v.length < s.minItems)
      errors.push(`${at}: fewer than ${s.minItems} items`);
    if (s.uniqueItems === true) {
      const seen = new Set(v.map((x) => JSON.stringify(x)));
      if (seen.size !== v.length) errors.push(`${at}: items are not unique`);
    }
    if (s.items !== undefined) {
      const item = asSchema(s.items, `${file} items`);
      v.forEach((x, i) => {
        check(x, item, file, set, `${at}[${i}]`, errors);
      });
    }
  }
  if (isRecord(v)) {
    const props = isRecord(s.properties) ? s.properties : {};
    if (Array.isArray(s.required)) {
      for (const k of s.required)
        if (typeof k === "string" && !(k in v)) errors.push(`${at}: missing "${k}"`);
    }
    for (const [k, x] of Object.entries(v)) {
      const p = props[k];
      if (p !== undefined) check(x, asSchema(p, `${file} ${k}`), file, set, `${at}.${k}`, errors);
      else if (s.additionalProperties === false) errors.push(`${at}: unexpected property "${k}"`);
    }
  }
  if (Array.isArray(s.oneOf)) {
    const passing = s.oneOf.filter((option) => {
      const sub: string[] = [];
      check(v, asSchema(option, `${file} oneOf`), file, set, at, sub);
      return sub.length === 0;
    });
    if (passing.length !== 1)
      errors.push(`${at}: matches ${passing.length} of the oneOf options, expected 1`);
  }
}
