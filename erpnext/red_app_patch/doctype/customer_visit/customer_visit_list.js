// Copyright (c) 2026, Red Technology and contributors
// For license information, please see license.txt

// The map of customer visits: one day at a time, a colour for each rep, and the visits
// numbered in the order they were recorded. Other doctypes keep Frappe's own map.

(() => {
	const DOCTYPE = "Customer Visit";
	const CoreMap = frappe.views.MapView;
	if (!CoreMap || CoreMap.has_visit_map) return;

	const EGYPT = [26.8, 30.8];
	const LIMIT = 1000;
	const COLORS = [
		"#2563eb",
		"#dc2626",
		"#059669",
		"#d97706",
		"#7c3aed",
		"#0891b2",
		"#db2777",
		"#4d7c0f",
		"#9a3412",
		"#475569",
	];
	const NO_REP = "بدون مندوب";
	const esc = (value) => frappe.utils.escape_html(String(value ?? ""));

	const STYLE = `
		.visit-bar { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; padding: 10px 12px; }
		.visit-bar .visit-day { display: flex; align-items: center; gap: 4px; }
		.visit-bar input[type="date"] { width: 150px; }
		.visit-bar .visit-presets { display: flex; flex-wrap: wrap; gap: 4px; }
		.visit-bar .visit-presets .btn.active { background: var(--text-color) !important; color: var(--card-bg) !important; }
		.visit-bar .visit-summary { margin-inline-start: auto; color: var(--text-muted); font-size: var(--text-sm); }
		.visit-reps { display: flex; flex-wrap: wrap; gap: 6px; padding: 0 12px 10px; }
		.visit-reps:empty { display: none; }
		.visit-rep { display: inline-flex; align-items: center; gap: 6px; padding: 3px 10px; font-size: var(--text-sm);
			color: var(--text-color); background: var(--card-bg); border: 1px solid var(--border-color); border-radius: 999px; }
		.visit-rep i { width: 10px; height: 10px; border-radius: 50%; }
		.visit-rep span { color: var(--text-muted); }
		.visit-rep.active { border-color: var(--text-color); }
		.visit-rep.faded { opacity: 0.45; }
		.visit-map-box { position: relative; width: 100%; }
		.visit-map-box .map-view-container { min-height: 340px; }
		.visit-empty { position: absolute; top: 16px; left: 50%; transform: translateX(-50%); z-index: 2; max-width: 90%;
			padding: 12px 16px; text-align: center; color: var(--text-color); background: var(--card-bg);
			border: 1px solid var(--border-color); border-radius: 10px; box-shadow: var(--shadow-base); }
		.visit-empty .btn { margin-top: 8px; }
		.visit-pin { display: flex; align-items: center; justify-content: center; border: 2px solid #fff; border-radius: 50%;
			color: #fff; font-size: 12px; box-shadow: 0 1px 4px rgba(0, 0, 0, 0.45); }
		.visit-map-box .leaflet-popup-content-wrapper, .visit-map-box .leaflet-popup-tip { background: var(--card-bg); color: var(--text-color); }
		.visit-map-box .leaflet-popup-content { margin: 12px 14px; font-family: inherit; }
		.visit-card { min-width: 210px; font-size: 13px; line-height: 1.7; }
		.visit-card .visit-name { font-size: 14px; }
		.visit-card .visit-line { color: var(--text-muted); }
		.visit-card .visit-notes { margin-top: 6px; padding-top: 6px; border-top: 1px solid var(--border-color); white-space: pre-wrap; overflow-wrap: anywhere; }
		.visit-card .visit-links { display: flex; flex-wrap: wrap; gap: 12px; margin-top: 8px; }
		[data-theme="dark"] .visit-map-box .leaflet-tile-pane { filter: brightness(0.75); }
		@media (max-width: 576px) { .visit-bar .visit-summary { margin-inline-start: 0; width: 100%; } }
	`;

	class VisitMap extends CoreMap {
		setup_defaults() {
			this.period = "day";
			this.day = frappe.datetime.get_today();
			this.rep = null;
			this.rep_colors = {};
			const ready = super.setup_defaults();
			this.page_title = "خريطة زيارات العملاء";
			this.page_length = this.selected_page_count = LIMIT;
			return ready;
		}

		async set_fields() {
			await super.set_fields();
			[
				"customer",
				"customer_name",
				"sales_person",
				"territory",
				"visit_type",
				"visit_datetime",
				"receipt_number",
				"notes",
				"reference_doctype",
				"reference_name",
			].forEach((fieldname) => this._add_field(fieldname));
			// comes back as customer_customer_name
			this.link_field_title_fields.customer = "customer_name";
		}

		get_args() {
			const args = super.get_args();
			// A visit may be for more than one thing: "تجارب، تحصيل".
			args.filters = args.filters.map((f) =>
				f[1] === "visit_type" && f[2] === "=" ? [f[0], f[1], "like", `%${f[3]}%`] : f
			);
			args.filters = args.filters.concat(this.period_filters());
			args.order_by = "`tabCustomer Visit`.`visit_datetime` asc";
			return args;
		}

		period_filters() {
			const today = frappe.datetime.get_today();
			if (this.period === "day") {
				return [[DOCTYPE, "visit_datetime", "between", [this.day, this.day]]];
			}
			if (this.period === "week") {
				const from = frappe.datetime.add_days(today, -6);
				return [[DOCTYPE, "visit_datetime", "between", [from, today]]];
			}
			return [];
		}

		// the bar

		setup_view() {
			if (!document.getElementById("visit-map-style")) {
				$(`<style id="visit-map-style">`).text(STYLE).appendTo("head");
			}
			this.make_bar();
			return super.setup_view();
		}

		make_bar() {
			this.$bar = $(`
				<div class="visit-bar">
					<div class="visit-day">
						<button class="btn btn-default btn-sm" data-step="-1" title="اليوم السابق">${frappe.utils.icon(
							frappe.utils.is_rtl() ? "chevron-right" : "chevron-left",
							"sm"
						)}</button>
						<input type="date" class="form-control input-sm" aria-label="اليوم">
						<button class="btn btn-default btn-sm" data-step="1" title="اليوم التالي">${frappe.utils.icon(
							frappe.utils.is_rtl() ? "chevron-left" : "chevron-right",
							"sm"
						)}</button>
					</div>
					<div class="visit-presets">
						<button class="btn btn-default btn-sm" data-preset="today">اليوم</button>
						<button class="btn btn-default btn-sm" data-preset="yesterday">أمس</button>
						<button class="btn btn-default btn-sm" data-preset="week">آخر 7 أيام</button>
						<button class="btn btn-default btn-sm" data-preset="all">كل الزيارات</button>
					</div>
					<div class="visit-summary"></div>
				</div>
			`);
			this.$reps = $(`<div class="visit-reps"></div>`);
			this.$frappe_list.prepend(this.$bar, this.$reps);

			this.$bar.on("click", "[data-step]", (e) =>
				this.show_day(frappe.datetime.add_days(this.day, cint($(e.currentTarget).data("step"))))
			);
			this.$bar.on("change", "input", (e) => e.target.value && this.show_day(e.target.value));
			this.$bar.on("click", "[data-preset]", (e) => {
				const preset = $(e.currentTarget).data("preset");
				const today = frappe.datetime.get_today();
				if (preset === "today") this.show_day(today);
				else if (preset === "yesterday") this.show_day(frappe.datetime.add_days(today, -1));
				else this.show_period(preset);
			});
			this.$reps.on("click", "[data-rep]", (e) => {
				const rep = $(e.currentTarget).attr("data-rep");
				this.rep = this.rep === rep ? null : rep;
				this.render();
			});
			this.update_bar();
		}

		show_day(day) {
			this.day = day;
			this.show_period("day");
		}

		show_period(period) {
			this.period = period;
			this.start = 0;
			this.page_length = LIMIT;
			this.update_bar();
			return this.refresh();
		}

		update_bar() {
			const today = frappe.datetime.get_today();
			const is_day = this.period === "day";
			let active = this.period;
			if (is_day && this.day === today) active = "today";
			if (is_day && this.day === frappe.datetime.add_days(today, -1)) active = "yesterday";
			this.$bar.find("input").val(is_day ? this.day : "");
			this.$bar.find("[data-step]").prop("disabled", !is_day);
			this.$bar.find("[data-preset]").each((_, el) => {
				$(el).toggleClass("active", $(el).data("preset") === active);
			});
		}

		// the map

		setup_map() {
			super.setup_map();
			this.$result
				.find(".map-view-container")
				.wrap(`<div class="visit-map-box"></div>`)
				.before(`<div class="visit-empty" hidden></div>`);
			this.$empty = this.$result.find(".visit-empty");
			this.map.setView(EGYPT, 6);
		}

		bind_leaflet_layers_control() {
			L.control
				.layers({ "خريطة": this.streetLayer, "قمر صناعي": this.satelliteLayer })
				.addTo(this.map);
		}

		bind_leaflet_event_listeners() {
			this.bound_event_listeners = true;
		}

		// an empty day still shows the map
		toggle_result_area() {
			super.toggle_result_area();
			this.$result.parent(".result-container").show();
			this.$result.show();
			this.$no_result.hide();
			this.$paging_area.hide();
		}

		set_result_height() {
			this.$result.css("height", "").parent(".result-container").css("height", "");
			const $map = this.$result.find(".map-view-container");
			if (!$map.length || !$map.is(":visible")) return;
			const main = $(".main-section").get(0)?.getBoundingClientRect();
			const bottom = main ? Math.min(main.bottom, window.innerHeight) : window.innerHeight;
			// measured as if the page were scrolled to its top
			const top = $map.get(0).getBoundingClientRect().top + ($(".main-section").scrollTop() || 0);
			$map.css("height", `${Math.max(340, Math.floor(bottom - top - 12))}px`);
			this.map.invalidateSize();
			this.fit();
		}

		render_count() {}

		// realtime updates of the list draw here too
		render_list() {
			this.render();
		}

		render() {
			const visits = this.data
				.slice()
				.sort((a, b) => String(a.visit_datetime).localeCompare(String(b.visit_datetime)));
			const reps = {};
			const placed = [];
			for (const visit of visits) {
				const rep = visit.sales_person || NO_REP;
				reps[rep] = (reps[rep] || 0) + 1;
				this.rep_colors[rep] ||=
					COLORS[Object.keys(this.rep_colors).length % COLORS.length];
				const point = this.get_point(visit);
				if (point) placed.push({ visit, rep, point, number: reps[rep] });
			}
			if (this.rep && !reps[this.rep]) this.rep = null;

			this.render_reps(reps);
			this.render_summary(visits, placed);
			this.render_visits(placed.filter((row) => !this.rep || row.rep === this.rep));
			this.render_empty(visits, placed);
		}

		get_point(visit) {
			let features = [];
			try {
				features = JSON.parse(visit.location || "null")?.features || [];
			} catch {
				return null;
			}
			const point = features.find((f) => f.geometry?.type === "Point")?.geometry.coordinates;
			if (!point || !isFinite(point[0]) || !isFinite(point[1])) return null;
			return [point[1], point[0]];
		}

		render_reps(reps) {
			const names = Object.keys(reps).sort((a, b) => reps[b] - reps[a]);
			this.$reps.html(
				names
					.map((rep) => {
						const state = this.rep ? (this.rep === rep ? "active" : "faded") : "";
						return `<button class="visit-rep ${state}" data-rep="${esc(rep)}">
							<i style="background:${this.rep_colors[rep]}"></i>${esc(rep)}<span>${reps[rep]}</span>
						</button>`;
					})
					.join("")
			);
		}

		render_summary(visits, placed) {
			const parts = [`عدد الزيارات: ${visits.length}`];
			const missing = visits.length - placed.length;
			if (missing) parts.push(`بدون موقع: ${missing}`);
			if (visits.length >= LIMIT) parts.push(`المعروض أول ${LIMIT} زيارة فقط`);
			this.$bar.find(".visit-summary").text(parts.join(" · "));
		}

		render_visits(rows) {
			if (this.markerLayer) this.map.removeLayer(this.markerLayer);
			this.markerLayer = L.featureGroup().addTo(this.map);
			const one_day = this.period === "day";

			if (one_day) {
				const paths = {};
				rows.forEach((row) => (paths[row.rep] ||= []).push(row.point));
				Object.entries(paths).forEach(([rep, points]) => {
					if (points.length < 2) return;
					L.polyline(points, {
						color: this.rep_colors[rep],
						weight: 2,
						opacity: 0.7,
						dashArray: "5 6",
						interactive: false,
					}).addTo(this.markerLayer);
				});
			}

			const size = one_day ? 26 : 16;
			const same_place = {};
			rows.forEach((row) => {
				// visits to one place sit side by side instead of hiding each other
				const place = row.point.map((n) => n.toFixed(4)).join();
				const shift = (same_place[place] = (same_place[place] ?? -1) + 1) * (size - 4);
				L.marker(row.point, {
					title: this.customer_title(row.visit),
					icon: L.divIcon({
						className: "",
						html: `<div class="visit-pin" style="width:${size}px;height:${size}px;background:${
							this.rep_colors[row.rep]
						}">${one_day ? row.number : ""}</div>`,
						iconSize: [size, size],
						iconAnchor: [size / 2 - shift, size / 2],
						popupAnchor: [shift, -size / 2],
					}),
				})
					.bindPopup(this.get_card(row), { maxWidth: 300 })
					.addTo(this.markerLayer);
			});
			this.fit();
		}

		fit() {
			const bounds = this.markerLayer?.getBounds();
			if (bounds?.isValid()) this.map.fitBounds(bounds, { padding: [45, 45], maxZoom: 15 });
			else this.map.setView(EGYPT, 6);
		}

		customer_title(visit) {
			return visit.customer_customer_name || visit.customer_name || visit.customer || visit.name;
		}

		get_card({ visit, rep, point }) {
			const [date, time] = String(visit.visit_datetime || "").split(" ");
			const when = date
				? `${frappe.datetime.str_to_user(date)} - ${(time || "").slice(0, 5)}`
				: "";
			const line = (label, value) =>
				value ? `<div><span class="visit-line">${label}:</span> ${esc(value)}</div>` : "";
			const link = (doctype, name, label) =>
				`<a href="${frappe.utils.get_form_link(doctype, name)}">${label}</a>`;
			const linked = visit.reference_doctype && visit.reference_name;
			return `<div class="visit-card" dir="rtl">
				<div class="visit-name">${esc(this.customer_title(visit))}</div>
				${line("المندوب", rep)}
				${line("نوع الزيارة", visit.visit_type)}
				${line("الوقت", when)}
				${line("خط السير", visit.territory)}
				${line("رقم الإيصال", visit.receipt_number)}
				${visit.notes ? `<div class="visit-notes">${esc(visit.notes)}</div>` : ""}
				<div class="visit-links">
					${link(DOCTYPE, visit.name, "الزيارة")}
					${visit.customer ? link("Customer", visit.customer, "العميل") : ""}
					${linked ? link(visit.reference_doctype, visit.reference_name, "المستند") : ""}
					<a href="https://www.google.com/maps/dir/?api=1&destination=${point.join()}"
						target="_blank" rel="noopener noreferrer">الاتجاهات</a>
				</div>
			</div>`;
		}

		async render_empty(visits, placed) {
			this.$empty.prop("hidden", placed.length > 0);
			if (placed.length) return;
			if (visits.length) {
				this.$empty.text("الزيارات المسجلة هنا ليس لها موقع على الخريطة");
				return;
			}
			this.$empty.text("لا توجد زيارات في هذه الفترة");
			if (this.period !== "day") return;

			const day = this.day;
			// with the filters of the page, so the day it offers is never an empty one
			const filters = this.get_filters_for_args().concat([
				[DOCTYPE, "visit_datetime", "<", `${day} 00:00:00`],
			]);
			const last = await frappe.db.get_list(DOCTYPE, {
				filters,
				fields: ["visit_datetime"],
				order_by: "visit_datetime desc",
				limit: 1,
			});
			if (this.period !== "day" || this.day !== day || this.data.length || !last.length) return;
			const last_day = String(last[0].visit_datetime).split(" ")[0];
			$(`<div><button class="btn btn-default btn-sm"></button></div>`)
				.find("button")
				.text(`عرض آخر يوم فيه زيارات: ${frappe.datetime.str_to_user(last_day)}`)
				.on("click", () => this.show_day(last_day))
				.end()
				.appendTo(this.$empty);
		}
	}

	frappe.views.MapView = class MapView extends CoreMap {
		constructor(opts) {
			if (opts.doctype === DOCTYPE) return new VisitMap(opts);
			super(opts);
		}
	};
	frappe.views.MapView.has_visit_map = true;
})();
