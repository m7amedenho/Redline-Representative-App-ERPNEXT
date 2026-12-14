# Overdue Sales Invoice notification

Install on the ERPNext site, from the bench directory. Copy the JSON file to a path readable by the bench user and open the site's console.

```sh
bench --site nahda.alexasfor.com console
```

```python
import json
from pathlib import Path
import frappe

config = json.loads(Path("/absolute/path/overdue_sales_invoice_notification.json").read_text(encoding="utf-8"))
if not frappe.db.exists("Notification", config["name"]):
    meta = frappe.get_meta("Notification")
    config = {key: value for key, value in config.items() if key in {"name", "doctype"} or meta.has_field(key)}
    frappe.get_doc(config).insert()
    frappe.db.commit()
```

The rule runs with Frappe's daily scheduler one day after the due date on submitted, unpaid sales invoices that aren't returns. It targets the invoice owner and its assignees. The result is a Notification Log entry and appears in the app bell. Phone push while the app is closed requires verification of the server's FCM integration.

To edit the rule, open **Notification** in ERPNext and select **Redline - Overdue Sales Invoice**. Edit **Subject** for the app bell. For the Frappe system message, edit **Notification Title** and **Notification Message** where those fields are present. Use **Get Alerts for Today** to preview matching records on a test site.
