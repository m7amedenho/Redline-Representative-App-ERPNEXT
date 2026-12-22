frappe.query_reports["تقرير مصروفات المندوبين"] = {
	filters: [
		{
			fieldname: "period",
			label: "الفترة",
			fieldtype: "Select",
			options: ["الشهر الحالي", "الشهر السابق", "آخر 3 شهور", "السنة الحالية", "تاريخ محدد"],
			default: "الشهر الحالي",
		},
		{
			fieldname: "from_date",
			label: "من تاريخ",
			fieldtype: "Date",
			default: frappe.datetime.month_start(),
			depends_on: "eval:doc.period == 'تاريخ محدد'",
		},
		{
			fieldname: "to_date",
			label: "إلى تاريخ",
			fieldtype: "Date",
			default: frappe.datetime.month_end(),
			depends_on: "eval:doc.period == 'تاريخ محدد'",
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
