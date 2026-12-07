package ch.paynesh.pos.printing;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Optional;

import org.springframework.jdbc.core.RowCallbackHandler;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

/** Printers, the categories they print, and where sent lines were routed. */
@Repository
public class PrinterRepository {

	private static final String COLUMNS = "id, name, address, device_id, prints_tickets, prints_receipts, active, "
			+ "connection, port, paper_width, usb_vendor_id, usb_product_id, usb_serial";

	private static final String P_COLUMNS = "p.id, p.name, p.address, p.device_id, p.prints_tickets, "
			+ "p.prints_receipts, p.active, p.connection, p.port, p.paper_width, p.usb_vendor_id, p.usb_product_id, "
			+ "p.usb_serial";

	/** What an admin configures on a printer (change add-escpos-printers, design D1). */
	public record Fields(String name, String address, String deviceId, boolean printsTickets, boolean printsReceipts,
			boolean active, Printer.Connection connection, Integer port, Printer.PaperWidth paperWidth,
			Printer.UsbIdentity usb) {
	}

	private final JdbcClient jdbc;

	public PrinterRepository(JdbcClient jdbc) {
		this.jdbc = jdbc;
	}

	public List<Printer> findAll() {
		return jdbc.sql("SELECT " + COLUMNS + " FROM printer ORDER BY lower(name)").query(this::map).list();
	}

	public Optional<Printer> findById(long id) {
		return jdbc.sql("SELECT " + COLUMNS + " FROM printer WHERE id = ?").param(id).query(this::map).optional();
	}

	/** Locks the printer row until the transaction ends: no ticket is queued on it meanwhile (design D4). */
	public Optional<Printer> findByIdForUpdate(long id) {
		return jdbc.sql("SELECT " + COLUMNS + " FROM printer WHERE id = ? FOR UPDATE").param(id).query(this::map).optional();
	}

	/**
	 * Where the open tickets of {@code printer} should go by default (change redirect-open-tickets, design D3): an
	 * active other printer with the same address, else the one sharing the most ticket categories (at least one);
	 * ties go by name. Empty when there is none.
	 */
	public Optional<Printer> suggestedTarget(Printer printer) {
		List<Printer> candidates = findAll().stream().filter(p -> p.active() && p.id() != printer.id()).toList();
		String host = Printer.host(printer.address());
		Optional<Printer> sameAddress = host == null ? Optional.empty()
				: candidates.stream().filter(p -> host.equals(Printer.host(p.address()))).findFirst();
		if (sameAddress.isPresent()) {
			return sameAddress;
		}
		Map<Long, Integer> shared = new HashMap<>();
		jdbc.sql("""
				SELECT b.printer_id, count(*) AS shared FROM printer_category a
				JOIN printer_category b ON b.category_id = a.category_id AND b.printer_id <> a.printer_id
				WHERE a.printer_id = ? GROUP BY b.printer_id""")
			.param(printer.id())
			.query((RowCallbackHandler) rs -> shared.put(rs.getLong("printer_id"), rs.getInt("shared")));
		// Candidates are ordered by name, so of equal counts the first one wins.
		Printer best = null;
		int bestCount = 0;
		for (Printer p : candidates) {
			int count = shared.getOrDefault(p.id(), 0);
			if (count > bestCount) {
				best = p;
				bestCount = count;
			}
		}
		return Optional.ofNullable(best);
	}

	public boolean existsByName(String name, long exceptId) {
		return jdbc.sql("SELECT count(*) FROM printer WHERE lower(name) = lower(?) AND id <> ?")
			.params(name, exceptId)
			.query(Long.class)
			.single() > 0;
	}

	/** An Epson ePOS-Print printer on 80 mm paper. */
	public long insert(String name, String address, String deviceId, boolean printsTickets, boolean printsReceipts,
			boolean active) {
		return insert(new Fields(name, address, deviceId, printsTickets, printsReceipts, active, Printer.Connection.EPOS,
				null, Printer.PaperWidth.MM80, null));
	}

