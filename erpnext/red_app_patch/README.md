# Field release · 16 December 2026

The two field modules live in the red_app Python package. integrate.py builds replacements from the archived pre-release source by filename. Inspect the generated diff against that baseline before applying it. Applying replacements twice can duplicate hooks. The Customer Visit controller belongs in red_app/doctype/customer_visit within the package. Keep core apps unchanged.

## Site prerequisites

- Verify unique indexes for Payment Entry.custom_mobile_receipt_key and custom_field_request_key on Sales Order, Sales Invoice, Material Request, Customer Visit and Customer.
- Check Notification Log.custom_field_pending (Check), custom_delivery_key and redline_delivery_v2. Verify that the three designated email accounts resolve uniquely.
- Check Vehicle.custom_sheet_driver, the unknown fuel option, employee assignments and vehicle permission hooks. Zero is a placeholder on new imports until the first verified reading.
- Confirm effective Customer Visit.visit_type options include زيارة, تحصيل, تنشيط, متابعة and بيع. Check create permission for the manager.
- Back up the site, verify module hashes and clear site cache. Coordinate reload of web and background workers on the shared bench. Verify HTTP access with a field account before distributing the APK.

## Acceptance on a test site

Run flutter analyze, flutter test and python -B -m unittest discover -s erpnext/red_app_patch. Then verify a migrated outstanding invoice, an installment and an out-of-territory customer. Submit a partial receipt, replay the same request key and reconcile one voucher and the remaining balance. Check manager orders go to accounts. Reject a request at region and verify no later recipient gets mail or push. Receive a transfer and verify the action clears. Check Desk denial and API access separately.

Keep the previous app and unsent queue intact. For rollback restore the previous red_app sources and hooks together and reload workers. Preserve identifiers on booked documents to prevent duplicate replay. Reconcile pending jobs before resuming sync.

