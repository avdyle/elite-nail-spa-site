# Elite Nail & Spa, Annapolis: website preview

A single-page preview of the client website, with an owner view tab, a booking preview and a Careers screen. Bookings and the owner view are live: they use the Supabase project `elite-nail-spa`.

Live preview: https://avdyle.github.io/elite-nail-spa-site/

## Files
- `phone.html` shows the site inside an iPhone frame, with the Dynamic Island area simulated. Live: https://avdyle.github.io/elite-nail-spa-site/phone.html (locally, open `phone.html` next to `index.html`). On a real phone it skips the frame.
- `index.html` is the whole site: styles, markup and scripts in one file.
- `photos/hero.jpg` is the photo behind the headline.
- `photos/instagram/ig-01.jpg` to `ig-12.jpg` are the gallery photos, in slide order. To add or remove one, change the number in the loop that builds `srcs` in the gallery script (search `photos/instagram/ig-`).

## Work on it later
1. `git clone https://github.com/avdyle/elite-nail-spa-site`
2. Open `index.html` in a browser to see changes.
3. Commit and push to `main`. GitHub Pages republishes in a minute or two. Add `?v=2` (change the number) to the address to skip a cached copy.

## Still placeholder or not real
- Services and prices are the salon's real menu (Dec 2026). Appointment lengths are only known for pedicures; the rest (`d` in the `SERVICES` list) are estimates used to block out booking time.
- Technicians (Jennifer, Vincent, Dy, Lisa, Ann, Amanda) are set in the `techs` list in `index.html`. Time off and "no longer working" in the owner view reset on reload until a database is connected.
- Booking requests are saved in Supabase through the `request_booking` function and show up in the owner view after Staff login. `supabase/migrations/` holds the SQL (apply new files in order).
- Visitors can only call `request_booking` and `booking_availability`; they cannot read or write tables. Bookings before 2027-01-01 are blocked on purpose (`BOOKMIN` in `index.html` and the date floor in the SQL).
- The booking and job application forms only show a preview message. Connecting them to a real service is still to do.
- The booking month list is fixed to 2027 (search `new Date(2027`).
- Overview and review excerpts came from a Nearie listing. Confirm them with the owner before launch.
- The owner back end is hidden from visitors. Open the site with `#owner` on the end of the address to see it.

- Owner calendar: drag a booking to move it (week view changes day/time, "By technician" view also changes technician). Click a booking to edit name, phone, notes, services, length, technician and status, or delete it. Double-click an empty spot to add one. Notes are shown on the calendar blocks and in the list under the calendar.
- Customers can leave an optional note on the booking form. Run migrations in `supabase/migrations/` in order.

## What the owner can edit without code
Everything below is edited in the Owner back end after Staff login and is stored in Supabase (migration `20261223040000_owner_settings.sql`):
- **Services tab:** add, edit, hide, reorder or delete services (name, category, price, price label, length, description). New categories appear on the website automatically.
- **Site & hours tab:** business name, phone, email, address, homepage headline and text, about text, opening hours for each weekday, closed dates (holidays), the date booking opens, and how many days ahead customers can book.
- **Technicians tab:** add, rename, block off, or mark technicians as no longer working.
- **Calendar and Bookings:** drag to move, edit everything about a booking, add or delete bookings.
The public site and the booking functions read the same tables, so a change applies to both. Photos are still files in `photos/` (editing them from the dashboard needs Supabase Storage, a possible next step).
