// Testperiode: henter det gamle regneark "ønskebrønden Bolnuevo" (Ark1) og opdaterer Ønskebrønden i appen.
// Hver række deles op i opslag (parse.ts). Opslag fra regnearket har source='regneark' og en fast nøgle (år|andelsnr|tekst#nr),
// så de opdateres i stedet for at blive oprettet igen. Rækker, der er slettet i regnearket, fjernes. Opslag oprettet i appen røres ikke.
// Kun administrator og Drift med adgang til Ønskebrønden.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { parseRow } from "./parse.ts";

const SHEET = "https://docs.google.com/spreadsheets/d/1Svw_AzjOI5S9CPhdikOQ8S4QhdYWOHT_qZHaj9lSUs4/export?format=csv&gid=0";
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const J = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });

function csv(t: string): string[][] {
  const out: string[][] = []; let row: string[] = [], f = "", q = false;
  for (let i = 0; i < t.length; i++) {
    const c = t[i];
    if (q) { if (c === '"') { if (t[i + 1] === '"') { f += '"'; i++; } else q = false; } else f += c; }
    else if (c === '"') q = true;
    else if (c === ",") { row.push(f); f = ""; }
    else if (c === "\n") { row.push(f); out.push(row); row = []; f = ""; }
    else if (c !== "\r") f += c;
  }
  if (f || row.length) { row.push(f); out.push(row); }
  return out;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  const user = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: req.headers.get("Authorization") || "" } } });
  // Administrator eller Drift med adgang til Ønskebrønden (fx Susanne, Christian 1/12)
  const mg = await user.rpc("wish_manager");
  if (mg.data !== true) return J({ error: "Kun for administrator og Drift" }, 403);
  const r = await fetch(SHEET);
  if (!r.ok) return J({ error: "Regnearket kunne ikke hentes (" + r.status + ")" }, 502);
  const rows = csv(await r.text());
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  // Andelsnummer (fx 47) → andel og "105-047"; mail → navn fra andelshaverlisten
  const [an, ann, kon] = await Promise.all([
    sb.from("andele").select("id,lejlighed,nummer"), sb.from("andel_numre").select("andel_id,lejlighed,nummer"), sb.from("andel_kontakter").select("andel_id,navn,mail,tlf,sort").order("sort")]);
  const byNr: Record<string, { id: string; label: string }> = {};
  // Interne pladser (900 personale, 901 læseadgang, 999 test) har samme numre som rigtige andele og springes over
  const intern = (l: string) => ["900", "901", "999"].includes(l);
  (an.data || []).forEach((a) => { if (!intern(a.lejlighed)) byNr[a.nummer] = { id: a.id, label: a.lejlighed + "-" + a.nummer }; });
  (ann.data || []).forEach((a) => { if (!byNr[a.nummer] && !intern(a.lejlighed)) byNr[a.nummer] = { id: a.andel_id, label: a.lejlighed + "-" + a.nummer }; });
  const byId: Record<string, string> = {};
  (an.data || []).forEach((a) => { if (!intern(a.lejlighed)) byId[a.id] = a.lejlighed + "-" + a.nummer; });
  type K = { navn: string; mail: string | null; tlf: string | null };
  const byMail: Record<string, K> = {};
  const byAndel: Record<string, K[]> = {};
  // Mail → andel(e). Bruges når rækken mangler andelsnr.: står mailen på præcis én andel, er det den (v6, Christian 1/12: "det står ikke på alle")
  const andelsByMail: Record<string, Set<string>> = {};
  (kon.data || []).forEach((k) => {
    const c = { navn: k.navn, mail: k.mail, tlf: k.tlf };
    if (k.mail) byMail[k.mail.toLowerCase().trim()] = c;
    if (k.mail && byId[k.andel_id]) { const m = k.mail.toLowerCase().trim(); (andelsByMail[m] = andelsByMail[m] || new Set()).add(k.andel_id); }
    if (k.navn) (byAndel[k.andel_id] = byAndel[k.andel_id] || []).push(c);
  });
  // Hvem på andelen har skrevet rækken? 1) samme mail som i andelshaverlisten, 2) mailen indeholder en del af et navn på andelen
  // (fx "fam.bachn" → Finn Bach Nielsen). Findes ingen, bruges den første andelshaver på andelen (Christian 1/12: "hent tlf og email fra andelshaverlisten").
  const norm = (x: string) => x.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/æ/g, "ae").replace(/ø/g, "oe").replace(/å/g, "aa");
  const contactFor = (mail: string, andelId?: string): K | null => {
    if (mail && byMail[mail.toLowerCase()]) return byMail[mail.toLowerCase()];
    const list = andelId ? byAndel[andelId] || [] : [];
    if (mail && list.length) {
      const local = norm(mail.split("@")[0] + " " + (mail.split("@")[1] || "").split(".")[0]);
      const hit = list.filter((n) => norm(n.navn).split(/[\s-]+/).some((t) => t.length >= 4 && local.includes(t)));
      if (hit.length === 1) return hit[0];
    }
    return list[0] || null;
  };

  const hi = rows.findIndex((x) => /^andelsnr/i.test((x[0] || "").trim()));
  if (hi < 0) return J({ error: "Fandt ikke overskriftsrækken (andelsnr.) i regnearket" }, 422);
  let year = new Date().getFullYear(); const out: Record<string, unknown>[] = []; const review: string[] = [];
  for (const r0 of rows.slice(hi + 1)) {
    const c = [...r0, "", "", "", "", "", ""].slice(0, 6).map((x) => (x || "").trim());
    const [nr, b, cc, d, mail, tlf] = c;
    if (/^20\d\d$/.test(nr) && !b && !cc && !d) { year = +nr; continue; }
    const text = d || cc || b;
    if (!text) continue;
    const nrc = nr.replace(/\D/g, "");
    if (!nrc && !mail && !tlf) continue;   // række uden andelsnummer og kontakt
    let andel = nrc ? byNr[nrc.padStart(3, "0")] : undefined;
    let alt: string[] | null = null;   // flere mulige andele (Christian 1/12: vis "MAZ-013 eller MAZ-044 – spørg")
    if (!andel && !nrc && mail) {
      const set = andelsByMail[mail.toLowerCase().trim()];
      if (set && set.size === 1) { const id = [...set][0]; andel = { id, label: byId[id] }; }
      else if (set && set.size > 1) alt = [...set].map((id) => byId[id]).sort();
    }
    const rowKey = year + "|" + nrc + "|" + text.toLowerCase().replace(/\s+/g, " ");
    const k = contactFor(mail, andel?.id);
    parseRow(text, year).forEach((o, i) => {
      if (o.review) review.push(text);
      out.push({
        source: "regneark", sheet_key: rowKey + "#" + i, sheet_text: text, sheet_andelsnr: nrc || null, review: !!o.review, ah_alt: alt,
        created_by: null, andel_id: andel ? andel.id : null, andel_label: andel ? andel.label : (nrc ? "nr. " + nrc : null),
        // Mail og telefon kommer ALTID fra andelshaverlisten (Christian 1/12: "altid – fremover er det jo præcis det vi gør").
        // Regnearkets mail bruges kun til at finde personen; regnearkets værdier bruges kun, hvis personen ikke findes i listen.
        name: k?.navn || null, mail: k?.mail || mail || null, tlf: k?.tlf || tlf || null,
        kind: o.kind, year: o.year, week_from: o.week_from ?? null, week_to: o.week_to ?? null, apartments: o.apartments ?? null,
        points: o.points ?? null, swap_from: o.swap_from ?? null, swap_to: o.swap_to ?? null, swap_apt: o.swap_apt ?? null, note: o.note ?? null, apt: null,
        updated_at: new Date().toISOString(),
      });
    });
  }
  const before = await sb.from("wishes").select("sheet_key").eq("source", "regneark");
  const had = new Set((before.data || []).map((x) => x.sheet_key));
  const up = out.length ? await sb.from("wishes").upsert(out, { onConflict: "sheet_key" }) : { error: null };
  if (up.error) return J({ error: "Kunne ikke gemme: " + up.error.message }, 500);
  const keep = new Set(out.map((x) => x.sheet_key as string));
  const gone = [...had].filter((k) => !keep.has(k));
  if (gone.length) await sb.from("wishes").delete().in("sheet_key", gone);
  return J({ ok: true, opslag: out.length, nye: out.filter((x) => !had.has(x.sheet_key as string)).length, fjernet: gone.length, til_gennemsyn: [...new Set(review)] });
});
