"""Print designs for the mobile app, so it can print with no connection.

Sends the site's own print formats, letterheads and the few lookups they use.
Read only. The phone keeps the answer and asks again with its version.
"""
import hashlib
import json
import re

import frappe

from red_app.field_operations import SITE

# The statement and the stock report have a server file of their own; any
# other table in the app is drawn with the first of these designs.
REPORTS = ("كشف حساب العميل", "Stock Ledger")
CACHE_KEY = "red_app:mobile_print_bundle"
IMAGE = re.compile(r"data:image/[a-z+.-]+;base64,[A-Za-z0-9+/=]{200,}")


@frappe.whitelist()
def site_features():
    return {"field_operations": frappe.local.site == SITE}


@frappe.whitelist()
def get_print_bundle(version=None):
    bundle = frappe.cache.get_value(CACHE_KEY)
    if not bundle:
        bundle = _build()
        frappe.cache.set_value(CACHE_KEY, bundle, expires_in_sec=300)
    # Differs per user, so it is neither cached nor part of the shared version.
    company = frappe.defaults.get_user_default("Company") or ""
    current = _hash(bundle["version"] + company)
    if version == current:
        return {"changed": False, "version": current}
    return dict(bundle, changed=True, version=current, default_company=company)


def _hash(text):
    return hashlib.sha256(text.encode()).hexdigest()[:16]


def share_images(text, assets):
    """Each embedded image once, however many templates carry it."""
    def keep(match):
        key = _hash(match.group(0))
        assets[key] = match.group(0)
        return f"@@asset:{key}@@"
    return IMAGE.sub(keep, text or "")


def _build():
    assets, documents, reports = {}, {}, {}
    formats = frappe.get_all(
        "Print Format",
        filters={"disabled": 0, "print_format_type": "Jinja", "custom_format": 1},
        fields=["name", "doc_type", "report", "html", "css"],
        order_by="name",
    )
    for row in formats:
        if not row.html:
            continue
        design = {"html": share_images(row.html, assets), "css": share_images(row.css, assets)}
        if row.report in REPORTS:
            reports[row.report] = design
        elif row.doc_type and frappe.get_meta(row.doc_type).default_print_format == row.name:
            documents[row.doc_type] = design

    used = "".join(d["html"] for d in [*documents.values(), *reports.values()])
    default_head, heads = "", {}
    for row in frappe.get_all(
        "Letter Head", filters={"disabled": 0},
        fields=["name", "is_default", "content", "footer"], order_by="name",
    ):
        if row.is_default:
            default_head = row.name
        if row.is_default or row.name in used:
            heads[row.name] = {"content": share_images(row.content, assets),
                               "footer": share_images(row.footer, assets)}

    bundle = {
        "documents": documents,
        "reports": reports,
        "letter_heads": heads,
        "default_letter_head": default_head,
        "companies": {c.name: {"tax_id": c.tax_id, "phone_no": c.phone_no, "email": c.email}
                      for c in frappe.get_all("Company", fields=["name", "tax_id", "phone_no", "email"])},
        "currency_symbols": {c.name: c.symbol for c in frappe.get_all(
            "Currency", filters={"enabled": 1}, fields=["name", "symbol"]) if c.symbol},
        "translations": _translations(),
        "assets": assets,
    }
    bundle["version"] = _hash(json.dumps(bundle, sort_keys=True, ensure_ascii=False, default=str))
    return bundle


def _translations():
    words = set(frappe.get_all("UOM", pluck="name")) | {
        "Sales Invoice", "Sales Order", "Payment Entry", "Journal Entry", "Delivery Note",
        "Purchase Invoice", "Purchase Receipt", "Stock Entry", "Stock Reconciliation",
        "Material Request",
    }
    arabic = {word: frappe._(word, lang="ar") for word in words}
    return {word: text for word, text in arabic.items() if text and text != word}
