"""The way of a document through its approvals: who moved it on, and who has it now."""
import base64
import io
import json

import frappe

DRAFT = "مسودة"
CORRECTION = "مطلوب تعديل"
NOBODY = ("Administrator", "Guest")


def read_moves(versions):
    """[(user, time, data)], oldest first, as [{from, to, user, at}]."""
    moves = []
    for user, at, data in versions:
        try:
            changed = json.loads(data).get("changed") or []
        except (TypeError, ValueError):
            continue
        for row in changed:
            if row[0] == "workflow_state" and row[1] and row[2]:
                moves.append({"from": row[1], "to": row[2], "user": user, "at": str(at)})
    return moves


def writer(owner, moves):
    """Who the document is for: customers brought in by an import belong to nobody, so then whoever sent it last."""
    if owner not in NOBODY:
        return owner
    for move in reversed(moves):
        if move["from"] in (DRAFT, CORRECTION) and move["to"] != CORRECTION and move["user"] not in NOBODY:
            return move["user"]
    return owner


def moves_of(doctype, name):
    return read_moves(frappe.get_all("Version",
        filters={"ref_doctype": doctype, "docname": str(name), "data": ["like", '%"workflow_state"%']},
        fields=["owner", "creation", "data"], order_by="creation asc", as_list=True))


def picture(user):
    """A small copy of somebody's picture, from the user or else the employee; None without one."""
    url = frappe.db.get_value("User", user, "user_image") or frappe.db.get_value("Employee", {"user_id": user}, "image")
    if not url or not url.startswith(("/files/", "/private/files/")):
        return None
    key = f"path-picture|{url}"
    kept = frappe.cache.get_value(key)
    if kept:
        return kept
    try:
        from PIL import Image, ImageOps

        file = frappe.get_doc("File", {"file_url": url})
        image = ImageOps.exif_transpose(Image.open(file.get_full_path())).convert("RGB")
        small = io.BytesIO()
        ImageOps.fit(image, (112, 112)).save(small, "JPEG", quality=80)
    except Exception:
        return None  # The letters of the name do.
    kept = base64.b64encode(small.getvalue()).decode()
    frappe.cache.set_value(key, kept, expires_in_sec=86400)
    return kept


def stages_ahead(states, stage, known):
    """The stages a document on its way may still reach, as the workflow lists them."""
    if stage in known:
        return [s for s in states[states.index(stage) + 1:] if s in known] if stage in states else []
    return [s for s in states if s in known] if stage in (DRAFT, CORRECTION) else []


@frappe.whitelist(methods=["GET", "POST"])
def path(doctype, name):
    from red_app.field_delivery import STAGES, _actors

    doc = frappe.get_doc(doctype, name)
    doc.check_permission("read")
    stage = doc.get("workflow_state")
    moves = moves_of(doctype, name)
    person = writer(doc.owner, moves)
    holders = []
    if stage in STAGES:
        holders = sorted(u for u in _actors(doc, stage, person) if u not in NOBODY)
    elif stage in (DRAFT, CORRECTION):
        holders = [person]
    ahead = {}
    workflow = frappe.db.get_value("Workflow", {"document_type": doctype, "is_active": 1}, "name")
    if workflow:
        states = [row.state for row in frappe.get_cached_doc("Workflow", workflow).states]
        for later in stages_ahead(states, stage, STAGES):
            ahead[later] = sorted(u for u in _actors(doc, later, person) if u not in NOBODY)[:3]
    people = dict.fromkeys([m["user"] for m in moves] + holders[:3] + [u for users in ahead.values() for u in users])
    pictures = {frappe.utils.get_fullname(u): picture(u) for u in people}
    return {
        "moves": [{"from": m["from"], "to": m["to"], "by": frappe.utils.get_fullname(m["user"]), "at": m["at"]} for m in moves],
        "holders": [frappe.utils.get_fullname(u) for u in holders[:3]],
        "ahead": {later: [frappe.utils.get_fullname(u) for u in users] for later, users in ahead.items()},
        "pictures": {name: data for name, data in pictures.items() if data},
    }