	public long insert(Fields f) {
		Printer.UsbIdentity usb = f.usb();
		return jdbc.sql("""
				INSERT INTO printer (name, address, device_id, prints_tickets, prints_receipts, active, connection, port,
				                     paper_width, usb_vendor_id, usb_product_id, usb_serial)
				VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) RETURNING id""")
			.params(f.name(), f.address(), f.deviceId(), f.printsTickets(), f.printsReceipts(), f.active(),
					f.connection().dbValue(), f.port(), f.paperWidth().mm(), usb == null ? null : usb.vendorId(),
					usb == null ? null : usb.productId(), usb == null ? null : usb.serial())
			.query(Long.class)
			.single();
	}

	/** An Epson ePOS-Print printer on 80 mm paper. */
	public void update(long id, String name, String address, String deviceId, boolean printsTickets,
			boolean printsReceipts, boolean active) {
		update(id, new Fields(name, address, deviceId, printsTickets, printsReceipts, active, Printer.Connection.EPOS,
				null, Printer.PaperWidth.MM80, null));
	}

	/** Saves the configuration; a printer that is no longer a USB printer loses its bridge pairing. */
	public void update(long id, Fields f) {
		Printer.UsbIdentity usb = f.usb();
		jdbc.sql("""
				UPDATE printer SET name = ?, address = ?, device_id = ?, prints_tickets = ?, prints_receipts = ?,
				                   active = ?, connection = ?, port = ?, paper_width = ?, usb_vendor_id = ?,
				                   usb_product_id = ?, usb_serial = ?,
				                   bridge_token_hash = CASE WHEN ? = 'usb' THEN bridge_token_hash END
				WHERE id = ?""")
			.params(f.name(), f.address(), f.deviceId(), f.printsTickets(), f.printsReceipts(), f.active(),
					f.connection().dbValue(), f.port(), f.paperWidth().mm(), usb == null ? null : usb.vendorId(),
					usb == null ? null : usb.productId(), usb == null ? null : usb.serial(), f.connection().dbValue(), id)
			.update();
	}

	// --- print bridge pairing (change add-escpos-printers, design D4)

	/** Replaces the printer's bridge token hash (and USB identity, when given); the old token stops working. */
	public void pair(long id, String tokenHash, Printer.UsbIdentity usb) {
		jdbc.sql("""
				UPDATE printer SET bridge_token_hash = ?, usb_vendor_id = coalesce(?, usb_vendor_id),
				                   usb_product_id = coalesce(?, usb_product_id),
				                   usb_serial = CASE WHEN ? THEN ? ELSE usb_serial END
				WHERE id = ?""")
			.params(tokenHash, usb == null ? null : usb.vendorId(), usb == null ? null : usb.productId(), usb != null,
					usb == null ? null : usb.serial(), id)
			.update();
	}

	/** The USB printer paired with this token hash. */
	public Optional<Printer> findByBridgeTokenHash(String tokenHash) {
		return jdbc.sql("SELECT " + COLUMNS + " FROM printer WHERE bridge_token_hash = ? AND connection = 'usb'")
			.param(tokenHash)
			.query(this::map)
			.optional();
	}

	// --- category assignment (change printer-category-routing, design D1)

	/** A menu category as shown with a printer. */
	/** Its categories and stations go with it; its tickets and line routing keep a NULL reference (V20). */
	public void delete(long id) {
		jdbc.sql("DELETE FROM printer WHERE id = ?").param(id).update();
	}

	public record CategoryRef(long id, String name) {
	}

	/** Replaces the categories whose lines the printer prints. */
	public void setCategories(long printerId, Collection<Long> categoryIds) {
		jdbc.sql("DELETE FROM printer_category WHERE printer_id = ?").param(printerId).update();
		for (long categoryId : new LinkedHashSet<>(categoryIds)) {
			jdbc.sql("INSERT INTO printer_category (printer_id, category_id) VALUES (?, ?)")
				.params(printerId, categoryId)
				.update();
		}
	}

