/**
 * Confirms every lexicon source: fetches it, requires HTTP 200 after redirects, and requires the page
 * to mention the term (or one of its words). Network access; run by hand, not in the test suite.
 *   bun run lexicons:verify [field ...]
 */
import { join } from "node:path";
import { loadLexicons } from "../src/load.ts";
import { fold } from "../src/text.ts";

const dir = join(import.meta.dir, "../../../lexicons");
const only = new Set(process.argv.slice(2));
const lexicons = (await loadLexicons(dir)).filter((l) => only.size === 0 || only.has(l.field));

const pageCache = new Map<string, Promise<{ status: number; body: string }>>();
function fetchPage(url: string) {
  let p = pageCache.get(url);
  if (!p) {
    p = fetch(url, {
      redirect: "follow",
      headers: { "user-agent": "Mozilla/5.0 (lexicon source check)", accept: "text/html,*/*" },
      signal: AbortSignal.timeout(20000),
    })
      .then(async (r) => ({ status: r.status, body: fold(await r.text()) }))
      .catch((err: Error) => ({ status: 0, body: err.message }));
    pageCache.set(url, p);
  }
  return p;
}

const words = (s: string) =>
  fold(s)
    .split(" ")
    .filter((w) => w.length > 3);
let failures = 0;
const jobs = lexicons.flatMap((lex) =>
  lex.entries.flatMap((e) =>
    e.sources.map((url) => async () => {
      const { status, body } = await fetchPage(url);
      const mentions =
        [e.term, ...e.aliases].some((t) => body.includes(fold(t))) ||
        words(e.term).some((w) => body.includes(w));
      if (status !== 200 || !mentions) {
        failures++;
        console.log(`FAIL ${e.id} ${url} status=${status} mentions=${mentions}`);
      }
    }),
  ),
);
// Six at a time: polite to the hosts.
for (let i = 0; i < jobs.length; i += 6) await Promise.all(jobs.slice(i, i + 6).map((job) => job()));
console.log(
  failures === 0 ? `ok: ${jobs.length} sources confirmed` : `${failures} of ${jobs.length} sources failed`,
);
process.exit(failures === 0 ? 0 : 1);
