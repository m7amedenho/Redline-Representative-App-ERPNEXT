frappe.ui.form.on("Staff Order", {
	setup(frm) {
		frm.set_query("user", "recipients", () => ({ query: "red_app.staff_orders.people_query" }));
	},
	refresh(frm) {
		const mine = (frm.doc.recipients || []).find((r) => r.user === frappe.session.user);
		if (!frm.is_new() && mine && mine.last_sent && mine.status !== "تمت المشاهدة") {
			frappe.xcall("red_app.staff_orders.seen", { name: frm.doc.name }).then(() => frm.reload_doc());
		}
		if (!frm.perm[0]?.write) return;
		const button = frm.fields_dict.recipients.grid.add_custom_button("جلب المستخدمين", () =>
			frm.trigger("get_people")
		);
		button.removeClass("btn-default btn-secondary").addClass("btn-primary");
		if (!frm.is_new()) {
			frm.add_custom_button(frm.doc.enabled ? "إيقاف الأمر" : "تشغيل الأمر", () => {
				frm.set_value("enabled", frm.doc.enabled ? 0 : 1).then(() => frm.save());
			});
		}
	},
	get_people(frm) {
		frappe.xcall("red_app.staff_orders.people").then((people) => {
			// The form starts with one empty row.
			const rows = (frm.doc.recipients || []).filter((r) => r.user);
			frm.doc.recipients = rows;
			const added = people.filter((p) => !rows.some((r) => r.user === p.user));
			added.forEach((p) => frm.add_child("recipients", { user: p.user, full_name: p.label }));
			rows.forEach((r, i) => (r.idx = i + 1));
			frm.refresh_field("recipients");
			if (added.length) frm.dirty();
			frappe.show_alert({
				message: added.length
					? `تمت إضافة ${added.length} من المستخدمين، ويمكنك حذف من لا ترغب في إرسال الأمر إليه`
					: "جميع المستخدمين مضافون بالفعل",
				indicator: added.length ? "green" : "blue",
			});
		});
	},
});
