frappe.query_reports["تقرير مصروفات المندوبين"] = {
	filters: [
		{
			fieldname: "period",
			label: "الفترة",
			fieldtype: "Select",
			options: ["السنة الحالية", "الشهر الحالي", "الشهر السابق", "آخر 3 شهور", "تاريخ محدد"],
			default: "السنة الحالية",
			on_change(report) {
				const today = frappe.datetime.get_today();
				const month = (n) => frappe.datetime.add_months(today, n).slice(0, 8) + "01";
				const range = {
					"السنة الحالية": [today.slice(0, 5) + "01-01", today],
					"الشهر الحالي": [month(0), today],
					"الشهر السابق": [month(-1), frappe.datetime.add_days(month(0), -1)],
					"آخر 3 شهور": [month(-2), today],
				}[report.get_filter_value("period")];
				if (range) report.set_filter_value({ from_date: range[0], to_date: range[1] });
				else report.refresh();
			},
		},
		{
			fieldname: "from_date",
			label: "من تاريخ",
			fieldtype: "Date",
			reqd: 1,
			default: frappe.datetime.get_today().slice(0, 5) + "01-01",
		},
		{
			fieldname: "to_date",
			label: "إلى تاريخ",
			fieldtype: "Date",
			reqd: 1,
			default: frappe.datetime.get_today(),
		},
		{
			fieldname: "view",
			label: "طريقة العرض",
			fieldtype: "Select",
			options: ["تفصيلي", "إجمالي لكل مندوب", "إجمالي لكل منطقة", "إجمالي لكل نوع", "إجمالي لكل شهر"],
			default: "تفصيلي",
		},
		{
			fieldname: "employee",
			label: "المندوب",
			fieldtype: "MultiSelectList",
			get_data: (txt) => frappe.db.get_link_options("Employee", txt),
		},
		{
			fieldname: "region",
			label: "المنطقة",
			fieldtype: "MultiSelectList",
			get_data: (txt) => frappe.db.get_link_options("Sales Person", txt, { is_group: 1 }),
		},
		{
			fieldname: "expense_type",
			label: "نوع المصروف",
			fieldtype: "MultiSelectList",
			get_data: (txt) => frappe.db.get_link_options("Expense Claim Type", txt),
		},
		{
			fieldname: "with_vehicle",
			label: "يشمل مصروفات السيارة",
			fieldtype: "Check",
			default: 0,
		},
	],
	formatter(value, row, column, data, default_formatter) {
		if (data && (value === null || value === undefined || value === "")) return "";
		const text = default_formatter(value, row, column, data);
		return data && data.is_total ? `<b>${text}</b>` : text;
	},
};
