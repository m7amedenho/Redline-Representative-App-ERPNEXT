# Mobile Reliability and Visits Design

## Scope

Exclude collection-on-invoice completely. Improve Sales Order to Sales Invoice
mapping, customer visits, GPS reliability, comments, workflow notifications,
and Material Request notification navigation.

## Decisions

- Preserve ERPNext's standard Sales Order mapper, then explicitly merge the
  source order's `payment_terms_template`, `payment_schedule`, `tc_name`, and
  `terms` into the returned draft. ERPNext 16 intentionally excludes
  `payment_terms_template` in `make_sales_invoice`, so the mobile client must
  preserve the source commercial terms itself.
- A visit linked to Sales Invoice is `بيع`; a visit linked to Payment Entry is
  `تحصيل`; a manually entered visit can be `تنشيط`, `متابعة`, `بيع`, or
  `تحصيل`.
- `Customer Visit` is the source of truth. Its standard app schema must contain
  visit type, receipt number, reference fields, salesperson, territory,
  location, and immutable audit ownership. Do not depend on site-only custom
  fields.
- Region managers see the visits permitted by server-side hierarchy rules.
  The client displays salesperson/type/reference and offers filters, but never
  broadens permissions locally.
- GPS acquisition uses a bounded fresh-position request, then a recent cached
  position fallback with an explicit accuracy/age indication. A visit must not
  spin forever. If neither is available, show a deterministic actionable error.
- Push registration is non-blocking and installs tap/message listeners before
  network token registration. Firebase/token/server calls have timeouts and a
  retry path.
- Comment authors are resolved server-side or through a batched User lookup;
  raw/blank identifiers are never displayed as `___`.
- Workflow notification copy is constructed from document label, transition
  result, actor full name, and actor's workflow role. All spacing is explicit.
- Material Request and in-transit Stock Entry notifications route to
  `/material-request` (the "شحنات في طريقي" experience), not generic document
  detail. Other doctypes retain generic detail navigation.

## Non-goals

- No amount-collected field or automatic Payment Entry in Sales Invoice.
- No ERPNext/Frappe core edits.
- No permission bypass in the mobile client.

## Verification

- Flutter unit/widget tests for source-term merging, visit presentation and
  filters, author labels, notification copy/deep links, GPS fallback, and push
  initialization timeouts.
- Frappe tests for Customer Visit validation/permissions and workflow message
  construction.
- Static analysis plus targeted integration checks against `nahda` after local
  tests pass.