	public List<CategoryRef> categories(long printerId) {
		return jdbc.sql("""
				SELECT c.id, c.name FROM printer_category pc JOIN category c ON c.id = pc.category_id
				WHERE pc.printer_id = ? ORDER BY c.display_order, lower(c.name)""")
			.param(printerId)
			.query((rs, row) -> new CategoryRef(rs.getLong("id"), rs.getString("name")))
			.list();
	}

	/** The ids among {@code categoryIds} that do not exist. */
	public List<Long> missingCategories(Collection<Long> categoryIds) {
		if (categoryIds.isEmpty()) {
			return List.of();
		}
		List<Long> existing = jdbc.sql("SELECT id FROM category WHERE id = ANY (?)")
			.param(categoryIds.toArray(Long[]::new))
			.query(Long.class)
			.list();
		return categoryIds.stream().filter(id -> !existing.contains(id)).distinct().toList();
	}

	/** Categories that no active printer with tickets on prints (spec ticket-printing, "Categories that are not printed"). */
	public List<CategoryRef> unprintedCategories() {
		return jdbc.sql("""
				SELECT c.id, c.name FROM category c
				WHERE NOT EXISTS (SELECT 1 FROM printer_category pc JOIN printer p ON p.id = pc.printer_id
				                  WHERE pc.category_id = c.id AND p.active AND p.prints_tickets)
				ORDER BY c.display_order, lower(c.name)""")
			.query((rs, row) -> new CategoryRef(rs.getLong("id"), rs.getString("name")))
			.list();
	}

	/**
	 * For each menu item, the printers with tickets on that its category is assigned to, active or not, ordered by
	 * name. Items whose category goes to no such printer are missing from the map.
	 */
	public Map<Long, List<Printer>> ticketPrintersByItem(Collection<Long> menuItemIds) {
		Map<Long, List<Printer>> result = new HashMap<>();
		if (menuItemIds.isEmpty()) {
			return result;
		}
		jdbc.sql("SELECT mi.id AS menu_item_id, " + P_COLUMNS + """
				 FROM menu_item mi
				JOIN printer_category pc ON pc.category_id = mi.category_id
				JOIN printer p ON p.id = pc.printer_id AND p.prints_tickets
				WHERE mi.id = ANY (?) ORDER BY lower(p.name)""")
			.param(menuItemIds.toArray(Long[]::new))
			.query((RowCallbackHandler) rs -> result.computeIfAbsent(rs.getLong("menu_item_id"), k -> new ArrayList<>())
				.add(map(rs, 0)));
		return result;
	}

	/** The printers with receipts on, active or not, ordered by name. */
	public List<Printer> receiptPrinters() {
		return jdbc.sql("SELECT " + COLUMNS + " FROM printer WHERE prints_receipts ORDER BY lower(name)")
			.query(this::map)
			.list();
	}

	/** Remembers that a sent line was routed to a printer (design D2). */
	public void recordLinePrinter(long orderLineId, long printerId) {
		jdbc.sql("INSERT INTO order_line_printer (order_line_id, printer_id) VALUES (?, ?) ON CONFLICT DO NOTHING")
			.params(orderLineId, printerId)
			.update();
	}

