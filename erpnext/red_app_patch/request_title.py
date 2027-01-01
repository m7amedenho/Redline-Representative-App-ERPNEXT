"""ERPNext writes the title of a goods request in the language of whoever saved it; here it is always Arabic."""

KINDS = {
    "Purchase": "طلب شراء",
    "Material Transfer": "طلب تحويل مواد",
    "Material Issue": "طلب صرف مواد",
    "Manufacture": "طلب تصنيع",
    "Subcontracting": "طلب تصنيع لدى الغير",
    "Customer Provided": "طلب مواد من العميل",
}


def title_of(kind, items):
    return f"{KINDS[kind]} لـ {'، '.join(i for i in items[:3] if i)}"[:140]


def write(doc, method=None):
    """Only a title nobody wrote: an empty one, or ERPNext's own in English."""
    if doc.get("title") and " Request for " not in doc.title:
        return
    items = [row.get("item_name") or row.get("item_code") for row in doc.get("items") or []]
    if doc.material_request_type in KINDS and any(items):
        doc.title = title_of(doc.material_request_type, items)
