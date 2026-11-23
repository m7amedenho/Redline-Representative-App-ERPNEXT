# Mobile Reliability and Visits Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Preserve order terms in invoices and make visits, GPS, comments, and notifications reliable and manager-friendly.

**Architecture:** Keep ERPNext mapping/accounting APIs intact, normalize mobile-facing data in small Dart helpers, and enforce visit/notification truth on the red_app server. Deep-link routing is selected centrally by doctype/event context.

**Tech Stack:** Flutter/Dart, GoRouter, Firebase Messaging, Geolocator, Frappe/ERPNext 16, Python.

**Spec:** `docs/superpowers/specs/2026-11-23-mobile-reliability-and-visits-design.md`

## Global Constraints

- Do not implement collection inside Sales Invoice.
- Do not edit ERPNext or Frappe core.
- Do not weaken server-side permissions.
- Every behavior change starts with a failing automated test.

## Review Focus

- Partial Sales Order billing must preserve terms without copying stale paid amounts.
- Offline visit retry must not create duplicates.
- Region managers must see only their hierarchy, never all-company data by client bypass.
- Notification taps before router/session readiness must be queued and delivered once.
- Cached GPS must be rejected when too old or too inaccurate.

---

### Task 1: Preserve Sales Order commercial terms

**Files:**
- Modify: `lib/services/erp_service.dart`
- Modify: `lib/screens/sales_invoice_screen.dart`
- Test: `test/sales_invoice_source_terms_test.dart`

**Interfaces:**
- Produces: `ErpService.makeSalesInvoiceFromOrder` draft containing source terms and payment schedule.

- [ ] Write failing tests for `payment_terms_template`, `payment_schedule`, `tc_name`, and `terms` preservation.
- [ ] Run the targeted test and confirm the expected missing-field failures.
- [ ] Merge source Sales Order commercial-term fields into the mapped invoice draft.
- [ ] Run targeted tests and the full Flutter suite.

### Task 2: Make Customer Visit schema and creation consistent

**Files:**
- Modify: `C:/Users/m7ame/OneDrive/Desktop/REDLabs/red_app/red_app/red_app/doctype/customer_visit/customer_visit.json`
- Modify: `C:/Users/m7ame/OneDrive/Desktop/REDLabs/red_app/red_app/red_app/doctype/customer_visit/customer_visit.py`
- Modify: `lib/widgets/log_visit_prompt.dart`
- Modify: `lib/screens/customer_visits_screen.dart`
- Test: `C:/Users/m7ame/OneDrive/Desktop/REDLabs/red_app/red_app/red_app/doctype/customer_visit/test_customer_visit.py`
- Test: `test/customer_visits_test.dart`

**Interfaces:**
- Produces: authoritative `visit_type`, `receipt_number`, salesperson and reference fields.

- [ ] Write failing schema/validation tests for Sale, Collection, Activation, and Follow-up visits.
- [ ] Verify failures against the current stale schema.
- [ ] Add fields and idempotent reference validation inside red_app.
- [ ] Set Sales Invoice visits to `بيع` and Payment Entry visits to `تحصيل`.
- [ ] Run Frappe and Flutter visit tests.

### Task 3: Add manager visit visibility and filters

**Files:**
- Create: `C:/Users/m7ame/OneDrive/Desktop/REDLabs/red_app/red_app/mobile_visits.py`
- Modify: `C:/Users/m7ame/OneDrive/Desktop/REDLabs/red_app/red_app/hooks.py`
- Modify: `lib/screens/customer_visits_screen.dart`
- Test: `C:/Users/m7ame/OneDrive/Desktop/REDLabs/red_app/red_app/tests/test_mobile_visits.py`
- Test: `test/customer_visit_filters_test.dart`

**Interfaces:**
- Produces: whitelisted paginated visit query honoring salesperson hierarchy and filters.

- [ ] Write failing permission and filter tests for rep versus region manager.
- [ ] Implement server-authorized visit query.
- [ ] Display and filter by salesperson, type, customer, and date range.
- [ ] Run targeted and full suites.

### Task 4: Bound and stabilize GPS capture

**Files:**
- Create: `lib/services/location_capture_service.dart`
- Modify: visit, invoice, order, and customer-registration location callers.
- Test: `test/location_capture_service_test.dart`

**Interfaces:**
- Produces: `LocationCaptureResult` with position, source, age, accuracy, or actionable failure.

- [ ] Write failing tests for fresh success, timeout fallback, stale rejection, and denied permission.
- [ ] Implement one shared bounded capture service.
- [ ] Replace duplicated direct `Geolocator.getCurrentPosition` calls.
- [ ] Run targeted and full Flutter suites.

### Task 5: Resolve comment author names

**Files:**
- Modify: `lib/screens/document_detail_screen.dart`
- Test: `test/comment_author_display_test.dart`

**Interfaces:**
- Produces: stable author display label with full-name and email fallbacks.

- [ ] Write a failing test reproducing blank/underscore author output.
- [ ] Batch-resolve comment authors and normalize blank placeholders.
- [ ] Run targeted and full tests.

### Task 6: Improve notification copy and actor attribution

**Files:**
- Modify: `C:/Users/m7ame/OneDrive/Desktop/REDLabs/red_app/red_app/mobile_notifications.py`
- Test: `C:/Users/m7ame/OneDrive/Desktop/REDLabs/red_app/red_app/tests/test_mobile_notifications.py`

**Interfaces:**
- Produces: deterministic Arabic subject/body with actor name and workflow role.

- [ ] Write failing tests for rejection/approval subjects and spacing.
- [ ] Resolve actor from `modified_by` and map workflow roles to Arabic labels.
- [ ] Generate document-specific copy without concatenated words.
- [ ] Run red_app tests.

### Task 7: Make push startup non-blocking and deep links correct

**Files:**
- Modify: `lib/services/push_notification_service.dart`
- Modify: `lib/main.dart`
- Modify: `lib/screens/notifications_screen.dart`
- Test: `test/notification_routing_test.dart`
- Test: `test/push_registration_test.dart`

**Interfaces:**
- Produces: central notification route resolver and bounded registration pipeline.

- [ ] Write failing tests for Material Request/Stock Entry route overrides and timeout behavior.
- [ ] Install listeners before token/network work and add bounded retry.
- [ ] Route shipment-related notifications to `/material-request`.
- [ ] Run targeted and full Flutter suites.

### Task 8: Integration and deployment verification

**Files:**
- Modify: app changelog/documentation as applicable.

- [ ] Run `flutter analyze` and the full Flutter tests.
- [ ] Run the full red_app test suite and record any pre-existing failures.
- [ ] Migrate/build/clear cache on a scoped site only after backups and local success.
- [ ] Verify one order conversion, one visit per type, manager filters, comment author, rejection notification, and shipment deep link.
- [ ] Commit mobile and red_app changes separately with evidence in the handoff.