	/**
	 * Lines of these orders that were routed to {@code from} count as routed to {@code to} (change
	 * redirect-open-tickets, design D5). Where a line is already routed to {@code to}, the row of {@code from} goes.
	 */
	public void moveLineRouting(Collection<Long> orderIds, long from, long to) {
		if (orderIds.isEmpty()) {
			return;
		}
		Long[] orders = orderIds.toArray(Long[]::new);
		jdbc.sql("""
				DELETE FROM order_line_printer olp USING order_line l
				WHERE l.id = olp.order_line_id AND l.order_id = ANY (?) AND olp.printer_id = ?
				  AND EXISTS (SELECT 1 FROM order_line_printer t WHERE t.order_line_id = olp.order_line_id AND t.printer_id = ?)""")
			.params(orders, from, to)
			.update();
		jdbc.sql("""
				UPDATE order_line_printer olp SET printer_id = ? FROM order_line l
				WHERE l.id = olp.order_line_id AND l.order_id = ANY (?) AND olp.printer_id = ?""")
			.params(to, orders, from)
			.update();
	}

	/** For each line, the printers it was routed to when it was sent, ordered by name. */
	public Map<Long, List<Printer>> printersByLine(Collection<Long> orderLineIds) {
		Map<Long, List<Printer>> result = new HashMap<>();
		if (orderLineIds.isEmpty()) {
			return result;
		}
		jdbc.sql("SELECT olp.order_line_id, " + P_COLUMNS + """
				 FROM order_line_printer olp JOIN printer p ON p.id = olp.printer_id
				WHERE olp.order_line_id = ANY (?) ORDER BY lower(p.name)""")
			.param(orderLineIds.toArray(Long[]::new))
			.query((RowCallbackHandler) rs -> result.computeIfAbsent(rs.getLong("order_line_id"), k -> new ArrayList<>())
				.add(map(rs, 0)));
		return result;
	}

	/** The lines that were routed to a printer that was deleted since (change delete-printers, design D2). */
	public java.util.Set<Long> linesOfDeletedPrinters(Collection<Long> orderLineIds) {
		if (orderLineIds.isEmpty()) {
			return java.util.Set.of();
		}
		return new java.util.HashSet<>(jdbc
			.sql("SELECT order_line_id FROM order_line_printer WHERE printer_id IS NULL AND order_line_id = ANY (?)")
			.param(orderLineIds.toArray(Long[]::new))
			.query(Long.class)
			.list());
	}

	/**
	 * The printer's next ticket number (design D3). The row stays locked until the caller's transaction ends, so
	 * concurrent orders get consecutive numbers in the order their tickets are queued.
	 */
	public int nextTicketNo(long id) {
		return jdbc.sql("UPDATE printer SET last_ticket_no = last_ticket_no + 1 WHERE id = ? RETURNING last_ticket_no")
			.param(id)
			.query(Integer.class)
			.single();
	}

	/** A station that shows a printer, and when it last polled. */
	public record StationSeen(long id, String name, Instant lastSeenAt) {
	}

	public List<StationSeen> stationsShowing(long printerId) {
		return jdbc.sql("""
				SELECT s.id, s.display_name, s.last_seen_at FROM station_printer sp JOIN staff s ON s.id = sp.station_id
				WHERE sp.printer_id = ? AND s.active ORDER BY lower(s.display_name)""")
			.param(printerId)
			.query((rs, row) -> {
				var seen = rs.getTimestamp("last_seen_at");
				return new StationSeen(rs.getLong("id"), rs.getString("display_name"),
						seen == null ? null : seen.toInstant());
			})
			.list();
	}

	private Printer map(ResultSet rs, int row) throws SQLException {
		Integer vendor = rs.getObject("usb_vendor_id", Integer.class);
		Integer product = rs.getObject("usb_product_id", Integer.class);
		Printer.UsbIdentity usb = vendor == null || product == null ? null
				: new Printer.UsbIdentity(vendor, product, rs.getString("usb_serial"));
		return new Printer(rs.getLong("id"), rs.getString("name"), rs.getString("address"), rs.getString("device_id"),
				rs.getBoolean("prints_tickets"), rs.getBoolean("prints_receipts"), rs.getBoolean("active"),
				Printer.Connection.parse(rs.getString("connection")), rs.getObject("port", Integer.class),
				Printer.PaperWidth.of(rs.getInt("paper_width")), usb);
	}

}
