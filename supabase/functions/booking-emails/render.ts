// Turns one queued item into an email. No network or secrets here, so it is easy to preview.
export const SITE = "https://www.elitenailspaannapolis.com";
export const FROM = "bookings@elitenailspaannapolis.com";
const TZ = "America/New_York";
// deno-lint-ignore no-explicit-any
type Item = any;
const esc = (v: unknown) => String(v ?? "").replace(/[&<>"']/g, (c) => "&#" + c.charCodeAt(0) + ";");
const line = (v: unknown) => String(v ?? "").replace(/[\r\n]+/g, " ").trim();
// The name comes from a public form, so only a plain first name is repeated in customer emails.
const first = (n: string) => { const f = line(n).split(" ")[0]; return /^[\p{L}\p{M}'’-]{1,30}$/u.test(f) ? f : "there"; };
const day = (d: string) => new Date(d).toLocaleDateString("en-US", { timeZone: TZ, weekday: "long", month: "long", day: "numeric" });
const time = (d: string) => new Date(d).toLocaleTimeString("en-US", { timeZone: TZ, hour: "numeric", minute: "2-digit" });
const stamp = (d: string) => new Date(d).toISOString().replace(/[-:]|\.\d{3}/g, "");
const ics = (v: string) => line(v).replace(/([\\;,])/g, "\\$1");

export function render(q: Item) {
  const s = q.salon, when = `${day(q.starts_at)} at ${time(q.starts_at)}`, svc = (q.services ?? []).join(", ");
  const link = `${SITE}/cancel.html#${q.booking_id}.${q.token}`, where = `${s.addr1}, ${s.addr2}`, owner = q.kind.startsWith("owner");
  const hi = `Hi ${first(q.client)},`;
  const cancelLine = `Need to cancel? You can do it online up to ${s.cutoff} hours before.`;
  const K: Record<string, [string, string, string, boolean]> = {
    customer_received: [`We got your request for ${day(q.starts_at)}`, "Request received", `${hi} we got your request. It isn't confirmed yet. We'll email you as soon as it is.`, true],
    customer_confirmed: [`You're booked: ${when}`, "You're booked", `${hi} your appointment is confirmed. See you soon.`, true],
    customer_changed: [`Your appointment is now ${when}`, "Your appointment time changed", `${hi} your appointment has a new time. If it doesn't work for you, call us at ${s.phone}.`, true],
    customer_reminder: [`Reminder: ${when}`, "See you soon", `${hi} this is a reminder about your appointment.`, true],
    customer_cancelled: q.cancelled_by === "customer"
      ? [`Your appointment is cancelled`, "Appointment cancelled", `${hi} your appointment is cancelled. You can book again any time.`, false]
      : [`About your appointment on ${day(q.starts_at)}`, "We can't make this appointment", `${hi} we're sorry, we can't take this appointment. Please call us at ${s.phone} or pick another time online.`, false],
    owner_new: [`New booking: ${line(q.client)}, ${when}`, "New booking", q.staff ? "It's already on your calendar. You don't need to confirm it." : "It's already booked. Open the Needs a tech tab to choose who does it.", false],
    owner_cancelled: [`Cancelled by customer: ${line(q.client)}, ${when}`, "A customer cancelled", "That time is open again.", false],
  };
  const [subject, title, intro, canCancel] = K[q.kind];
  const rows: [string, string][] = [["When", when], ["Services", svc], ["With", q.staff ?? "First available technician"]];
  const code = String(q.booking_id).replace(/-/g, "").slice(0, 6).toUpperCase();
  if (owner) rows.unshift(["Client", line(q.client)]), rows.push(["Phone", q.phone ?? ""], ["Email", q.email ?? ""], ["Note", q.notes ?? ""]);
  else rows.push(["Where", where]);
  if (q.kind !== "customer_received") rows.push(["Code", code]);
  const shown = rows.filter((r) => r[1]);
  const g = `https://calendar.google.com/calendar/render?action=TEMPLATE&text=${encodeURIComponent(s.name)}&dates=${stamp(q.starts_at)}/${stamp(q.ends_at)}&location=${encodeURIComponent(where)}&details=${encodeURIComponent(svc)}`;
  const cal = ["customer_confirmed", "customer_changed"].includes(q.kind);
  const btn = (href: string, t: string) => `<a href="${esc(href)}" style="display:inline-block;background:#23262b;color:#ffffff;text-decoration:none;border-radius:99px;padding:12px 22px;font-weight:600">${t}</a>`;
  const main = owner ? btn(`${SITE}/#owner`, "Open bookings") : cal ? btn(g, "Add to Google Calendar") : q.kind === "customer_cancelled" ? btn(SITE, "Book again") : "";
  const html = `<!doctype html><html lang="en"><body style="margin:0;background:#f4f5f7;padding:24px 12px;font-family:-apple-system,'Segoe UI',Arial,sans-serif;color:#23262b;font-size:16px;line-height:1.55"><table role="presentation" width="100%" style="max-width:520px;margin:0 auto;background:#ffffff;border:1px solid #e3e5e9;border-top:3px solid #c2a15c;border-radius:14px"><tr><td style="padding:28px 26px"><div style="font-family:Georgia,serif;font-size:18px;letter-spacing:1px;margin-bottom:22px">${esc(s.name)}</div><h1 style="font-family:Georgia,serif;font-weight:400;font-size:26px;line-height:1.2;margin:0 0 10px">${title}</h1><p style="margin:0 0 18px">${esc(intro)}</p><table role="presentation" width="100%" style="border-collapse:collapse;margin-bottom:20px">${shown.map(([a, b]) => `<tr><td style="padding:9px 12px 9px 0;border-top:1px solid #e3e5e9;color:#636a74;width:78px;vertical-align:top">${a}</td><td style="padding:9px 0;border-top:1px solid #e3e5e9;font-weight:600">${esc(b)}</td></tr>`).join("")}</table>${main ? `<p style="margin:0 0 18px">${main}</p>` : ""}${canCancel ? `<p style="margin:0;color:#636a74;font-size:14px">${cancelLine} <a href="${esc(link)}" style="color:#7d5f24">Cancel my appointment</a></p>` : ""}</td></tr></table><p style="max-width:520px;margin:14px auto 0;text-align:center;color:#636a74;font-size:13px">${esc(where)} · ${esc(s.phone)}</p></body></html>`;
  const text = [title, "", intro, "", ...shown.map(([a, b]) => `${a}: ${b}`), "", owner ? `Open bookings: ${SITE}/#owner` : "", cal ? `Add to Google Calendar: ${g}` : "", canCancel ? `${cancelLine}\n${link}` : "", "", `${s.name}, ${where}, ${s.phone}`].join("\n").replace(/\n{3,}/g, "\n\n");
  const attachments = cal ? [{ filename: "appointment.ics", content: btoa(["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Elite Nail and Spa//Bookings//EN", "BEGIN:VEVENT", `UID:${q.booking_id}@elitenailspaannapolis.com`, `DTSTAMP:${stamp(new Date().toISOString())}`, `DTSTART:${stamp(q.starts_at)}`, `DTEND:${stamp(q.ends_at)}`, `SUMMARY:${ics(s.name)}`, `LOCATION:${ics(where)}`, `BEGIN:VALARM`, `ACTION:DISPLAY`, `DESCRIPTION:Appointment`, `TRIGGER:-PT2H`, `END:VALARM`, "END:VEVENT", "END:VCALENDAR", ""].join("\r\n").replace(/[^\x00-\x7F]/g, "")) }] : undefined;
  return { from: `${line(s.name).replace(/["<>]/g, "")} <${FROM}>`, to: owner ? q.alert_emails : [q.email], reply_to: owner ? (q.email || undefined) : (q.reply_to || undefined), subject, html, text, attachments };
}
