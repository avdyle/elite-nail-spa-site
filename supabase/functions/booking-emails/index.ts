// Sends whatever is waiting in the email queue. Takes no input, so a stray call can only send
// emails that were already due. Needs the RESEND_API_KEY secret; until it is set, nothing is taken.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { render } from "./render.ts";

Deno.serve(async () => {
  const key = Deno.env.get("RESEND_API_KEY");
  if (!key) return Response.json({ configured: false });
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const { data, error } = await db.rpc("email_claim", { p_max: 20 });
  if (error) { console.error("claim failed", error.message); return Response.json({ ok: false }, { status: 500 }); }
  for (const q of data ?? []) {
    let ok = false, note = "";
    try {
      const mail = render(q);
      if (!mail.to?.length) { ok = true; }
      else {
        const r = await fetch("https://api.resend.com/emails", {
          method: "POST",
          headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json", "Idempotency-Key": q.id },
          body: JSON.stringify(mail),
        });
        ok = r.ok;
        if (!ok) note = `${r.status} ${(await r.text()).slice(0, 200)}`;
      }
    } catch (e) { note = String(e).slice(0, 200); }
    if (!ok) console.error("send failed", q.kind, note);
    await db.rpc("email_done", { p_id: q.id, p_ok: ok, p_note: note });
    await new Promise((r) => setTimeout(r, 250)); // stay under Resend's rate limit
  }
  return Response.json({ ok: true });
});
