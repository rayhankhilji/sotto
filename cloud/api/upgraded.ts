// Landing page after Stripe Checkout / the billing portal. Hands the license back to the app.
import { store } from "../lib/core.ts";

const page = (title: string, body: string, cta?: { href: string; label: string }) => `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${title} · Sotto</title>
<link href="https://fonts.googleapis.com/css2?family=Instrument+Serif:ital@0;1&display=swap" rel="stylesheet">
<style>
  :root { --forest:#0E2F26; --cream:#F8F6EE; --lavender:#DCCBFF; --orange:#FF5B3D; }
  * { box-sizing:border-box } body { margin:0; min-height:100vh; display:grid; place-items:center; background:var(--cream);
    color:var(--forest); font:16px/1.5 -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; padding:16px }
  main { max-width:460px; width:100%; text-align:center }
  h1 { font:400 52px/1.05 "Instrument Serif", serif; margin:24px 0 12px; letter-spacing:-0.5px }
  p { color:#4C6159; margin:0 0 24px }
  .mark { width:72px; height:72px; border-radius:20px; background:var(--forest); display:inline-grid; place-items:center; position:relative }
  .mark span { width:6px; border-radius:3px; background:var(--lavender); display:inline-block; margin:0 2px; animation:b 1.2s ease-in-out infinite }
  .mark span:nth-child(2){animation-delay:.15s} .mark span:nth-child(3){animation-delay:.3s}
  @keyframes b { 0%,100%{height:14px} 50%{height:34px} }
  .key { font:600 17px ui-monospace, SFMono-Regular, monospace; letter-spacing:1px; background:#fff; border:1px solid #E6E1D3;
    border-radius:14px; padding:14px; margin:0 0 20px; user-select:all }
  a.btn { display:inline-block; background:var(--forest); color:var(--cream); text-decoration:none; padding:14px 28px;
    border-radius:999px; font-weight:600 }
  small { display:block; margin-top:18px; color:#8A9A93 }
</style></head><body><main>
<div class="mark"><div><span></span><span></span><span></span></div></div>
<h1>${title}</h1>${body}${cta ? `<a class="btn" href="${cta.href}">${cta.label}</a>` : ""}
</main></body></html>`;

export async function GET(req: Request) {
  const url = new URL(req.url);
  const html = (s: string) => new Response(s, { headers: { "content-type": "text/html; charset=utf-8" } });

  if (url.searchParams.get("canceled")) {
    return html(page("No worries.", "<p>Nothing was charged. Sotto keeps working with your free cloud words and on-device mode.</p>",
      { href: "sotto://upgraded", label: "Back to Sotto" }));
  }
  if (url.searchParams.get("portal")) {
    return html(page("All set.", "<p>Your billing changes are saved.</p>", { href: "sotto://upgraded", label: "Back to Sotto" }));
  }
  const sessionId = url.searchParams.get("session_id") ?? "";
  // The webhook may land a moment after the redirect; poll briefly.
  let key: string | null = null;
  for (let i = 0; i < 8 && !key; i++) {
    key = await store().get<string>(`session:${sessionId}`);
    if (!key) await new Promise(r => setTimeout(r, 750));
  }
  if (!key) {
    return html(page("Almost there.", "<p>Your payment went through. Sotto will unlock Pro in a few seconds.</p>",
      { href: "sotto://upgraded", label: "Open Sotto" }));
  }
  return html(page("Welcome to Pro.",
    `<p>Unlimited cloud dictation and smart rewriting are on. Your license key activates Sotto on up to 3 Macs.</p><div class="key">${key}</div>`,
    { href: `sotto://activate?key=${encodeURIComponent(key)}`, label: "Open Sotto" }) +
    "");
}
